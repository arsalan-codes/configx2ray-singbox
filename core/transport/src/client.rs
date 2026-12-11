use std::net::SocketAddr;
use std::time::Duration;

use doomvpn_protocol::{ControlMessage, PROTOCOL_VERSION};
use doomvpn_session::AddressLease;
use quinn::{Connection, Endpoint, RecvStream, SendStream};

use crate::endpoint::verify_application_protocol;
use crate::frames::{new_nonce, read_control_timeout, write_control};
use crate::TransportError;

/// Identity and capabilities presented in HELLO.
#[derive(Clone, Debug)]
pub struct HelloOptions {
    pub device_id: String,
    pub tenant: String,
    pub capabilities: Vec<String>,
}

impl HelloOptions {
    pub fn new(device_id: impl Into<String>, tenant: impl Into<String>) -> Self {
        Self {
            device_id: device_id.into(),
            tenant: tenant.into(),
            capabilities: vec!["datagram".into()],
        }
    }

    pub fn with_capability(mut self, capability: &str) -> Self {
        if !self.capabilities.iter().any(|item| item == capability) {
            self.capabilities.push(capability.to_string());
        }
        self
    }
}

/// Credentials presented in JOIN to attach a second path.
#[derive(Clone, Debug)]
pub struct JoinOptions {
    pub grant: String,
    pub path_id: u32,
}

/// Validated fields from the gateway's ACCEPT.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct AcceptInfo {
    pub session_id: u64,
    pub epoch: u32,
    pub lease: AddressLease,
    pub max_datagram_size: u16,
    pub expires_at_unix: u64,
    pub session_grace_secs: u32,
    pub path_id: u32,
}

/// An admitted QUIC path and its authenticated control stream.
pub struct ClientSession {
    pub connection: Connection,
    pub send: SendStream,
    pub recv: RecvStream,
    pub accept: AcceptInfo,
    pub resolver: String,
    pub gateway_id: String,
    pub policy_generation: u64,
}

/// Dials the gateway and opens a new logical session on this path.
///
/// Server identity is enforced by TLS using the CA passed to the endpoint; the
/// negotiated ALPN must be `doomvpn/1`, DATAGRAM must be available, and the
/// ACCEPT must echo this handshake's nonce.
pub async fn open_session(
    endpoint: &Endpoint,
    address: SocketAddr,
    server_name: &str,
    hello: HelloOptions,
    timeout: Duration,
) -> Result<ClientSession, TransportError> {
    tokio::time::timeout(timeout, async {
        let connection = connect(endpoint, address, server_name).await?;
        let (mut send, recv) = connection.open_bi().await?;
        let nonce = new_nonce();
        write_control(
            &mut send,
            &ControlMessage::Hello {
                version: PROTOCOL_VERSION,
                device_id: hello.device_id,
                tenant: hello.tenant,
                capabilities: hello.capabilities,
                nonce: nonce.clone(),
            },
        )
        .await?;
        finish_accept(connection, send, recv, &nonce).await
    })
    .await
    .map_err(|_| TransportError::Timeout)?
}

/// Attaches a second path to an existing session using a join grant.
pub async fn join_session(
    endpoint: &Endpoint,
    address: SocketAddr,
    server_name: &str,
    join: JoinOptions,
    timeout: Duration,
) -> Result<ClientSession, TransportError> {
    tokio::time::timeout(timeout, async {
        let connection = connect(endpoint, address, server_name).await?;
        let (mut send, recv) = connection.open_bi().await?;
        let nonce = new_nonce();
        write_control(
            &mut send,
            &ControlMessage::Join {
                grant: join.grant,
                path_id: join.path_id,
                nonce: nonce.clone(),
            },
        )
        .await?;
        finish_accept(connection, send, recv, &nonce).await
    })
    .await
    .map_err(|_| TransportError::Timeout)?
}

async fn connect(
    endpoint: &Endpoint,
    address: SocketAddr,
    server_name: &str,
) -> Result<Connection, TransportError> {
    let connection = endpoint.connect(address, server_name)?.await?;
    verify_application_protocol(&connection)?;
    if connection.max_datagram_size().is_none() {
        return Err(TransportError::DatagramsUnsupported);
    }
    Ok(connection)
}

async fn finish_accept(
    connection: Connection,
    send: SendStream,
    mut recv: RecvStream,
    nonce: &str,
) -> Result<ClientSession, TransportError> {
    let reply = read_control_timeout(&mut recv, Duration::from_secs(5)).await?;
    match reply {
        ControlMessage::Accept {
            session_id,
            epoch,
            address,
            prefix_len,
            resolver,
            policy_generation,
            max_datagram_size,
            expires_at_unix,
            session_grace_secs,
            gateway_id,
            path_id,
            nonce: echoed,
        } => {
            if echoed != nonce {
                // A reply from a different handshake must never be accepted.
                return Err(TransportError::NonceMismatch);
            }
            if session_id == 0 || epoch == 0 {
                return Err(TransportError::UnexpectedMessage);
            }
            Ok(ClientSession {
                connection,
                send,
                recv,
                accept: AcceptInfo {
                    session_id,
                    epoch,
                    lease: AddressLease {
                        address,
                        prefix_len,
                    },
                    max_datagram_size,
                    expires_at_unix,
                    session_grace_secs,
                    path_id,
                },
                resolver,
                gateway_id,
                policy_generation,
            })
        }
        ControlMessage::Error {
            code,
            message,
            retryable,
        } => Err(TransportError::Rejected {
            code,
            message,
            retryable,
        }),
        _ => Err(TransportError::UnexpectedMessage),
    }
}
