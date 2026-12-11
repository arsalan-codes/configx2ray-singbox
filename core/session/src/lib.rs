//! Gateway-side logical session state.
//!
//! A logical tunnel has one unpredictable session identifier, one epoch, one
//! exclusive address lease and one or more independently authenticated QUIC
//! connections ("paths"). This crate owns the authoritative, in-memory state
//! for a single gateway process. It performs no I/O and takes time as an
//! explicit parameter so expiry behaviour is deterministic in tests.
//!
//! Security properties implemented here:
//!
//! * A session identifier alone is never authority; joins require a
//!   single-use grant bound to the device identity, tenant and session.
//! * Grants are opaque random identifiers with an HMAC tag, verified in
//!   constant time, and are burned on first successful redemption.
//! * Address leases are exclusive for the lifetime of a session.
//! * Every state transition is validated; traffic admission requires a state
//!   that has completed verification.

mod dedup;
mod error;
mod grant;
mod lease;
mod manager;
mod state;

pub use dedup::{DedupWindow, Verdict, DEFAULT_WINDOW, MAX_WINDOW};
pub use error::SessionError;
pub use grant::JoinGrant;
pub use lease::{AddressLease, LeasePool};
pub use manager::{
    DeviceIdentity, OpenedSession, PathBinding, Session, SessionManager, DEFAULT_GRANT_TTL_SECS,
    DEFAULT_SESSION_TTL_SECS, MAX_PATHS_PER_SESSION, MAX_SESSIONS,
};
pub use state::{PathState, TunnelState};

/// Wall-clock seconds since the Unix epoch. Time is always injected.
pub type UnixSeconds = u64;
