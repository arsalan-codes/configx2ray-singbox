//! Test and lab certificate material.
//!
//! The lab uses an ephemeral CA per run. Production deployments provision a
//! private CA out of band; this module is intentionally convenient rather than
//! a production key manager.

use std::net::IpAddr;

use rcgen::{
    BasicConstraints, Certificate, CertificateParams, DnType, ExtendedKeyUsagePurpose, IsCa,
    KeyPair, KeyUsagePurpose, SanType,
};
use rustls::RootCertStore;
use rustls_pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};

use crate::TransportError;

/// CA private key plus the certificate it signed for itself.
pub struct CertificateAuthority {
    cert: Certificate,
    key: KeyPair,
}

/// A certificate chain and its private key, ready for rustls.
pub struct Identity {
    pub cert_chain: Vec<CertificateDer<'static>>,
    pub key: PrivateKeyDer<'static>,
    pub cert_pem: String,
    pub key_pem: String,
}

impl Identity {
    pub fn der(&self) -> CertificateDer<'static> {
        self.cert_chain[0].clone()
    }
}

impl CertificateAuthority {
    /// Creates a fresh self-signed CA for one lab run.
    pub fn generate(common_name: &str) -> Result<Self, TransportError> {
        let key = KeyPair::generate()?;
        let mut params = CertificateParams::new(Vec::new())?;
        params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        params.key_usages = vec![
            KeyUsagePurpose::KeyCertSign,
            KeyUsagePurpose::CrlSign,
            KeyUsagePurpose::DigitalSignature,
        ];
        params
            .distinguished_name
            .push(DnType::CommonName, common_name);
        let cert = params.self_signed(&key)?;
        Ok(Self { cert, key })
    }

    pub fn cert_der(&self) -> CertificateDer<'static> {
        self.cert.der().clone()
    }

    pub fn cert_pem(&self) -> String {
        self.cert.pem()
    }

    pub fn root_store(&self) -> Result<RootCertStore, TransportError> {
        let mut store = RootCertStore::empty();
        store
            .add(self.cert_der())
            .map_err(TransportError::TrustAnchor)?;
        Ok(store)
    }

    /// Issues a gateway certificate for the given DNS names and IP addresses.
    pub fn server_identity(
        &self,
        dns_names: &[&str],
        ip_addresses: &[IpAddr],
    ) -> Result<Identity, TransportError> {
        let mut params = CertificateParams::new(
            dns_names
                .iter()
                .map(|name| name.to_string())
                .collect::<Vec<_>>(),
        )?;
        for address in ip_addresses {
            params.subject_alt_names.push(SanType::IpAddress(*address));
        }
        params
            .distinguished_name
            .push(DnType::CommonName, "doomvpn-gateway");
        params.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
        params.key_usages = vec![
            KeyUsagePurpose::DigitalSignature,
            KeyUsagePurpose::KeyEncipherment,
        ];
        self.sign(params)
    }

    /// Issues a device certificate. The CN carries the device identifier and
    /// the OU carries the tenant; both are re-checked against HELLO.
    pub fn client_identity(
        &self,
        device_id: &str,
        tenant: &str,
    ) -> Result<Identity, TransportError> {
        let mut params = CertificateParams::new(Vec::new())?;
        params
            .distinguished_name
            .push(DnType::CommonName, device_id);
        params
            .distinguished_name
            .push(DnType::OrganizationalUnitName, tenant);
        params.extended_key_usages = vec![ExtendedKeyUsagePurpose::ClientAuth];
        params.key_usages = vec![KeyUsagePurpose::DigitalSignature];
        self.sign(params)
    }

    fn sign(&self, params: CertificateParams) -> Result<Identity, TransportError> {
        let key = KeyPair::generate()?;
        let cert = params.signed_by(&key, &self.cert, &self.key)?;
        let key_pem = key.serialize_pem();
        Ok(Identity {
            cert_chain: vec![cert.der().clone()],
            key: PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key.serialize_der())),
            cert_pem: cert.pem(),
            key_pem,
        })
    }
}

#[cfg(test)]
mod tests {
    use x509_parser::prelude::*;

    use super::*;

    #[test]
    fn issues_distinct_server_and_client_certificates() {
        let ca = CertificateAuthority::generate("DoomVpn Test CA").unwrap();
        let server = ca
            .server_identity(&["gateway.test"], &["127.0.0.1".parse().unwrap()])
            .unwrap();
        let client = ca.client_identity("device-01", "tenant-a").unwrap();

        assert_ne!(server.der(), client.der());
        assert_eq!(ca.root_store().unwrap().len(), 1);
        assert!(server.cert_pem.contains("BEGIN CERTIFICATE"));
        assert!(client.key_pem.contains("BEGIN PRIVATE KEY"));

        let der = client.der();
        let (_, parsed) = X509Certificate::from_der(&der).unwrap();
        let common_name = parsed
            .subject()
            .iter_common_name()
            .next()
            .unwrap()
            .as_str()
            .unwrap();
        let unit = parsed
            .subject()
            .iter_organizational_unit()
            .next()
            .unwrap()
            .as_str()
            .unwrap();
        assert_eq!(common_name, "device-01");
        assert_eq!(unit, "tenant-a");
        assert!(parsed.extended_key_usage().is_ok());
    }

    #[test]
    fn two_cas_do_not_share_trust_anchors() {
        let a = CertificateAuthority::generate("CA A").unwrap();
        let b = CertificateAuthority::generate("CA B").unwrap();
        assert_ne!(a.cert_der(), b.cert_der());
    }
}
