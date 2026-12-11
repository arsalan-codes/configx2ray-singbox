use std::net::SocketAddr;
use std::time::Duration;

use doomvpn_protocol::MAX_DATAGRAM_SIZE;
use doomvpn_session::SessionError;
use doomvpn_transport::{Identity, RootCertStore, TransportError};
use quinn::Endpoint;
use thiserror::Error;
use tokio::sync::Mutex;
use tracing::{debug, info, warn};

mod config;

pub use config::{ConfigError, GatewayConfig};

/// How long the gateway waits for the first control stream and HELLO.
const ADMISSION_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(10);

/// Policy generation advertised in version 1. Bumped when signed policy changes.
pub const POLICY_GENERATION: u64 = 1;

#[derive(Debug, Error)]
pub enum GatewayError {
    #[error(transparent)]
    Transport(#[from] TransportError),
    #[error(transparent)]
    Config(#[from] ConfigError),
    #[error(transparent)]
    Session(#[from] SessionError),
    #[error("gateway endpoint is not listening")]
    NotListening,
}

/// An admitted gateway listener.
pub struct Gateway {
    endpoint: Endpoint,
    manager: std::sync::Arc<Mutex<doomvpn_session::SessionManager>>,
    config: std::sync::Arc<GatewayConfig>,
}

impl Gateway {
    /// Binds the QUIC listener. The roots are the only trust anchors accepted
    /// for device certificates; the identity is this gateway's certificate.
    pub fn bind(
        bind: SocketAddr,
        roots: RootCertStore,
        identity: &Identity,
        config: GatewayConfig,
    ) -> Result<Self, GatewayError> {
        config.validate()?;
        ensure_crypto();
        let manager = std::sync::Arc::new(Mutex::new(
            doomvpn_session::SessionManager::new(
                config.lease_pool()?,
                config.session_ttl_secs,
                config.grant_ttl_secs,
            )
            .with_limits(config.max_sessions, doomvpn_session::MAX_PATHS_PER_SESSION),
        ));
        let endpoint = doomvpn_transport::server_endpoint_with_roots(bind, roots, identity)?;
        Ok(Self {
            endpoint,
            manager,
            config: std::sync::Arc::new(config),
        })
    }

    pub fn local_addr(&self) -> Result<SocketAddr, GatewayError> {
        self.endpoint
            .local_addr()
            .map_err(|_| GatewayError::NotListening)
    }

    pub fn manager(&self) -> std::sync::Arc<Mutex<doomvpn_session::SessionManager>> {
        self.manager.clone()
    }

    pub fn config(&self) -> std::sync::Arc<GatewayConfig> {
        self.config.clone()
    }

    /// Runs until Ctrl-C, then closes the listener.
    pub async fn run(self) -> anyhow::Result<()> {
        info!(
            gateway_id = %self.config.gateway_id,
            tenant = %self.config.tenant,
            bind = %self.local_addr().map(|a| a.to_string()).unwrap_or_default(),
            "gateway listening"
        );
        let endpoint = self.endpoint.clone();
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {
                info!("shutdown signal received");
                endpoint.close(0u32.into(), b"gateway shutdown");
            }
            _ = accept_loop(self.endpoint, self.manager, self.config) => {}
        }
        Ok(())
    }

    /// Starts the accept loop in the background and returns a handle that
    /// closes the listener when dropped. Used by tests and the CLI selftest.
    pub fn spawn(self) -> GatewayHandle {
        let endpoint = self.endpoint.clone();
        let manager = self.manager.clone();
        let config = self.config.clone();
        let task = tokio::spawn(accept_loop(self.endpoint, self.manager, self.config));
        GatewayHandle {
            endpoint,
            manager,
            config,
            task,
        }
    }
}

fn ensure_crypto() {
    doomvpn_transport::install_crypto();
}

/// A running listener owned by tests.
pub struct GatewayHandle {
    endpoint: Endpoint,
    manager: std::sync::Arc<Mutex<doomvpn_session::SessionManager>>,
    config: std::sync::Arc<GatewayConfig>,
    task: tokio::task::JoinHandle<()>,
}

impl GatewayHandle {
    pub fn local_addr(&self) -> SocketAddr {
        self.endpoint.local_addr().expect("bound listener")
    }

    pub fn manager(&self) -> std::sync::Arc<Mutex<doomvpn_session::SessionManager>> {
        self.manager.clone()
    }

    pub fn config(&self) -> std::sync::Arc<GatewayConfig> {
        self.config.clone()
    }

    pub async fn active_sessions(&self) -> usize {
        self.manager.lock().await.active_sessions()
    }
}

impl Drop for GatewayHandle {
    fn drop(&mut self) {
        self.endpoint.close(0u32.into(), b"test gateway stopped");
        self.task.abort();
    }
}

async fn accept_loop(
    endpoint: Endpoint,
    manager: std::sync::Arc<Mutex<doomvpn_session::SessionManager>>,
    config: std::sync::Arc<GatewayConfig>,
) {
    while let Some(incoming) = endpoint.accept().await {
        let manager = manager.clone();
        let config = config.clone();
        let connection = match incoming.await {
            Ok(connection) => connection,
            Err(error) => {
                debug!(error = %error, "QUIC handshake failed");
                continue;
            }
        };

        tokio::spawn(async move {
            if let Err(error) = admit(&connection, manager, config).await {
                debug!(error = %error, peer_fault = error.is_peer_fault(), "admission rejected");
                connection.close(0u32.into(), b"admission rejected");
            }
        });
    }
    debug!("listener closed");
}

async fn admit(
    connection: &quinn::Connection,
    manager: std::sync::Arc<Mutex<doomvpn_session::SessionManager>>,
    config: std::sync::Arc<GatewayConfig>,
) -> Result<(), TransportError> {
    doomvpn_transport::verify_application_protocol(connection)?;
    let max_datagram = connection
        .max_datagram_size()
        .ok_or(TransportError::DatagramsUnsupported)?;
    let identity = doomvpn_transport::peer_identity(connection)?;

    let (mut send, mut recv) = tokio::time::timeout(ADMISSION_TIMEOUT, connection.accept_bi())
        .await
        .map_err(|_| TransportError::Timeout)??;

    let hello = doomvpn_transport::read_control_timeout(&mut recv, ADMISSION_TIMEOUT).await?;

    let (device_id, tenant, capabilities, nonce) = match hello {
        doomvpn_protocol::ControlMessage::Hello {
            device_id,
            tenant,
            capabilities,
            nonce,
            ..
        } => (device_id, tenant, capabilities, nonce),
        other => {
            warn!(
                kind = other.kind(),
                "expected HELLO as the first control frame"
            );
            return Err(TransportError::UnexpectedMessage);
        }
    };

    if device_id != identity.device_id || tenant != identity.tenant || tenant != config.tenant {
        send_rejection(
            &mut send,
            doomvpn_protocol::ErrorCode::Forbidden,
            "device identity does not match this deployment",
            false,
        )
        .await;
        return Err(TransportError::IdentityMismatch);
    }

    if !capabilities.iter().any(|item| item == "datagram") {
        send_rejection(
            &mut send,
            doomvpn_protocol::ErrorCode::DatagramsUnsupported,
            "client must negotiate datagram support",
            false,
        )
        .await;
        return Err(TransportError::DatagramsUnsupported);
    }

    let now = unix_now();
    let opened = {
        let mut guard = manager.lock().await;
        guard.open(identity.clone(), now)
    };
    let opened = match opened {
        Ok(opened) => opened,
        Err(error) => {
            let code = match error {
                SessionError::NoCapacity | SessionError::LeaseExhausted => {
                    doomvpn_protocol::ErrorCode::NoCapacity
                }
                SessionError::InvalidIdentity => doomvpn_protocol::ErrorCode::Unauthenticated,
                _ => doomvpn_protocol::ErrorCode::Internal,
            };
            send_rejection(&mut send, code, "session cannot be admitted", false).await;
            return Err(error.into());
        }
    };

    let resolver = config.lease_pool()?.gateway_address().to_string();
    let advertised = max_datagram
        .clamp(576, MAX_DATAGRAM_SIZE)
        .min(u16::MAX as usize) as u16;

    doomvpn_transport::write_control(
        &mut send,
        &doomvpn_protocol::ControlMessage::Accept {
            session_id: opened.session_id,
            epoch: opened.epoch,
            address: opened.lease.address,
            prefix_len: opened.lease.prefix_len,
            resolver,
            policy_generation: POLICY_GENERATION,
            max_datagram_size: advertised,
            expires_at_unix: opened.expires_at,
            session_grace_secs: opened.session_grace_secs,
            gateway_id: config.gateway_id.clone(),
            nonce,
        },
    )
    .await?;

    info!(
        session_lease = %opened.lease.address,
        session_id = opened.session_id,
        "session admitted"
    );

    let connection = connection.clone();
    tokio::spawn(async move {
        control_loop(connection, send, recv, manager, opened.session_id).await;
    });
    Ok(())
}

async fn send_rejection(
    send: &mut quinn::SendStream,
    code: doomvpn_protocol::ErrorCode,
    message: &str,
    retryable: bool,
) {
    let _ = doomvpn_transport::write_control(
        send,
        &doomvpn_protocol::ControlMessage::Error {
            code,
            message: message.to_string(),
            retryable,
        },
    )
    .await;
    // Give the client a chance to read the authenticated error before the
    // caller closes the connection.
    tokio::time::sleep(Duration::from_millis(120)).await;
}

/// Keeps one admitted path alive and handles bounded control traffic.
///
/// Version 1 admits one path per session. Attaching additional paths with
/// JOIN and reference-counted session lifetime lands with the data path.
async fn control_loop(
    connection: quinn::Connection,
    mut send: quinn::SendStream,
    mut recv: quinn::RecvStream,
    manager: std::sync::Arc<Mutex<doomvpn_session::SessionManager>>,
    session_id: u64,
) {
    loop {
        let message = match doomvpn_transport::read_control(&mut recv).await {
            Ok(message) => message,
            Err(error) => {
                debug!(error = %error, "control stream ended");
                break;
            }
        };
        match message {
            doomvpn_protocol::ControlMessage::Heartbeat { seq } => {
                if doomvpn_transport::write_control(
                    &mut send,
                    &doomvpn_protocol::ControlMessage::Heartbeat { seq },
                )
                .await
                .is_err()
                {
                    break;
                }
            }
            doomvpn_protocol::ControlMessage::Close { .. } => break,
            _ => {
                // JOIN and PATH_READY are accepted in the protocol but not yet
                // wired to scheduling in version 1.
            }
        }
    }

    manager.lock().await.close(session_id);
    connection.close(0u32.into(), b"session closed");
    debug!("session released");
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0)
}
