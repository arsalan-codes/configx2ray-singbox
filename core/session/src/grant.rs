use base64::Engine;
use hmac::{Hmac, Mac};
use rand::RngCore;
use sha2::Sha256;
use subtle::ConstantTimeEq;

use crate::{SessionError, UnixSeconds};

pub(crate) const GRANT_SECRET_LEN: usize = 32;
const GRANT_ID_BYTES: usize = 16;
type HmacSha256 = Hmac<Sha256>;

/// Server-side record for one issued join grant.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct JoinGrant {
    pub id: String,
    pub session_id: u64,
    pub epoch: u32,
    pub device_id: String,
    pub tenant: String,
    pub expires_at: UnixSeconds,
    pub used: bool,
}

/// Derives the opaque token handed to the client.
///
/// Layout: `{id}.{hex tag}` where the tag is HMAC-SHA256 over the grant's
/// binding fields. A token is useless without the server secret, and the id
/// alone never grants access.
pub(crate) fn issue_token(secret: &[u8; GRANT_SECRET_LEN], grant: &JoinGrant) -> String {
    let tag = tag_for(secret, grant);
    format!("{}.{}", grant.id, hex::encode(tag))
}

pub(crate) fn new_grant_id() -> String {
    let mut bytes = [0u8; GRANT_ID_BYTES];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(bytes)
}

pub(crate) fn parse_token(token: &str) -> Result<(&str, Vec<u8>), SessionError> {
    let (id, tag) = token.split_once('.').ok_or(SessionError::GrantMalformed)?;
    if id.len() != 22
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(SessionError::GrantMalformed);
    }
    if tag.len() != 64 || !tag.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(SessionError::GrantMalformed);
    }
    let tag = hex::decode(tag).map_err(|_| SessionError::GrantMalformed)?;
    if tag.len() != 32 {
        return Err(SessionError::GrantMalformed);
    }
    Ok((id, tag))
}

/// Verifies a presented token against the stored grant in constant time.
pub(crate) fn verify_token(
    secret: &[u8; GRANT_SECRET_LEN],
    grant: &JoinGrant,
    tag: &[u8],
) -> Result<(), SessionError> {
    let expected = tag_for(secret, grant);
    if expected.len() == tag.len() && bool::from(expected.ct_eq(tag)) {
        Ok(())
    } else {
        Err(SessionError::GrantInvalid)
    }
}

fn tag_for(secret: &[u8; GRANT_SECRET_LEN], grant: &JoinGrant) -> [u8; 32] {
    let mut mac = HmacSha256::new_from_slice(secret).expect("HMAC accepts any key size");
    mac.update(b"doomvpn-join-grant-v1\0");
    mac.update(&grant.session_id.to_be_bytes());
    mac.update(&grant.epoch.to_be_bytes());
    mac.update(&(grant.device_id.len() as u32).to_be_bytes());
    mac.update(grant.device_id.as_bytes());
    mac.update(&(grant.tenant.len() as u32).to_be_bytes());
    mac.update(grant.tenant.as_bytes());
    mac.update(&grant.expires_at.to_be_bytes());
    mac.update(grant.id.as_bytes());
    let digest = mac.finalize().into_bytes();
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn grant() -> JoinGrant {
        JoinGrant {
            id: new_grant_id(),
            session_id: 7,
            epoch: 3,
            device_id: "device-01".into(),
            tenant: "tenant-a".into(),
            expires_at: 1000,
            used: false,
        }
    }

    #[test]
    fn ids_are_url_safe_and_unique() {
        let a = new_grant_id();
        let b = new_grant_id();
        assert_eq!(a.len(), 22);
        assert_ne!(a, b);
        assert!(a
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_'));
    }

    #[test]
    fn token_round_trips_and_rejects_tampering() {
        let secret = [9u8; GRANT_SECRET_LEN];
        let grant = grant();
        let token = issue_token(&secret, &grant);
        let (id, tag) = parse_token(&token).expect("parse");
        assert_eq!(id, grant.id);
        verify_token(&secret, &grant, &tag).expect("valid token");

        let mut tampered = grant.clone();
        tampered.session_id = 8;
        assert_eq!(
            verify_token(&secret, &tampered, &tag),
            Err(SessionError::GrantInvalid)
        );

        assert!(matches!(
            parse_token("not-a-token"),
            Err(SessionError::GrantMalformed)
        ));
        assert!(matches!(
            parse_token(&format!("{}.zz", grant.id)),
            Err(SessionError::GrantMalformed)
        ));
    }
}
