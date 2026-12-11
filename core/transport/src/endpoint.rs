use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use doomvpn_protocol::ALPN;
use quinn::crypto::rustls::{QuicClientConfig, QuicServerConfig};
use quinn::{ClientConfig, Endpoint, ServerConfig, TransportConfig};
use rustls::server::WebPkiClientVerifier;
use rustls::RootCertStore;
use rustls_pki_types::{CertificateDer, PrivateKeyDer};

use crate::pki::{CertificateAuthority, Identity};
use crate::{install_crypto, TransportError, IDLE_TIMEOUT};

fn transport_config() -> TransportConfig {
    let mut transport = TransportConfig::default();
    if let Ok(timeout) = quinn::IdleTimeout::try_from(IDLE_TIMEOUT) {
        transport.max_idle_timeout(Some(timeout));
    }
    transport.datagram_receive_buffer_size(Some(1 << 20));
    transport
}

/// Builds a QUIC listener that requires a client certificate from this CA.
///
/// ALPN is pinned to `doomvpn/1` and 0-RTT is disabled, so a replayed early
/// data flight can never open a session.
pub fn server_endpoint(
    bind: SocketAddr,
    ca: &CertificateAuthority,
    identity: &Identity,
) -> Result<Endpoint, TransportError> {
    server_endpoint_with_roots(bind, ca.root_store()?, identity)
}

/// Same listener, with trust anchors supplied explicitly (PEM-loaded or
/// ephemeral).
pub fn server_endpoint_with_roots(
    bind: SocketAddr,
    roots: RootCertStore,
    identity: &Identity,
) -> Result<Endpoint, TransportError> {
    install_crypto();
    let verifier = WebPkiClientVerifier::builder(Arc::new(roots))
        .build()
        .map_err(|_| TransportError::CryptoConfig)?;

    let mut tls = rustls::ServerConfig::builder()
        .with_client_cert_verifier(verifier)
        .with_single_cert(identity.cert_chain.clone(), identity.key.clone_key())?;
    tls.alpn_protocols = vec![ALPN.to_vec()];
    tls.max_early_data_size = 0;

    let quic = QuicServerConfig::try_from(tls).map_err(|_| TransportError::CryptoConfig)?;
    let mut config = ServerConfig::with_crypto(Arc::new(quic));
    config.transport_config(Arc::new(transport_config()));

    Endpoint::server(config, bind).map_err(TransportError::Io)
}

/// Builds a client endpoint that trusts only this CA.
///
/// Passing `None` for the identity produces a client with no certificate: the
/// gateway rejects it, which is exactly what the negative tests assert.
pub fn client_endpoint(
    bind: SocketAddr,
    ca: &CertificateAuthority,
    identity: Option<&Identity>,
    alpn: &[u8],
) -> Result<Endpoint, TransportError> {
    client_endpoint_with_roots(bind, ca.root_store()?, identity, alpn)
}

/// Same client endpoint with explicit trust anchors.
pub fn client_endpoint_with_roots(
    bind: SocketAddr,
    roots: RootCertStore,
    identity: Option<&Identity>,
    alpn: &[u8],
) -> Result<Endpoint, TransportError> {
    install_crypto();
    let builder = rustls::ClientConfig::builder().with_root_certificates(roots);
    let mut tls = match identity {
        Some(identity) => {
            builder.with_client_auth_cert(identity.cert_chain.clone(), identity.key.clone_key())?
        }
        None => builder.with_no_client_auth(),
    };
    tls.alpn_protocols = vec![alpn.to_vec()];
    tls.enable_early_data = false;

    let quic = QuicClientConfig::try_from(tls).map_err(|_| TransportError::CryptoConfig)?;
    let mut config = ClientConfig::new(Arc::new(quic));
    config.transport_config(Arc::new(transport_config()));

    let mut endpoint = Endpoint::client(bind).map_err(TransportError::Io)?;
    endpoint.set_default_client_config(config);
    Ok(endpoint)
}

/// Loads one or more PEM certificates as trust anchors.
pub fn roots_from_pem(pem: &[u8]) -> Result<RootCertStore, TransportError> {
    let mut reader = std::io::Cursor::new(pem);
    let mut store = RootCertStore::empty();
    let mut found = false;
    for cert in rustls_pemfile::certs(&mut reader) {
        let cert = cert.map_err(|_| TransportError::CertificateParse)?;
        store.add(cert).map_err(TransportError::TrustAnchor)?;
        found = true;
    }
    if !found {
        return Err(TransportError::CertificateParse);
    }
    Ok(store)
}

/// Loads a certificate chain and private key from PEM.
pub fn identity_from_pem(cert_pem: &[u8], key_pem: &[u8]) -> Result<Identity, TransportError> {
    let mut reader = std::io::Cursor::new(cert_pem);
    let chain: Vec<CertificateDer<'static>> = rustls_pemfile::certs(&mut reader)
        .collect::<Result<Vec<_>, _>>()
        .map_err(|_| TransportError::CertificateParse)?;
    if chain.is_empty() {
        return Err(TransportError::CertificateParse);
    }

    let mut reader = std::io::Cursor::new(key_pem);
    let key: PrivateKeyDer<'static> = rustls_pemfile::private_key(&mut reader)
        .map_err(|_| TransportError::CertificateParse)?
        .ok_or(TransportError::CertificateParse)?;

    Ok(Identity {
        cert_chain: chain,
        key,
        cert_pem: String::from_utf8_lossy(cert_pem).to_string(),
        key_pem: String::from_utf8_lossy(key_pem).to_string(),
    })
}

/// True when the negotiated handshake selected exactly `doomvpn/1`.
pub(crate) fn negotiated_alpn(connection: &quinn::Connection) -> Option<Vec<u8>> {
    let data = connection.handshake_data()?;
    let data = data
        .downcast::<quinn::crypto::rustls::HandshakeData>()
        .ok()?;
    data.protocol
}

/// Explicitly checks the negotiated application protocol.
pub fn verify_application_protocol(connection: &quinn::Connection) -> Result<(), TransportError> {
    match negotiated_alpn(connection) {
        Some(protocol) if protocol == ALPN => Ok(()),
        _ => Err(TransportError::ApplicationProtocolMissing),
    }
}

/// Small helper used by the CLI to print the idle timeout that applies.
pub fn idle_timeout() -> Duration {
    IDLE_TIMEOUT
}
