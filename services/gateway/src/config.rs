use std::net::Ipv4Addr;

use doomvpn_session::{LeasePool, SessionError};
use thiserror::Error;

const MAX_IDENTITY_LEN: usize = 96;

/// Operator policy for a single-tenant private gateway.
#[derive(Clone, Debug)]
pub struct GatewayConfig {
    pub gateway_id: String,
    /// The only tenant this gateway admits.
    pub tenant: String,
    /// Private network handed out inside the tunnel.
    pub lease_network: Ipv4Addr,
    pub lease_prefix: u8,
    pub session_ttl_secs: u64,
    pub grant_ttl_secs: u64,
    pub max_sessions: usize,
}

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum ConfigError {
    #[error("tenant must be a non-empty identifier without control characters")]
    InvalidTenant,
    #[error("gateway_id must be a non-empty identifier without control characters")]
    InvalidGatewayId,
    #[error("lease prefix must be between 8 and 30")]
    InvalidLeasePrefix,
    #[error("lease pool is not usable: {0}")]
    LeasePool(String),
}

impl GatewayConfig {
    pub fn new(tenant: impl Into<String>, gateway_id: impl Into<String>) -> Self {
        Self {
            gateway_id: gateway_id.into(),
            tenant: tenant.into(),
            lease_network: Ipv4Addr::new(10, 66, 0, 0),
            lease_prefix: 16,
            session_ttl_secs: doomvpn_session::DEFAULT_SESSION_TTL_SECS,
            grant_ttl_secs: doomvpn_session::DEFAULT_GRANT_TTL_SECS,
            max_sessions: doomvpn_session::MAX_SESSIONS,
        }
    }

    pub fn validate(&self) -> Result<(), ConfigError> {
        if !valid_identity(&self.tenant) {
            return Err(ConfigError::InvalidTenant);
        }
        if !valid_identity(&self.gateway_id) {
            return Err(ConfigError::InvalidGatewayId);
        }
        if !(8..=30).contains(&self.lease_prefix) {
            return Err(ConfigError::InvalidLeasePrefix);
        }
        Ok(())
    }

    pub fn lease_pool(&self) -> Result<LeasePool, SessionError> {
        LeasePool::new(self.lease_network, self.lease_prefix)
    }

    /// In-tunnel resolver and gateway address.
    pub fn resolver(&self) -> Result<Ipv4Addr, SessionError> {
        Ok(self.lease_pool()?.gateway_address())
    }
}

fn valid_identity(value: &str) -> bool {
    !value.is_empty() && value.len() <= MAX_IDENTITY_LEN && !value.chars().any(|c| c.is_control())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_are_valid_and_reserve_the_gateway_address() {
        let config = GatewayConfig::new("tenant-a", "gw-test");
        config.validate().unwrap();
        assert_eq!(
            config.lease_pool().unwrap().gateway_address(),
            Ipv4Addr::new(10, 66, 0, 1)
        );
        assert_eq!(config.resolver().unwrap(), Ipv4Addr::new(10, 66, 0, 1));
    }

    #[test]
    fn rejects_unsafe_identifiers_and_prefixes() {
        let mut config = GatewayConfig::new("", "gw");
        assert_eq!(config.validate(), Err(ConfigError::InvalidTenant));
        config.tenant = "tenant\n".into();
        assert_eq!(config.validate(), Err(ConfigError::InvalidTenant));
        let mut config = GatewayConfig::new("tenant-a", "gw");
        config.lease_prefix = 32;
        assert_eq!(config.validate(), Err(ConfigError::InvalidLeasePrefix));
    }
}
