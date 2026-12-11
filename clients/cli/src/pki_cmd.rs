use std::net::{IpAddr, Ipv4Addr};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use doomvpn_transport::CertificateAuthority;

/// Files written by `doomvpn pki`.
#[derive(Clone, Debug)]
pub struct LabPki {
    pub ca: PathBuf,
    pub gateway_cert: PathBuf,
    pub gateway_key: PathBuf,
    pub device_cert: PathBuf,
    pub device_key: PathBuf,
}

/// Creates a disposable CA plus one gateway and one device identity.
///
/// This is lab tooling: the CA key is written to disk next to the certificates
/// so the lab can be torn down and rebuilt without manual steps.
pub fn generate(out: &Path, server_name: &str, device_id: &str, tenant: &str) -> Result<LabPki> {
    let ca = CertificateAuthority::generate("DoomVpn Lab CA").context("generating CA")?;
    let gateway = ca
        .server_identity(&[server_name], &[IpAddr::V4(Ipv4Addr::LOCALHOST)])
        .context("issuing gateway identity")?;
    let device = ca
        .client_identity(device_id, tenant)
        .context("issuing device identity")?;

    std::fs::create_dir_all(out).with_context(|| format!("creating {}", out.display()))?;

    let paths = LabPki {
        ca: out.join("ca.pem"),
        gateway_cert: out.join("gateway.pem"),
        gateway_key: out.join("gateway.key"),
        device_cert: out.join("device.pem"),
        device_key: out.join("device.key"),
    };

    write_public(&paths.ca, ca.cert_pem().as_bytes())?;
    write_public(&paths.gateway_cert, gateway.cert_pem.as_bytes())?;
    write_private(&paths.gateway_key, gateway.key_pem.as_bytes())?;
    write_public(&paths.device_cert, device.cert_pem.as_bytes())?;
    write_private(&paths.device_key, device.key_pem.as_bytes())?;

    Ok(paths)
}

fn write_public(path: &Path, bytes: &[u8]) -> Result<()> {
    std::fs::write(path, bytes).with_context(|| format!("writing {}", path.display()))
}

fn write_private(path: &Path, bytes: &[u8]) -> Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        let mut file = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(path)
            .with_context(|| format!("creating {}", path.display()))?;
        std::io::Write::write_all(&mut file, bytes)
            .with_context(|| format!("writing {}", path.display()))?;
        Ok(())
    }
    #[cfg(not(unix))]
    {
        std::fs::write(path, bytes).with_context(|| format!("writing {}", path.display()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_all_lab_material() {
        let dir = tempfile::tempdir().unwrap();
        let pki = generate(dir.path(), "gateway.test", "device-01", "tenant-a").unwrap();
        for path in [
            &pki.ca,
            &pki.gateway_cert,
            &pki.gateway_key,
            &pki.device_cert,
            &pki.device_key,
        ] {
            assert!(path.exists(), "{} missing", path.display());
        }
        let key = std::fs::read_to_string(&pki.device_key).unwrap();
        assert!(key.contains("BEGIN PRIVATE KEY"));
    }
}
