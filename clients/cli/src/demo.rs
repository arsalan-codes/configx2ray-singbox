//! Loopback data-path harness.
//!
//! Two authenticated QUIC connections (two "paths") attach to one logical
//! session on an in-process gateway. Synthetic IPv4 packets are wrapped in the
//! version 1 envelope, sent as QUIC DATAGRAMs, validated and echoed by the
//! gateway, and checked byte-for-byte on return. The first path is then closed
//! and traffic continues on the second path under the same session id, epoch
//! and lease.
//!
//! This is a userspace harness. It proves the protocol mechanics; it does **not**
//! prove TUN routing, DNS, leak prevention or throughput (NET-01..NET-07).

use std::net::{IpAddr, Ipv4Addr};
use std::time::{Duration, Instant};

use anyhow::{bail, Context, Result};
use doomvpn_gateway::{Gateway, GatewayConfig};
use doomvpn_protocol::{Envelope, PacketKind};
use doomvpn_transport::{
    client_endpoint, join_session, open_session, CertificateAuthority, ClientSession, HelloOptions,
    JoinOptions,
};
use serde::Serialize;

const TENANT: &str = "tenant-demo";
const DEVICE: &str = "device-demo";
const SERVER_NAME: &str = "gateway.test";
const FLOW_ID: u32 = 7;

#[derive(Debug, Serialize)]
pub struct DemoReport {
    pub passed: bool,
    pub session_id: u64,
    pub epoch: u32,
    pub lease: String,
    pub path_a_packets: u32,
    pub path_b_packets: u32,
    pub packets_echoed: u32,
    pub duplicate_echoed: bool,
    pub session_survived_path_loss: bool,
    pub same_lease_after_join: bool,
    pub elapsed_ms: u128,
    pub evidence_path: String,
}

/// Runs the two-path harness and returns a report; fails on any mismatch.
pub async fn run() -> Result<DemoReport> {
    let started = Instant::now();
    let ca = CertificateAuthority::generate("DoomVpn Demo CA").context("CA")?;
    let server_identity = ca
        .server_identity(&[SERVER_NAME], &[IpAddr::V4(Ipv4Addr::LOCALHOST)])
        .context("server identity")?;
    let device_identity = ca
        .client_identity(DEVICE, TENANT)
        .context("device identity")?;

    let gateway = Gateway::bind(
        "127.0.0.1:0".parse().unwrap(),
        ca.root_store().context("root store")?,
        &server_identity,
        GatewayConfig::new(TENANT, "gw-demo"),
    )
    .context("gateway bind")?;
    let gateway_addr = gateway.local_addr()?;
    let handle = gateway.spawn();

    let bind = "127.0.0.1:0".parse().unwrap();
    let endpoint = client_endpoint(bind, &ca, Some(&device_identity), b"doomvpn/1")?;
    let hello = HelloOptions::new(DEVICE, TENANT);
    let path_a = open_session(
        &endpoint,
        gateway_addr,
        SERVER_NAME,
        hello.clone(),
        Duration::from_secs(10),
    )
    .await
    .context("opening path A")?;

    let grant = handle
        .manager()
        .lock()
        .await
        .issue_grant(path_a.accept.session_id, unix_now())
        .context("issuing join grant")?;

    let path_b = join_session(
        &endpoint,
        gateway_addr,
        SERVER_NAME,
        JoinOptions { grant, path_id: 1 },
        Duration::from_secs(10),
    )
    .await
    .context("joining path B")?;

    let same_session = path_b.accept.session_id == path_a.accept.session_id
        && path_b.accept.epoch == path_a.accept.epoch;
    let same_lease = path_b.accept.lease == path_a.accept.lease;
    if !same_session || !same_lease {
        bail!("second path was admitted to a different logical session or lease");
    }
    if path_b.accept.path_id != 1 {
        bail!(
            "second path was admitted with path id {}",
            path_b.accept.path_id
        );
    }

    let mut path_a_packets = 0u32;
    let mut path_b_packets = 0u32;
    let mut packets_echoed = 0u32;
    for sequence in 1..=12u64 {
        let use_a = sequence % 2 == 1;
        let session = if use_a { &path_a } else { &path_b };
        round_trip(session, sequence).await.with_context(|| {
            format!(
                "sequence {sequence} on path {}",
                if use_a { "A" } else { "B" }
            )
        })?;
        if use_a {
            path_a_packets += 1;
        } else {
            path_b_packets += 1;
        }
        packets_echoed += 1;
    }

    // A replayed copy must not produce a second echo.
    let duplicate_echoed = duplicate_is_suppressed(&path_b, 5).await?;

    // Drop path A entirely; traffic must continue on B under the same session.
    let session_id = path_a.accept.session_id;
    let epoch = path_a.accept.epoch;
    let lease = path_a.accept.lease;
    drop(path_a);

    let mut paths_remaining = handle.paths_for(session_id).await;
    for _ in 0..60 {
        if paths_remaining == 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
        paths_remaining = handle.paths_for(session_id).await;
    }

    let mut session_survived_path_loss = paths_remaining == 1;
    for sequence in 13..=20u64 {
        if round_trip(&path_b, sequence).await.is_err() {
            session_survived_path_loss = false;
            break;
        }
        path_b_packets += 1;
        packets_echoed += 1;
    }

    let manager = handle.manager();
    let still_owned = {
        let guard = manager.lock().await;
        guard
            .session(session_id)
            .map(|session| session.epoch() == epoch && session.lease() == lease)
            .unwrap_or(false)
    };
    session_survived_path_loss &= still_owned;

    if packets_echoed != 20 {
        bail!("only {packets_echoed} of 20 logical packets were echoed");
    }
    if duplicate_echoed {
        bail!("replayed packet produced a duplicate echo");
    }
    if !session_survived_path_loss {
        bail!("session did not survive loss of path A");
    }

    let elapsed_ms = started.elapsed().as_millis();
    let report = DemoReport {
        passed: true,
        session_id,
        epoch,
        lease: format!("{}/{}", lease.address, lease.prefix_len),
        path_a_packets,
        path_b_packets,
        packets_echoed,
        duplicate_echoed,
        session_survived_path_loss,
        same_lease_after_join: same_lease,
        elapsed_ms,
        evidence_path: String::new(),
    };
    let evidence_path = write_evidence(&report);
    drop(handle);
    drop(endpoint);
    Ok(DemoReport {
        evidence_path,
        ..report
    })
}

async fn round_trip(session: &ClientSession, sequence: u64) -> Result<()> {
    let packet = ipv4_fixture(sequence);
    let envelope = Envelope::new(
        PacketKind::Data,
        session.accept.session_id,
        session.accept.epoch,
        FLOW_ID,
        sequence,
        &packet,
    )?;
    let wire = envelope.to_vec()?;
    session
        .connection
        .send_datagram(wire.clone().into())
        .context("sending datagram")?;

    let echo = tokio::time::timeout(Duration::from_secs(2), session.connection.read_datagram())
        .await
        .context("timed out waiting for the echo")??;
    if echo.as_ref() != wire.as_slice() {
        bail!("echoed envelope differs for sequence {sequence}");
    }
    let decoded = Envelope::decode(&echo)?;
    if decoded.payload != packet.as_slice() {
        bail!("echoed payload differs for sequence {sequence}");
    }
    Ok(())
}

async fn duplicate_is_suppressed(session: &ClientSession, sequence: u64) -> Result<bool> {
    let packet = ipv4_fixture(sequence);
    let envelope = Envelope::new(
        PacketKind::Data,
        session.accept.session_id,
        session.accept.epoch,
        FLOW_ID,
        sequence,
        &packet,
    )?;
    session
        .connection
        .send_datagram(envelope.to_vec()?.into())
        .context("sending duplicate datagram")?;
    match tokio::time::timeout(
        Duration::from_millis(400),
        session.connection.read_datagram(),
    )
    .await
    {
        Ok(Ok(_)) => Ok(true),
        Ok(Err(_)) | Err(_) => Ok(false),
    }
}

/// A synthetic IPv4 packet with a valid header checksum. TEST-NET-1 destination.
fn ipv4_fixture(sequence: u64) -> Vec<u8> {
    let payload = format!("doomvpn-harness-packet-{sequence:04}").into_bytes();
    let total = 20 + payload.len();
    let mut packet = vec![0u8; total];
    packet[0] = 0x45;
    packet[2..4].copy_from_slice(&(total as u16).to_be_bytes());
    packet[4..6].copy_from_slice(&(sequence as u16).to_be_bytes());
    packet[6..8].copy_from_slice(&0x4000u16.to_be_bytes());
    packet[8] = 64;
    packet[9] = 253;
    packet[12..16].copy_from_slice(&[10, 66, 0, 2]);
    packet[16..20].copy_from_slice(&[192, 0, 2, 1]);
    packet[20..].copy_from_slice(&payload);
    let checksum = header_checksum(&packet[..20]);
    packet[10..12].copy_from_slice(&checksum.to_be_bytes());
    packet
}

fn header_checksum(header: &[u8]) -> u16 {
    let mut sum = 0u32;
    for chunk in header.chunks(2) {
        let word = match chunk.len() {
            2 => u16::from_be_bytes([chunk[0], chunk[1]]),
            _ => u16::from_be_bytes([chunk[0], 0]),
        };
        sum += u32::from(word);
    }
    while sum >> 16 != 0 {
        sum = (sum & 0xffff) + (sum >> 16);
    }
    !(sum as u16)
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0)
}

fn write_evidence(report: &DemoReport) -> String {
    let record = serde_json::json!({
        "kind": "datapath-demo",
        "platform": crate::doctor::current_platform(),
        "report": report,
    });
    let manifest = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    let dir = manifest
        .ancestors()
        .nth(2)
        .unwrap_or(manifest)
        .join("target")
        .join("evidence");
    let _ = std::fs::create_dir_all(&dir);
    let path = dir.join("datapath-demo.json");
    if let Ok(bytes) = serde_json::to_vec_pretty(&record) {
        if std::fs::write(&path, bytes).is_ok() {
            return path.display().to_string();
        }
    }
    "not written".into()
}

/// Exposed for tests: the checksum of a fixture must verify.
#[cfg(test)]
pub fn fixture_checksum_ok(sequence: u64) -> bool {
    let packet = ipv4_fixture(sequence);
    header_checksum(&packet[..20]) == 0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fixture_has_a_valid_header_checksum() {
        for sequence in 1..=20 {
            assert!(fixture_checksum_ok(sequence), "seq {sequence}");
        }
        assert_eq!(&ipv4_fixture(1)[12..16], &[10, 66, 0, 2]);
    }

    #[tokio::test]
    async fn two_paths_share_a_session_and_survive_path_loss() {
        let report = run().await.expect("demo");
        assert!(report.passed);
        assert_eq!(report.packets_echoed, 20);
        assert!(!report.duplicate_echoed);
        assert!(report.session_survived_path_loss);
    }
}
