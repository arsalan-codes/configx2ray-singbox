use doomvpn_session::DeviceIdentity;
use quinn::Connection;
use rustls_pki_types::CertificateDer;
use x509_parser::prelude::*;

use crate::TransportError;

/// Extracts the device identity from the TLS-authenticated client certificate.
///
/// The transport, not the HELLO body, is the authority: CN is the device id and
/// OU is the tenant. A HELLO that disagrees is rejected by the gateway.
pub fn peer_identity(connection: &Connection) -> Result<DeviceIdentity, TransportError> {
    let identity = connection
        .peer_identity()
        .ok_or(TransportError::NoClientCertificate)?;
    let chain = identity
        .downcast::<Vec<CertificateDer<'static>>>()
        .map_err(|_| TransportError::NoClientCertificate)?;
    let leaf = chain.first().ok_or(TransportError::NoClientCertificate)?;

    let (_, certificate) =
        X509Certificate::from_der(leaf.as_ref()).map_err(|_| TransportError::MissingIdentity)?;

    let device_id = certificate
        .subject()
        .iter_common_name()
        .next()
        .and_then(|name| name.as_str().ok())
        .ok_or(TransportError::MissingIdentity)?;
    let tenant = certificate
        .subject()
        .iter_organizational_unit()
        .next()
        .and_then(|name| name.as_str().ok())
        .ok_or(TransportError::MissingIdentity)?;

    DeviceIdentity::new(device_id, tenant).map_err(|_| TransportError::MissingIdentity)
}
