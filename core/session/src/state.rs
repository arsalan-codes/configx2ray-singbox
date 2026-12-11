use crate::SessionError;

/// Client-facing connection state owned by the client service.
///
/// Path state, tunnel state and traffic-protection state are separate. A
/// working single path can be protected while bonding is degraded.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TunnelState {
    Disconnected,
    RequestingPermission,
    Authenticating,
    Connecting,
    Verifying,
    Protected,
    Degraded,
    Reconnecting,
    Blocked,
    Paused,
    Error,
}

impl TunnelState {
    /// Only a verified tunnel may admit user traffic. Protection is granted
    /// after the authenticated gateway, routes, resolver and an in-tunnel
    /// probe have been checked.
    pub fn protects_traffic(self) -> bool {
        matches!(self, Self::Protected | Self::Degraded)
    }

    pub fn is_terminal_for_user(self) -> bool {
        matches!(self, Self::Disconnected | Self::Blocked | Self::Paused)
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Disconnected => "disconnected",
            Self::RequestingPermission => "requesting_permission",
            Self::Authenticating => "authenticating",
            Self::Connecting => "connecting",
            Self::Verifying => "verifying",
            Self::Protected => "protected",
            Self::Degraded => "degraded",
            Self::Reconnecting => "reconnecting",
            Self::Blocked => "blocked",
            Self::Paused => "paused",
            Self::Error => "error",
        }
    }

    /// Applies an explicit transition table. Repeating a state is allowed so
    /// retried or duplicated events are idempotent.
    pub fn transition(self, next: Self) -> Result<Self, SessionError> {
        if self == next {
            return Ok(next);
        }
        let allowed = match self {
            Self::Disconnected => matches!(
                next,
                Self::RequestingPermission | Self::Paused | Self::Error
            ),
            Self::RequestingPermission => matches!(
                next,
                Self::Authenticating | Self::Blocked | Self::Disconnected | Self::Error
            ),
            Self::Authenticating => matches!(
                next,
                Self::Connecting | Self::Blocked | Self::Disconnected | Self::Error
            ),
            Self::Connecting => matches!(
                next,
                Self::Verifying
                    | Self::Reconnecting
                    | Self::Blocked
                    | Self::Disconnected
                    | Self::Error
            ),
            Self::Verifying => matches!(
                next,
                Self::Protected | Self::Reconnecting | Self::Blocked | Self::Error
            ),
            Self::Protected => matches!(
                next,
                Self::Degraded
                    | Self::Reconnecting
                    | Self::Paused
                    | Self::Blocked
                    | Self::Disconnected
                    | Self::Error
            ),
            Self::Degraded => matches!(
                next,
                Self::Protected
                    | Self::Reconnecting
                    | Self::Paused
                    | Self::Blocked
                    | Self::Disconnected
                    | Self::Error
            ),
            Self::Reconnecting => matches!(
                next,
                Self::Verifying
                    | Self::Protected
                    | Self::Blocked
                    | Self::Disconnected
                    | Self::Error
            ),
            Self::Blocked => matches!(
                next,
                Self::Authenticating | Self::Reconnecting | Self::Paused | Self::Disconnected
            ),
            Self::Paused => matches!(
                next,
                Self::RequestingPermission | Self::Authenticating | Self::Disconnected
            ),
            Self::Error => matches!(
                next,
                Self::Disconnected | Self::RequestingPermission | Self::Authenticating
            ),
        };
        if allowed {
            Ok(next)
        } else {
            Err(SessionError::InvalidTransition {
                from: self.as_str(),
                to: next.as_str(),
            })
        }
    }
}

/// Health of one physical path attached to a logical session.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PathState {
    Discovered,
    Validating,
    Ready,
    Degraded,
    Dormant,
    Failed,
    Recovering,
}

impl PathState {
    /// Whether new payload may be scheduled on this path right now.
    pub fn carries_payload(self) -> bool {
        matches!(self, Self::Ready | Self::Degraded)
    }

    /// Whether the path is worth keeping attached and probing.
    pub fn is_attached(self) -> bool {
        !matches!(self, Self::Failed)
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Discovered => "discovered",
            Self::Validating => "validating",
            Self::Ready => "ready",
            Self::Degraded => "degraded",
            Self::Dormant => "dormant",
            Self::Failed => "failed",
            Self::Recovering => "recovering",
        }
    }

    pub fn transition(self, next: Self) -> Result<Self, SessionError> {
        if self == next {
            return Ok(next);
        }
        let allowed = match self {
            Self::Discovered => matches!(next, Self::Validating | Self::Failed),
            Self::Validating => matches!(
                next,
                Self::Ready | Self::Degraded | Self::Failed | Self::Dormant
            ),
            Self::Ready => matches!(
                next,
                Self::Degraded | Self::Dormant | Self::Failed | Self::Validating
            ),
            Self::Degraded => matches!(
                next,
                Self::Ready | Self::Dormant | Self::Failed | Self::Recovering
            ),
            Self::Dormant => matches!(next, Self::Validating | Self::Failed),
            Self::Failed => matches!(next, Self::Discovered | Self::Recovering),
            Self::Recovering => matches!(
                next,
                Self::Ready | Self::Degraded | Self::Dormant | Self::Failed
            ),
        };
        if allowed {
            Ok(next)
        } else {
            Err(SessionError::InvalidTransition {
                from: self.as_str(),
                to: next.as_str(),
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cannot_jump_straight_to_protected() {
        assert!(TunnelState::Disconnected
            .transition(TunnelState::Protected)
            .is_err());
        assert!(TunnelState::Connecting
            .transition(TunnelState::Protected)
            .is_err());
        assert_eq!(
            TunnelState::Verifying
                .transition(TunnelState::Protected)
                .unwrap(),
            TunnelState::Protected
        );
    }

    #[test]
    fn transitions_are_idempotent_for_repeated_events() {
        for state in [
            TunnelState::Disconnected,
            TunnelState::Protected,
            TunnelState::Blocked,
        ] {
            assert_eq!(state.transition(state).unwrap(), state);
        }
    }

    #[test]
    fn only_verified_states_protect_traffic() {
        assert!(TunnelState::Protected.protects_traffic());
        assert!(TunnelState::Degraded.protects_traffic());
        for state in [
            TunnelState::Disconnected,
            TunnelState::Authenticating,
            TunnelState::Connecting,
            TunnelState::Verifying,
            TunnelState::Reconnecting,
            TunnelState::Blocked,
            TunnelState::Paused,
            TunnelState::Error,
        ] {
            assert!(!state.protects_traffic(), "{}", state.as_str());
        }
    }

    #[test]
    fn path_states_gate_payload() {
        assert!(PathState::Ready.carries_payload());
        assert!(PathState::Degraded.carries_payload());
        for state in [
            PathState::Discovered,
            PathState::Validating,
            PathState::Dormant,
            PathState::Failed,
            PathState::Recovering,
        ] {
            assert!(!state.carries_payload(), "{}", state.as_str());
        }
        assert!(!PathState::Failed.is_attached());
        assert!(PathState::Dormant.is_attached());
    }
}
