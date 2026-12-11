use doomvpn_protocol::{ErrorCode, ProtocolError};
use doomvpn_session::SessionError;
use thiserror::Error;

/// Transport, identity and handshake failures.
#[derive(Debug, Error)]
pub enum TransportError {
    #[error("io error: {0}")]
    Io(#[from] std::io::Error),

    #[error("TLS error: {0}")]
    Tls(#[from] rustls::Error),

    #[error("could not build TLS configuration")]
    CryptoConfig,

    #[error("could not add trust anchor: {0}")]
    TrustAnchor(rustls::Error),

    #[error("certificate generation failed: {0}")]
    Certificate(#[from] rcgen::Error),

    #[error("certificate or key PEM could not be parsed")]
    CertificateParse,

    #[error("connect failed: {0}")]
    Connect(#[from] quinn::ConnectError),

    #[error("connection failed: {0}")]
    Connection(#[from] quinn::ConnectionError),

    #[error("stream write failed: {0}")]
    Write(#[from] quinn::WriteError),

    #[error("stream read failed: {0}")]
    Read(#[from] quinn::ReadError),

    #[error("stream ended early: {0}")]
    ReadExact(#[from] quinn::ReadExactError),

    #[error("protocol error: {0}")]
    Protocol(#[from] ProtocolError),

    #[error("session error: {0}")]
    Session(#[from] SessionError),

    #[error("handshake timed out")]
    Timeout,

    #[error("peer did not negotiate QUIC DATAGRAM support")]
    DatagramsUnsupported,

    #[error("peer did not negotiate the doomvpn/1 application protocol")]
    ApplicationProtocolMissing,

    #[error("client certificate is required")]
    NoClientCertificate,

    #[error("certificate does not identify a device")]
    MissingIdentity,

    #[error("HELLO identity does not match the authenticated certificate")]
    IdentityMismatch,

    #[error("ACCEPT nonce does not match this handshake")]
    NonceMismatch,

    #[error("unexpected control message during handshake")]
    UnexpectedMessage,

    #[error("invalid server name")]
    InvalidServerName,

    #[error("gateway rejected the session: {code:?}: {message}")]
    Rejected {
        code: ErrorCode,
        message: String,
        retryable: bool,
    },
}

impl TransportError {
    /// Faults caused by the peer or by bad configuration, as opposed to local
    /// resource failures.
    pub fn is_peer_fault(&self) -> bool {
        matches!(
            self,
            Self::IdentityMismatch
                | Self::NonceMismatch
                | Self::UnexpectedMessage
                | Self::ApplicationProtocolMissing
                | Self::DatagramsUnsupported
                | Self::NoClientCertificate
                | Self::MissingIdentity
                | Self::Rejected { .. }
        )
    }
}
