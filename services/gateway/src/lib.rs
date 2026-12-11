use std::collections::{BTreeSet, HashMap};
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use doomvpn_protocol::{ControlMessage, Envelope, ErrorCode, PacketKind, MAX_DATAGRAM_SIZE};
use doomvpn_session::{AddressLease, DedupWindow, SessionError, SessionManager, Verdict};
use doomvpn_transport::{Identity, RootCertStore, TransportError};
use quinn::Endpoint;
use thiserror::Error;
use tokio::sync::Mutex;
use tracing::{debug, info, warn};

mod config;

pub use config::{ConfigError, GatewayConfig};

/// How long the gateway waits for the first control stream and frame.
const ADMISSION_TIMEOUT: Duration = Duration::from_secs(10);
/// Policy generation advertised in version 1.
pub const POLICY_GENERATION: u64 = 1;
/// Per-session flow table cap; exceeding it stops admitting new flows, never memory.
const MAX_FLOWS_PER_SESSION: usize = 256;
/// Global cap across sessions on this gateway process.
const MAX_TOTAL_FLOWS: usize = 16_384;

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

/// Everything shared by the accept loop and admitted paths.
struct GatewayState {
    manager: Arc<Mutex<SessionManager>>,
    paths: Mutex<HashMap<u64, BTreeSet<u32>>>,
    /// Duplicate windows shared by every path of one logical session.
    dedup: Mutex<HashMap<(u64, u32), DedupWindow>>,
    config: Arc<GatewayConfig>,
}

impl GatewayState {
    async fn attach_path(&self, session_id: u64, path_id: u32) {
        self.paths
            .lock()
            .await
            .entry(session_id)
            .or_default()
            .insert(path_id);
    }

    /// Removes a path; returns true when the session has no paths left.
    async fn detach_path(&self, session_id: u64, path_id: u32) -> bool {
        let mut guard = self.paths.lock().await;
        if let Some(paths) = guard.get_mut(&session_id) {
            paths.remove(&path_id);
            if paths.is_empty() {
                guard.remove(&session_id);
                return true;
            }
            return false;
        }
        true
    }
}

/// An admitted gateway listener.
pub struct Gateway {
    endpoint: Endpoint,
    state: Arc<GatewayState>,
}

/// Connection fields that survive admission and are needed by the data path.
struct Accepted {
    session_id: u64,
    epoch: u32,
    lease: AddressLease,
    expires_at_unix: u64,
    grace_secs: u32,
    path_id: u32,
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
        doomvpn_transport::install_crypto();
        let manager = Arc::new(Mutex::new(
            SessionManager::new(
                config.lease_pool()?,
                config.session_ttl_secs,
                config.grant_ttl_secs,
            )
            .with_limits(config.max_sessions, doomvpn_session::MAX_PATHS_PER_SESSION),
        ));
        let state = Arc::new(GatewayState {
            manager,
            paths: Mutex::new(HashMap::new()),
            dedup: Mutex::new(HashMap::new()),
            config: Arc::new(config),
        });
        let endpoint = doomvpn_transport::server_endpoint_with_roots(bind, roots, identity)?;
        Ok(Self { endpoint, state })
    }

    pub fn local_addr(&self) -> Result<SocketAddr, GatewayError> {
        self.endpoint
            .local_addr()
            .map_err(|_| GatewayError::NotListening)
    }

    pub fn manager(&self) -> Arc<Mutex<SessionManager>> {
        self.state.manager.clone()
    }

    /// Runs until Ctrl-C, then closes the listener.
    pub async fn run(self) -> anyhow::Result<()> {
        info!(
            gateway_id = %self.state.config.gateway_id,
            tenant = %self.state.config.tenant,
            bind = %self.local_addr().map(|a| a.to_string()).unwrap_or_default(),
            "gateway listening"
        );
        let endpoint = self.endpoint.clone();
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {
                info!("shutdown signal received");
                endpoint.close(0u32.into(), b"gateway shutdown");
            }
            _ = accept_loop(self.endpoint, self.state) => {}
        }
        Ok(())
    }

    /// Starts the accept loop in the background and returns a handle that
    /// closes the listener when dropped. Used by tests and the CLI demo.
    pub fn spawn(self) -> GatewayHandle {
        let endpoint = self.endpoint.clone();
        let state = self.state.clone();
        let task = tokio::spawn(accept_loop(self.endpoint, self.state));
        GatewayHandle {
            endpoint,
            state,
            task,
        }
    }
}

/// A running listener owned by tests.
pub struct GatewayHandle {
    endpoint: Endpoint,
    state: Arc<GatewayState>,
    task: tokio::task::JoinHandle<()>,
}

impl GatewayHandle {
    pub fn local_addr(&self) -> SocketAddr {
        self.endpoint.local_addr().expect("bound listener")
    }

    pub fn manager(&self) -> Arc<Mutex<SessionManager>> {
        self.state.manager.clone()
    }

    pub async fn active_sessions(&self) -> usize {
        self.state.manager.lock().await.active_sessions()
    }

    pub async fn paths_for(&self, session_id: u64) -> usize {
        self.state
            .paths
            .lock()
            .await
            .get(&session_id)
            .map(BTreeSet::len)
            .unwrap_or(0)
    }
}

impl Drop for GatewayHandle {
    fn drop(&mut self) {
        self.endpoint.close(0u32.into(), b"gateway stopped");
        self.task.abort();
    }
}

async fn accept_loop(endpoint: Endpoint, state: Arc<GatewayState>) {
    while let Some(incoming) = endpoint.accept().await {
        let state = state.clone();
        let connection = match incoming.await {
            Ok(connection) => connection,
            Err(error) => {
                debug!(error = %error, "QUIC handshake failed");
                continue;
            }
        };
        tokio::spawn(async move {
            if let Err(error) = admit(&connection, state).await {
                debug!(error = %error, peer_fault = error.is_peer_fault(), "admission rejected");
                connection.close(0u32.into(), b"admission rejected");
            }
        });
    }
    debug!("listener closed");
}

async fn admit(
    connection: &quinn::Connection,
    state: Arc<GatewayState>,
) -> Result<(), TransportError> {
    doomvpn_transport::verify_application_protocol(connection)?;
    let max_datagram = connection
        .max_datagram_size()
        .ok_or(TransportError::DatagramsUnsupported)?;
    let identity = doomvpn_transport::peer_identity(connection)?;

    let (mut send, mut recv) = tokio::time::timeout(ADMISSION_TIMEOUT, connection.accept_bi())
        .await
        .map_err(|_| TransportError::Timeout)??;

    let first = doomvpn_transport::read_control_timeout(&mut recv, ADMISSION_TIMEOUT).await?;
    let (accepted, nonce) = match first {
        ControlMessage::Hello {
            device_id,
            tenant,
            capabilities,
            nonce,
            ..
        } => {
            if device_id != identity.device_id
                || tenant != identity.tenant
                || tenant != state.config.tenant
            {
                send_rejection(
                    &mut send,
                    ErrorCode::Forbidden,
                    "device identity does not match this deployment",
                )
                .await;
                return Err(TransportError::IdentityMismatch);
            }
            if !capabilities.iter().any(|item| item == "datagram") {
                send_rejection(
                    &mut send,
                    ErrorCode::DatagramsUnsupported,
                    "client must negotiate datagram support",
                )
                .await;
                return Err(TransportError::DatagramsUnsupported);
            }

            let opened = state
                .manager
                .lock()
                .await
                .open(identity.clone(), unix_now());
            let opened = match opened {
                Ok(opened) => opened,
                Err(error) => {
                    let code = rejection_code(&error);
                    send_rejection(&mut send, code, "session cannot be admitted").await;
                    return Err(error.into());
                }
            };
            state.attach_path(opened.session_id, 0).await;
            (
                Accepted {
                    session_id: opened.session_id,
                    epoch: opened.epoch,
                    lease: opened.lease,
                    expires_at_unix: opened.expires_at,
                    grace_secs: opened.session_grace_secs,
                    path_id: 0,
                },
                nonce,
            )
        }
        ControlMessage::Join {
            grant,
            path_id,
            nonce,
        } => {
            let now = unix_now();
            let outcome = {
                let mut manager = state.manager.lock().await;
                match manager.resolve_grant(&grant, now) {
                    Ok(session_id) => {
                        match manager.join(session_id, &grant, &identity, path_id, now) {
                            Ok(()) => manager
                                .session(session_id)
                                .map(|session| Accepted {
                                    session_id,
                                    epoch: session.epoch(),
                                    lease: session.lease(),
                                    expires_at_unix: session.expires_at(),
                                    grace_secs: session.grace_secs(),
                                    path_id,
                                })
                                .ok_or(SessionError::UnknownSession(session_id)),
                            Err(error) => Err(error),
                        }
                    }
                    Err(error) => Err(error),
                }
            };
            let accepted = match outcome {
                Ok(accepted) => accepted,
                Err(error) => {
                    let code = rejection_code(&error);
                    send_rejection(&mut send, code, "join grant rejected").await;
                    return Err(error.into());
                }
            };
            state.attach_path(accepted.session_id, path_id).await;
            (accepted, nonce)
        }
        other => {
            warn!(kind = other.kind(), "expected HELLO or JOIN");
            send_rejection(
                &mut send,
                ErrorCode::Unauthenticated,
                "expected HELLO or JOIN",
            )
            .await;
            return Err(TransportError::UnexpectedMessage);
        }
    };

    let resolver = state.config.lease_pool()?.gateway_address().to_string();
    let advertised = max_datagram
        .clamp(576, MAX_DATAGRAM_SIZE)
        .min(u16::MAX as usize) as u16;

    doomvpn_transport::write_control(
        &mut send,
        &ControlMessage::Accept {
            session_id: accepted.session_id,
            epoch: accepted.epoch,
            address: accepted.lease.address,
            prefix_len: accepted.lease.prefix_len,
            resolver,
            policy_generation: POLICY_GENERATION,
            max_datagram_size: advertised,
            expires_at_unix: accepted.expires_at_unix,
            session_grace_secs: accepted.grace_secs,
            gateway_id: state.config.gateway_id.clone(),
            path_id: accepted.path_id,
            nonce,
        },
    )
    .await?;

    info!(
        session_lease = %accepted.lease.address,
        session_id = accepted.session_id,
        path_id = accepted.path_id,
        "path admitted"
    );

    let connection = connection.clone();
    tokio::spawn(run_path(connection, send, recv, state, accepted));
    Ok(())
}

/// Handles one admitted path: control frames and encrypted datagrams.
///
/// Version 1 echoes accepted envelopes so the harness can prove the round trip;
/// TUN egress replaces the echo in the next milestone step.
async fn run_path(
    connection: quinn::Connection,
    mut send: quinn::SendStream,
    mut recv: quinn::RecvStream,
    state: Arc<GatewayState>,
    accepted: Accepted,
) {
    loop {
        tokio::select! {
            message = doomvpn_transport::read_control(&mut recv) => {
                match message {
                    Ok(ControlMessage::Heartbeat { seq }) => {
                        if doomvpn_transport::write_control(&mut send, &ControlMessage::Heartbeat { seq }).await.is_err() {
                            break;
                        }
                    }
                    Ok(ControlMessage::Close { .. }) => break,
                    Ok(_) => {}
                    Err(error) => {
                        debug!(error = %error, "control stream ended");
                        break;
                    }
                }
            }
            datagram = connection.read_datagram() => {
                match datagram {
                    Ok(bytes) => {
                        if !handle_datagram(&bytes, &accepted, &state, &connection).await {
                            continue;
                        }
                    }
                    Err(error) => {
                        debug!(error = %error, "datagram path ended");
                        break;
                    }
                }
            }
        }
    }

    let empty = state
        .detach_path(accepted.session_id, accepted.path_id)
        .await;
    if empty {
        state.manager.lock().await.close(accepted.session_id);
        state
            .dedup
            .lock()
            .await
            .retain(|(session_id, _), _| *session_id != accepted.session_id);
    }
    connection.close(0u32.into(), b"path closed");
    debug!(
        session_id = accepted.session_id,
        path_id = accepted.path_id,
        "path released"
    );
}

/// Validates and echoes one inner packet envelope. Returns false when dropped.
async fn handle_datagram(
    bytes: &[u8],
    accepted: &Accepted,
    state: &GatewayState,
    connection: &quinn::Connection,
) -> bool {
    let envelope = match Envelope::decode(bytes) {
        Ok(envelope) => envelope,
        Err(_) => return false,
    };

    if envelope.kind != PacketKind::Data
        || envelope.session_id != accepted.session_id
        || envelope.epoch != accepted.epoch
        || envelope.flow_id == 0
        || envelope.sequence == 0
        || envelope.fragment
    {
        return false;
    }

    // One duplicate window per (session, flow), shared by every path so a copy
    // that arrived on another link is still recognised.
    let key = (accepted.session_id, envelope.flow_id);
    let new_copy = {
        let mut guard = state.dedup.lock().await;
        if !guard.contains_key(&key) {
            let session_flows = guard
                .keys()
                .filter(|(session_id, _)| *session_id == accepted.session_id)
                .count();
            if session_flows >= MAX_FLOWS_PER_SESSION || guard.len() >= MAX_TOTAL_FLOWS {
                return false;
            }
        }
        let window = guard.entry(key).or_insert_with(DedupWindow::with_default);
        window.check(envelope.sequence) == Verdict::New
    };

    if !new_copy {
        return false;
    }

    // Echo the exact authenticated datagram so the sender can verify integrity.
    let _ = connection.send_datagram(bytes::Bytes::copy_from_slice(bytes));
    true
}

async fn send_rejection(send: &mut quinn::SendStream, code: ErrorCode, message: &str) {
    let _ = doomvpn_transport::write_control(
        send,
        &ControlMessage::Error {
            code,
            message: message.to_string(),
            retryable: false,
        },
    )
    .await;
    // Give the client a chance to read the authenticated error before the
    // caller closes the connection.
    tokio::time::sleep(Duration::from_millis(120)).await;
}

fn rejection_code(error: &SessionError) -> ErrorCode {
    match error {
        SessionError::NoCapacity | SessionError::LeaseExhausted => ErrorCode::NoCapacity,
        SessionError::UnknownSession(_) => ErrorCode::UnknownSession,
        SessionError::SessionExpired(_) | SessionError::SessionClosed(_) => {
            ErrorCode::SessionExpired
        }
        SessionError::GrantMalformed | SessionError::GrantInvalid => ErrorCode::GrantInvalid,
        SessionError::GrantReused => ErrorCode::GrantReused,
        SessionError::GrantExpired => ErrorCode::GrantExpired,
        SessionError::IdentityMismatch => ErrorCode::Forbidden,
        SessionError::PathAlreadyAttached { .. } | SessionError::PathLimitReached(_) => {
            ErrorCode::PolicyViolation
        }
        SessionError::GrantLimitReached(_) => ErrorCode::NoCapacity,
        SessionError::InvalidIdentity => ErrorCode::Unauthenticated,
        SessionError::InvalidTransition { .. }
        | SessionError::InvalidLeasePool
        | SessionError::WindowTooSmall => ErrorCode::Internal,
    }
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|duration| duration.as_secs())
        .unwrap_or(0)
}
