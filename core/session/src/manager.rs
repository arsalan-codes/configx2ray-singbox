use std::collections::{BTreeMap, HashMap};

use rand::RngCore;

use crate::grant::{self, JoinGrant, GRANT_SECRET_LEN};
use crate::lease::{AddressLease, LeasePool};
use crate::state::{PathState, TunnelState};
use crate::{SessionError, UnixSeconds};

pub const MAX_PATHS_PER_SESSION: usize = 4;
pub const MAX_SESSIONS: usize = 4096;
const MAX_GRANTS_PER_SESSION: usize = 16;
pub const DEFAULT_SESSION_TTL_SECS: UnixSeconds = 12 * 60 * 60;
pub const DEFAULT_GRANT_TTL_SECS: UnixSeconds = 60;
const MAX_GRANT_TTL_SECS: UnixSeconds = 300;
const MAX_IDENTITY_FIELD: usize = 96;

/// Authenticated device identity, derived from the client certificate by the
/// transport and re-checked against HELLO.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct DeviceIdentity {
    pub device_id: String,
    pub tenant: String,
}

impl DeviceIdentity {
    pub fn new(
        device_id: impl Into<String>,
        tenant: impl Into<String>,
    ) -> Result<Self, SessionError> {
        let identity = Self {
            device_id: device_id.into(),
            tenant: tenant.into(),
        };
        if !valid_field(&identity.device_id) || !valid_field(&identity.tenant) {
            return Err(SessionError::InvalidIdentity);
        }
        Ok(identity)
    }
}

fn valid_field(value: &str) -> bool {
    !value.is_empty() && value.len() <= MAX_IDENTITY_FIELD && !value.chars().any(|c| c.is_control())
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PathBinding {
    pub path_id: u32,
    pub attached_at: UnixSeconds,
    pub state: PathState,
}

/// One logical tunnel.
#[derive(Clone, Debug)]
pub struct Session {
    id: u64,
    epoch: u32,
    identity: DeviceIdentity,
    lease: AddressLease,
    created_at: UnixSeconds,
    expires_at: UnixSeconds,
    grace_secs: u32,
    state: TunnelState,
    closed: bool,
    paths: BTreeMap<u32, PathBinding>,
}

impl Session {
    pub fn id(&self) -> u64 {
        self.id
    }
    pub fn epoch(&self) -> u32 {
        self.epoch
    }
    pub fn identity(&self) -> &DeviceIdentity {
        &self.identity
    }
    pub fn lease(&self) -> AddressLease {
        self.lease
    }
    pub fn created_at(&self) -> UnixSeconds {
        self.created_at
    }
    pub fn expires_at(&self) -> UnixSeconds {
        self.expires_at
    }
    pub fn grace_secs(&self) -> u32 {
        self.grace_secs
    }
    pub fn state(&self) -> TunnelState {
        self.state
    }
    pub fn is_closed(&self) -> bool {
        self.closed
    }
    pub fn paths(&self) -> &BTreeMap<u32, PathBinding> {
        &self.paths
    }
    pub fn path_count(&self) -> usize {
        self.paths.len()
    }

    pub fn is_expired(&self, now: UnixSeconds) -> bool {
        now >= self.expires_at
    }

    fn ensure_live(&self, now: UnixSeconds) -> Result<(), SessionError> {
        if self.closed {
            return Err(SessionError::SessionClosed(self.id));
        }
        if self.is_expired(now) {
            return Err(SessionError::SessionExpired(self.id));
        }
        Ok(())
    }
}

/// Details returned when a new session is admitted.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OpenedSession {
    pub session_id: u64,
    pub epoch: u32,
    pub lease: AddressLease,
    pub expires_at: UnixSeconds,
    pub session_grace_secs: u32,
}

/// Result of a periodic expiry sweep.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MaintenanceReport {
    pub expired_sessions: Vec<u64>,
    pub purged_grants: usize,
}

/// Authoritative gateway state for one process.
#[derive(Debug)]
pub struct SessionManager {
    leases: LeasePool,
    secret: [u8; GRANT_SECRET_LEN],
    sessions: HashMap<u64, Session>,
    grants: HashMap<String, JoinGrant>,
    session_ttl: UnixSeconds,
    grant_ttl: UnixSeconds,
    max_sessions: usize,
    max_paths: usize,
}

impl SessionManager {
    pub fn new(leases: LeasePool, session_ttl: UnixSeconds, grant_ttl: UnixSeconds) -> Self {
        let mut secret = [0u8; GRANT_SECRET_LEN];
        rand::rngs::OsRng.fill_bytes(&mut secret);
        Self::with_secret(leases, session_ttl, grant_ttl, secret)
    }

    pub fn with_secret(
        leases: LeasePool,
        session_ttl: UnixSeconds,
        grant_ttl: UnixSeconds,
        secret: [u8; GRANT_SECRET_LEN],
    ) -> Self {
        Self {
            leases,
            secret,
            sessions: HashMap::new(),
            grants: HashMap::new(),
            session_ttl: session_ttl.max(1),
            grant_ttl: grant_ttl.clamp(1, MAX_GRANT_TTL_SECS),
            max_sessions: MAX_SESSIONS,
            max_paths: MAX_PATHS_PER_SESSION,
        }
    }

    pub fn with_limits(mut self, max_sessions: usize, max_paths: usize) -> Self {
        self.max_sessions = max_sessions.max(1);
        self.max_paths = max_paths.max(1);
        self
    }

    pub fn active_sessions(&self) -> usize {
        self.sessions.len()
    }

    pub fn grants_issued(&self) -> usize {
        self.grants.len()
    }

    pub fn session(&self, session_id: u64) -> Option<&Session> {
        self.sessions.get(&session_id)
    }

    /// Admits a new logical session and leases an address.
    pub fn open(
        &mut self,
        identity: DeviceIdentity,
        now: UnixSeconds,
    ) -> Result<OpenedSession, SessionError> {
        self.maintenance(now);
        if self.sessions.len() >= self.max_sessions {
            return Err(SessionError::NoCapacity);
        }
        let lease = self.leases.allocate()?;
        let (session_id, epoch) = self.fresh_ids()?;

        let session = Session {
            id: session_id,
            epoch,
            identity,
            lease,
            created_at: now,
            expires_at: now.saturating_add(self.session_ttl),
            grace_secs: 30,
            state: TunnelState::Authenticating,
            closed: false,
            paths: BTreeMap::new(),
        };
        let opened = OpenedSession {
            session_id,
            epoch,
            lease,
            expires_at: session.expires_at,
            session_grace_secs: session.grace_secs,
        };
        self.sessions.insert(session_id, session);
        Ok(opened)
    }

    /// Issues a short-lived, single-use grant that can attach one more path.
    pub fn issue_grant(
        &mut self,
        session_id: u64,
        now: UnixSeconds,
    ) -> Result<String, SessionError> {
        let (expires_at, epoch, device_id, tenant) = {
            let session = self
                .sessions
                .get(&session_id)
                .ok_or(SessionError::UnknownSession(session_id))?;
            session.ensure_live(now)?;
            if session.path_count() >= self.max_paths {
                return Err(SessionError::PathLimitReached(session_id));
            }
            (
                session.expires_at,
                session.epoch,
                session.identity.device_id.clone(),
                session.identity.tenant.clone(),
            )
        };

        self.prune_session_grants(session_id, now);
        let outstanding = self
            .grants
            .values()
            .filter(|grant| grant.session_id == session_id)
            .count();
        if outstanding >= MAX_GRANTS_PER_SESSION {
            return Err(SessionError::GrantLimitReached(session_id));
        }

        let grant = JoinGrant {
            id: grant::new_grant_id(),
            session_id,
            epoch,
            device_id,
            tenant,
            expires_at: now.saturating_add(self.grant_ttl).min(expires_at),
            used: false,
        };
        let token = grant::issue_token(&self.secret, &grant);
        self.grants.insert(grant.id.clone(), grant);
        Ok(token)
    }

    /// Drops expired unused grants and, when the per-session cap is reached,
    /// the oldest burned grants. Live sessions stay bounded without losing
    /// recent reuse detection.
    fn prune_session_grants(&mut self, session_id: u64, now: UnixSeconds) {
        self.grants.retain(|_, grant| {
            grant.session_id != session_id || grant.used || grant.expires_at > now
        });
        let mut count = self
            .grants
            .values()
            .filter(|grant| grant.session_id == session_id)
            .count();
        if count < MAX_GRANTS_PER_SESSION {
            return;
        }
        let mut used: Vec<(UnixSeconds, String)> = self
            .grants
            .values()
            .filter(|grant| grant.session_id == session_id && grant.used)
            .map(|grant| (grant.expires_at, grant.id.clone()))
            .collect();
        used.sort();
        for (_, id) in used {
            if count < MAX_GRANTS_PER_SESSION {
                break;
            }
            if self.grants.remove(&id).is_some() {
                count -= 1;
            }
        }
    }

    /// Validates a presented grant and returns the session it belongs to,
    /// without consuming it. Used to route a JOIN on a new connection.
    pub fn resolve_grant(&self, token: &str, now: UnixSeconds) -> Result<u64, SessionError> {
        let (grant_id, tag) = grant::parse_token(token)?;
        let stored = self
            .grants
            .get(grant_id)
            .ok_or(SessionError::GrantInvalid)?;
        grant::verify_token(&self.secret, stored, &tag)?;
        if stored.used {
            return Err(SessionError::GrantReused);
        }
        if now >= stored.expires_at {
            return Err(SessionError::GrantExpired);
        }
        let session = self
            .sessions
            .get(&stored.session_id)
            .ok_or(SessionError::UnknownSession(stored.session_id))?;
        session.ensure_live(now)?;
        if session.epoch != stored.epoch {
            return Err(SessionError::GrantInvalid);
        }
        Ok(session.id)
    }

    /// Redeems a join grant and attaches a path to an existing session.
    ///
    /// The token is verified before any grant state is revealed, then burned
    /// atomically. A session identifier alone is never sufficient.
    pub fn join(
        &mut self,
        session_id: u64,
        token: &str,
        identity: &DeviceIdentity,
        path_id: u32,
        now: UnixSeconds,
    ) -> Result<(), SessionError> {
        let (grant_id, tag) = grant::parse_token(token)?;

        let session = self
            .sessions
            .get(&session_id)
            .ok_or(SessionError::UnknownSession(session_id))?;
        session.ensure_live(now)?;

        let stored = self
            .grants
            .get(grant_id)
            .ok_or(SessionError::GrantInvalid)?;
        grant::verify_token(&self.secret, stored, &tag)?;

        if stored.used {
            return Err(SessionError::GrantReused);
        }
        if now >= stored.expires_at {
            return Err(SessionError::GrantExpired);
        }
        if stored.session_id != session.id || stored.epoch != session.epoch {
            return Err(SessionError::GrantInvalid);
        }
        if stored.device_id != identity.device_id || stored.tenant != identity.tenant {
            return Err(SessionError::IdentityMismatch);
        }
        if session.paths.contains_key(&path_id) {
            return Err(SessionError::PathAlreadyAttached {
                session_id,
                path_id,
            });
        }
        if session.path_count() >= self.max_paths {
            return Err(SessionError::PathLimitReached(session_id));
        }

        // Burn the grant first so a concurrent or retried redemption fails.
        if let Some(grant) = self.grants.get_mut(grant_id) {
            grant.used = true;
        }
        if let Some(session) = self.sessions.get_mut(&session_id) {
            session.paths.insert(
                path_id,
                PathBinding {
                    path_id,
                    attached_at: now,
                    state: PathState::Validating,
                },
            );
        }
        Ok(())
    }

    /// Validates that a session identifier and epoch are still authoritative.
    pub fn validate(
        &self,
        session_id: u64,
        epoch: u32,
        now: UnixSeconds,
    ) -> Result<&Session, SessionError> {
        let session = self
            .sessions
            .get(&session_id)
            .ok_or(SessionError::UnknownSession(session_id))?;
        session.ensure_live(now)?;
        if session.epoch != epoch {
            // A stale epoch is never silently reused.
            return Err(SessionError::SessionExpired(session_id));
        }
        Ok(session)
    }

    pub fn set_tunnel_state(
        &mut self,
        session_id: u64,
        next: TunnelState,
    ) -> Result<(), SessionError> {
        let session = self
            .sessions
            .get_mut(&session_id)
            .ok_or(SessionError::UnknownSession(session_id))?;
        session.state = session.state.transition(next)?;
        Ok(())
    }

    pub fn set_path_state(
        &mut self,
        session_id: u64,
        path_id: u32,
        next: PathState,
    ) -> Result<(), SessionError> {
        let session = self
            .sessions
            .get_mut(&session_id)
            .ok_or(SessionError::UnknownSession(session_id))?;
        let binding = session
            .paths
            .get_mut(&path_id)
            .ok_or(SessionError::UnknownSession(session_id))?;
        binding.state = binding.state.transition(next)?;
        Ok(())
    }

    /// Explicit close: removes the session and every grant issued for it.
    pub fn close(&mut self, session_id: u64) {
        if let Some(session) = self.sessions.remove(&session_id) {
            self.leases.release(session.lease);
            self.grants
                .retain(|_, grant| grant.session_id != session_id);
        }
    }

    /// Expiry sweep. Returns what changed so the caller can log aggregate
    /// counts without per-session identifiers leaving the process.
    pub fn maintenance(&mut self, now: UnixSeconds) -> MaintenanceReport {
        let expired: Vec<u64> = self
            .sessions
            .values()
            .filter(|session| session.closed || session.is_expired(now))
            .map(|session| session.id)
            .collect();

        for session_id in &expired {
            self.close(*session_id);
        }

        let before = self.grants.len();
        self.grants
            .retain(|_, grant| grant.expires_at > now || grant.used);
        MaintenanceReport {
            expired_sessions: expired,
            purged_grants: before - self.grants.len(),
        }
    }

    fn fresh_ids(&self) -> Result<(u64, u32), SessionError> {
        for _ in 0..16 {
            let mut bytes = [0u8; 12];
            rand::rngs::OsRng.fill_bytes(&mut bytes);
            let session_id = u64::from_be_bytes(bytes[0..8].try_into().expect("fixed slice"));
            let epoch = u32::from_be_bytes(bytes[8..12].try_into().expect("fixed slice"));
            if session_id != 0 && epoch != 0 && !self.sessions.contains_key(&session_id) {
                return Ok((session_id, epoch));
            }
        }
        Err(SessionError::NoCapacity)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn manager() -> SessionManager {
        SessionManager::with_secret(
            LeasePool::new("10.66.0.0".parse().unwrap(), 16).unwrap(),
            DEFAULT_SESSION_TTL_SECS,
            DEFAULT_GRANT_TTL_SECS,
            [3u8; GRANT_SECRET_LEN],
        )
    }

    fn identity(device: &str) -> DeviceIdentity {
        DeviceIdentity::new(device, "tenant-a").unwrap()
    }

    #[test]
    fn open_leases_unique_addresses_and_random_ids() {
        let mut manager = manager();
        let a = manager.open(identity("device-a"), 1_000).unwrap();
        let b = manager.open(identity("device-b"), 1_000).unwrap();
        assert_ne!(a.session_id, b.session_id);
        assert_ne!(a.epoch, b.epoch);
        assert_ne!(a.lease.address, b.lease.address);
        assert_eq!(a.expires_at, 1_000 + DEFAULT_SESSION_TTL_SECS);
        assert_eq!(manager.active_sessions(), 2);
    }

    #[test]
    fn join_requires_a_single_use_grant_bound_to_identity() {
        let mut manager = manager();
        let opened = manager.open(identity("device-a"), 100).unwrap();
        let not_before_open = manager.issue_grant(opened.session_id, 100).unwrap();

        // Wrong device and wrong tenant are rejected.
        assert_eq!(
            manager.join(
                opened.session_id,
                &not_before_open,
                &identity("device-b"),
                1,
                101
            ),
            Err(SessionError::IdentityMismatch)
        );
        let other_tenant = DeviceIdentity::new("device-a", "tenant-b").unwrap();
        assert_eq!(
            manager.join(opened.session_id, &not_before_open, &other_tenant, 1, 101),
            Err(SessionError::IdentityMismatch)
        );

        // The valid redemption succeeds exactly once.
        manager
            .join(
                opened.session_id,
                &not_before_open,
                &identity("device-a"),
                1,
                101,
            )
            .unwrap();
        assert_eq!(manager.session(opened.session_id).unwrap().path_count(), 1);

        assert_eq!(
            manager.join(
                opened.session_id,
                &not_before_open,
                &identity("device-a"),
                2,
                102
            ),
            Err(SessionError::GrantReused)
        );
    }

    #[test]
    fn grants_expire_and_are_bound_to_their_session() {
        let mut manager = manager();
        let a = manager.open(identity("device-a"), 100).unwrap();
        let b = manager.open(identity("device-a"), 100).unwrap();
        let token = manager.issue_grant(a.session_id, 100).unwrap();

        assert_eq!(
            manager.join(b.session_id, &token, &identity("device-a"), 1, 100),
            Err(SessionError::GrantInvalid)
        );

        let late = 100 + DEFAULT_GRANT_TTL_SECS + 1;
        assert_eq!(
            manager.join(a.session_id, &token, &identity("device-a"), 1, late),
            Err(SessionError::GrantExpired)
        );
    }

    #[test]
    fn tampered_tokens_and_unknown_sessions_are_rejected() {
        let mut manager = manager();
        let opened = manager.open(identity("device-a"), 10).unwrap();
        let token = manager.issue_grant(opened.session_id, 10).unwrap();

        let mut tampered = token.clone();
        tampered.pop();
        tampered.push(if token.ends_with('0') { '1' } else { '0' });
        assert_eq!(
            manager.join(opened.session_id, &tampered, &identity("device-a"), 1, 11),
            Err(SessionError::GrantInvalid)
        );

        assert_eq!(
            manager.join(999_999, &token, &identity("device-a"), 1, 11),
            Err(SessionError::UnknownSession(999_999))
        );
        assert_eq!(
            manager.join(opened.session_id, "garbage", &identity("device-a"), 1, 11),
            Err(SessionError::GrantMalformed)
        );
    }

    #[test]
    fn path_limit_and_duplicate_path_are_enforced() {
        let mut manager = manager().with_limits(8, 1);
        let opened = manager.open(identity("device-a"), 1).unwrap();

        let first = manager.issue_grant(opened.session_id, 1).unwrap();
        manager
            .join(opened.session_id, &first, &identity("device-a"), 1, 2)
            .unwrap();

        let duplicate = manager.issue_grant(opened.session_id, 2);
        assert_eq!(
            duplicate,
            Err(SessionError::PathLimitReached(opened.session_id))
        );
        assert_eq!(
            manager.join(opened.session_id, &first, &identity("device-a"), 2, 3),
            Err(SessionError::GrantReused)
        );
    }

    #[test]
    fn expired_sessions_release_leases_and_invalidate_epochs() {
        let mut manager = manager();
        let opened = manager.open(identity("device-a"), 1_000).unwrap();
        let first_address = opened.lease;

        // A session is not valid past its expiry.
        assert!(manager
            .validate(opened.session_id, opened.epoch, opened.expires_at)
            .is_err());

        let report = manager.maintenance(opened.expires_at);
        assert_eq!(report.expired_sessions, vec![opened.session_id]);
        assert_eq!(manager.active_sessions(), 0);

        let reopened = manager
            .open(identity("device-b"), opened.expires_at)
            .unwrap();
        assert_eq!(reopened.lease.address, first_address.address);
        assert!(manager
            .validate(opened.session_id, opened.epoch, opened.expires_at)
            .is_err());
    }

    #[test]
    fn capacity_and_identity_validation_are_enforced() {
        let mut manager = manager().with_limits(1, 4);
        manager.open(identity("device-a"), 5).unwrap();
        assert_eq!(
            manager.open(identity("device-b"), 5),
            Err(SessionError::NoCapacity)
        );

        assert_eq!(
            DeviceIdentity::new("", "tenant-a"),
            Err(SessionError::InvalidIdentity)
        );
        assert_eq!(
            DeviceIdentity::new("device", "bad\ncontrol"),
            Err(SessionError::InvalidIdentity)
        );
    }

    #[test]
    fn tunnel_state_must_move_through_verification() {
        let mut manager = manager();
        let opened = manager.open(identity("device-a"), 1).unwrap();
        assert!(manager
            .set_tunnel_state(opened.session_id, TunnelState::Protected)
            .is_err());
        manager
            .set_tunnel_state(opened.session_id, TunnelState::Connecting)
            .unwrap();
        manager
            .set_tunnel_state(opened.session_id, TunnelState::Verifying)
            .unwrap();
        manager
            .set_tunnel_state(opened.session_id, TunnelState::Protected)
            .unwrap();
        assert!(manager
            .session(opened.session_id)
            .unwrap()
            .state()
            .protects_traffic());
    }
}
