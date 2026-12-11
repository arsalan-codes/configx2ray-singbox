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

/// Dials the gateway and completes HELLO/ACCEPT on one authenticated path.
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
    tokio::time::timeout(
        timeout,
        open_session_inner(endpoint, address, server_name, hello),
    )
    .await
    .map_err(|_| TransportError::Timeout)?
}

async fn open_session_inner(
    endpoint: &Endpoint,
    address: SocketAddr,
    server_name: &str,
    hello: HelloOptions,
) -> Result<ClientSession, TransportError> {
    let connecting = endpoint.connect(address, server_name)?;
    let connection = connecting.await?;
    verify_application_protocol(&connection)?;
    if connection.max_datagram_size().is_none() {
        return Err(TransportError::DatagramsUnsupported);
    }

    let (mut send, mut recv) = connection.open_bi().await?;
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

impl HelloOptions {
    /// Convenience for error tests that need an unreachable target.
    pub fn with_capability(mut self, capability: &str) -> Self {
        if !self.capabilities.iter().any(|item| item == capability) {
            self.capabilities.push(capability.to_string());
        }
        self
    }
}
