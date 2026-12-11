use thiserror::Error;

/// Rejection reasons for session, lease and grant operations.
///
/// Variants map one-to-one onto protocol `ErrorCode` values where a peer sees
/// the result; internal variants never cross the wire.
#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum SessionError {
    #[error("session {0} does not exist")]
    UnknownSession(u64),

    #[error("session {0} expired")]
    SessionExpired(u64),

    #[error("session {0} is closed")]
    SessionClosed(u64),

    #[error("join grant is malformed")]
    GrantMalformed,

    #[error("join grant is not valid for this session and identity")]
    GrantInvalid,

    #[error("join grant was already used")]
    GrantReused,

    #[error("join grant expired")]
    GrantExpired,

    #[error("authenticated identity does not match the session owner")]
    IdentityMismatch,

    #[error("path {path_id} is already attached to session {session_id}")]
    PathAlreadyAttached { session_id: u64, path_id: u32 },

    #[error("session {0} reached the path limit")]
    PathLimitReached(u64),

    #[error("gateway has no free address leases")]
    LeaseExhausted,

    #[error("gateway session capacity is exhausted")]
    NoCapacity,

    #[error("session {0} has too many outstanding join grants")]
    GrantLimitReached(u64),

    #[error("device identity or tenant is invalid")]
    InvalidIdentity,

    #[error("duplicate-suppression window is smaller than 64 sequences")]
    WindowTooSmall,

    #[error("invalid transition {from:?} -> {to:?}")]
    InvalidTransition {
        from: &'static str,
        to: &'static str,
    },

    #[error("address and prefix are not usable for a lease")]
    InvalidLeasePool,
}
