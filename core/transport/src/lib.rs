//! QUIC transport for DoomVpn.
//!
//! One QUIC connection is established per eligible physical path. QUIC v1 with
//! TLS 1.3 provides confidentiality, integrity and server authentication; the
//! client is authenticated with a certificate issued by the deployment CA.
//! 0-RTT is disabled. QUIC DATAGRAM support is required and explicitly checked
//! before a session is admitted.
//!
//! This crate owns transport setup and the authenticated control stream. The
//! logical session, address leases and join grants live in `doomvpn-session`;
//! the scheduling decision layer lives in `doomvpn-scheduler`.

mod client;
mod endpoint;
mod error;
mod frames;
mod identity;
pub mod pki;

pub use client::{
    join_session, open_session, AcceptInfo, ClientSession, HelloOptions, JoinOptions,
};
pub use endpoint::{
    client_endpoint, client_endpoint_with_roots, identity_from_pem, idle_timeout, roots_from_pem,
    server_endpoint, server_endpoint_with_roots, verify_application_protocol,
};
pub use error::TransportError;
pub use frames::{new_nonce, read_control, read_control_timeout, write_control};
pub use identity::peer_identity;
pub use pki::{CertificateAuthority, Identity};
pub use rustls::RootCertStore;

use std::sync::Once;
use std::time::Duration;

/// Budget for one complete handshake, from dial to ACCEPT.
pub const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);

/// Idle timeout advertised on every endpoint.
pub const IDLE_TIMEOUT: Duration = Duration::from_secs(60);

/// Install the process-level rustls crypto provider exactly once.
pub fn install_crypto() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        // The ring provider is the reviewed, widely deployed option; post-quantum
        // key exchange is not part of protocol version 1.
        #[allow(deprecated)]
        let _ = rustls::crypto::ring::default_provider().install_default();
    });
}
