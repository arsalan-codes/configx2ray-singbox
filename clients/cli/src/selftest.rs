use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::time::Duration;

use doomvpn_gateway::{Gateway, GatewayConfig};
use doomvpn_protocol::ErrorCode;
use doomvpn_session::DeviceIdentity;
use doomvpn_transport::{
    client_endpoint, open_session, CertificateAuthority, HelloOptions, TransportError,
    HANDSHAKE_TIMEOUT,
};
use serde::Serialize;

use crate::doctor;

/// One named verification with its outcome.
#[derive(Clone, Debug, Serialize)]
pub struct TestResult {
    pub name: &'static str,
    pub passed: bool,
    pub detail: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct SelfTestReport {
    pub platform: doctor::PlatformInfo,
    pub gateway: String,
    pub started_unix: u64,
    pub results: Vec<TestResult>,
    pub passed: bool,
    pub evidence_path: String,
}

const TENANT: &str = "tenant-selftest";
const DEVICE: &str = "device-selftest";
const SERVER_NAME: &str = "gateway.test";

/// Runs a real QUIC/TLS handshake against an in-process gateway and then
/// verifies that every negative case is rejected.
pub async fn run() -> SelfTestReport {
    let started_unix = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0);

    let mut results = Vec::new();

    let ca =
        CertificateAuthority::generate("DoomVpn Selftest CA").expect("ephemeral CA generation");
    let server_identity = ca
        .server_identity(&[SERVER_NAME], &[IpAddr::V4(Ipv4Addr::LOCALHOST)])
        .expect("server identity");
    let device_identity = ca.client_identity(DEVICE, TENANT).expect("device identity");

    let config = GatewayConfig {
        grant_ttl_secs: 60,
        ..GatewayConfig::new(TENANT, "gw-selftest")
    };
    let gateway = Gateway::bind(
        "127.0.0.1:0".parse().unwrap(),
        ca.root_store().expect("root store"),
        &server_identity,
        config,
    )
    .expect("gateway bind");
    let gateway_addr = gateway.local_addr().expect("local addr");
    gateway_id_note(&mut results, gateway_addr);
    let handle = gateway.spawn();

    // 1. A correctly authenticated client is admitted.
    let good = attempt(
        &ca,
        Some(&device_identity),
        b"doomvpn/1",
        HelloOptions::new(DEVICE, TENANT),
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    let admitted = match good {
        Ok(session) => {
            results.push(TestResult {
                name: "valid mTLS handshake is accepted",
                passed: true,
                detail: format!(
                    "session {} epoch {} lease {}",
                    session.accept.session_id, session.accept.epoch, session.accept.lease.address
                ),
            });
            Some(session)
        }
        Err(error) => {
            results.push(TestResult {
                name: "valid mTLS handshake is accepted",
                passed: false,
                detail: format!("unexpected rejection: {error}"),
            });
            None
        }
    };

    if let Some(session) = &admitted {
        let expected = Ipv4Addr::new(10, 66, 0, 2);
        results.push(TestResult {
            name: "session lease is exclusive and inside the pool",
            passed: session.accept.lease.address == expected
                && session.accept.epoch != 0
                && session.accept.session_id != 0,
            detail: format!(
                "lease {} prefix {}",
                session.accept.lease.address, session.accept.lease.prefix_len
            ),
        });

        let identity = DeviceIdentity::new(DEVICE, TENANT).expect("identity");
        let manager = handle.manager();
        let state = {
            let guard = manager.lock().await;
            let found = guard.session(session.accept.session_id).cloned();
            let matches_identity = found
                .as_ref()
                .map(|entry| entry.identity() == &identity)
                .unwrap_or(false);
            (guard.active_sessions(), matches_identity)
        };
        results.push(TestResult {
            name: "gateway binds the session to the authenticated identity",
            passed: state.0 == 1 && state.1,
            detail: format!("active sessions {}, identity match {}", state.0, state.1),
        });
    }

    // 2. A server certificate from another CA must be rejected.
    let other_ca = CertificateAuthority::generate("Unrelated CA").expect("second CA");
    let other_device = other_ca
        .client_identity(DEVICE, TENANT)
        .expect("other device");
    let untrusted = attempt(
        &other_ca,
        Some(&other_device),
        b"doomvpn/1",
        HelloOptions::new(DEVICE, TENANT),
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    results.push(expect_failure(
        "wrong server certificate is rejected",
        untrusted,
        |_| true,
    ));

    // 3. A certificate for another name must be rejected.
    let wrong_name = attempt(
        &ca,
        Some(&device_identity),
        b"doomvpn/1",
        HelloOptions::new(DEVICE, TENANT),
        gateway_addr,
        "not-the-gateway.test",
    )
    .await;
    results.push(expect_failure(
        "wrong server name is rejected",
        wrong_name,
        |_| true,
    ));

    // 4. No client certificate must be rejected.
    let anonymous = attempt(
        &ca,
        None,
        b"doomvpn/1",
        HelloOptions::new(DEVICE, TENANT),
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    results.push(expect_failure(
        "missing client certificate is rejected",
        anonymous,
        |_| true,
    ));

    // 5. Another ALPN must be rejected.
    let wrong_alpn = attempt(
        &ca,
        Some(&device_identity),
        b"other/1",
        HelloOptions::new(DEVICE, TENANT),
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    results.push(expect_failure(
        "unrelated ALPN is rejected",
        wrong_alpn,
        |_| true,
    ));

    // 6. A HELLO that disagrees with the certificate must be rejected.
    let forged = attempt(
        &ca,
        Some(&device_identity),
        b"doomvpn/1",
        HelloOptions::new("someone-else", TENANT),
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    results.push(expect_failure(
        "HELLO identity mismatch is rejected",
        forged,
        |error| {
            matches!(
                error,
                TransportError::Rejected {
                    code: ErrorCode::Forbidden,
                    ..
                }
            )
        },
    ));

    // 7. A client that does not negotiate DATAGRAM must be rejected.
    let mut no_datagram = HelloOptions::new(DEVICE, TENANT);
    no_datagram.capabilities.clear();
    let datagramless = attempt(
        &ca,
        Some(&device_identity),
        b"doomvpn/1",
        no_datagram,
        gateway_addr,
        SERVER_NAME,
    )
    .await;
    results.push(expect_failure(
        "missing datagram capability is rejected",
        datagramless,
        |error| {
            matches!(
                error,
                TransportError::Rejected {
                    code: ErrorCode::DatagramsUnsupported,
                    ..
                }
            )
        },
    ));

    // 8. Closing the admitted path releases the session.
    drop(admitted);
    let released = wait_for_session_release(&handle, Duration::from_secs(3)).await;
    results.push(TestResult {
        name: "path close releases the gateway session",
        passed: released,
        detail: if released {
            "active sessions dropped to zero".into()
        } else {
            "session still active after 3s".into()
        },
    });

    drop(handle);

    let passed = results.iter().all(|result| result.passed);
    let evidence_path = write_evidence(&results, passed, started_unix);
    SelfTestReport {
        platform: doctor::current_platform(),
        gateway: gateway_addr.to_string(),
        started_unix,
        results,
        passed,
        evidence_path,
    }
}

fn gateway_id_note(results: &mut Vec<TestResult>, address: SocketAddr) {
    // Record the actual loopback endpoint before the first assertion so a
    // failed bind is visible in the evidence.
    results.push(TestResult {
        name: "gateway binds an ephemeral loopback listener",
        passed: address.port() != 0,
        detail: format!("listening on {address}"),
    });
}

async fn attempt(
    ca: &CertificateAuthority,
    identity: Option<&doomvpn_transport::Identity>,
    alpn: &[u8],
    hello: HelloOptions,
    address: SocketAddr,
    server_name: &str,
) -> Result<doomvpn_transport::ClientSession, TransportError> {
    let bind: SocketAddr = "127.0.0.1:0".parse().unwrap();
    let endpoint = client_endpoint(bind, ca, identity, alpn)?;
    let outcome = open_session(&endpoint, address, server_name, hello, HANDSHAKE_TIMEOUT).await;
    endpoint.close(0u32.into(), b"selftest done");
    outcome
}

fn expect_failure(
    name: &'static str,
    outcome: Result<doomvpn_transport::ClientSession, TransportError>,
    predicate: impl Fn(&TransportError) -> bool,
) -> TestResult {
    match outcome {
        Ok(_) => TestResult {
            name,
            passed: false,
            detail: "unexpectedly admitted".into(),
        },
        Err(error) => {
            let passed = predicate(&error);
            TestResult {
                name,
                passed,
                detail: format!("rejected as expected: {error}"),
            }
        }
    }
}

async fn wait_for_session_release(
    handle: &doomvpn_gateway::GatewayHandle,
    limit: Duration,
) -> bool {
    let started = std::time::Instant::now();
    while started.elapsed() < limit {
        if handle.active_sessions().await == 0 {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    handle.active_sessions().await == 0
}

fn write_evidence(results: &[TestResult], passed: bool, started_unix: u64) -> String {
    let record = serde_json::json!({
        "kind": "handshake-selftest",
        "started_unix": started_unix,
        "platform": doctor::current_platform(),
        "gateway_binary": option_env!("CARGO_PKG_VERSION").unwrap_or("unknown"),
        "results": results,
        "passed": passed,
    });
    let path = evidence_dir().join("handshake-selftest.json");
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    match serde_json::to_vec_pretty(&record) {
        Ok(bytes) => {
            if std::fs::write(&path, bytes).is_err() {
                return "not written".into();
            }
            path.display().to_string()
        }
        Err(_) => "not written".into(),
    }
}

/// Repository-level evidence directory, independent of the process cwd.
fn evidence_dir() -> std::path::PathBuf {
    let manifest = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    manifest
        .ancestors()
        .nth(2)
        .unwrap_or(manifest)
        .join("target")
        .join("evidence")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn selftest_accepts_and_rejects_expected_cases() {
        let report = run().await;
        for result in &report.results {
            assert!(result.passed, "{}: {}", result.name, result.detail);
        }
        assert!(report.passed);
        assert!(report.results.len() >= 9);
    }
}
