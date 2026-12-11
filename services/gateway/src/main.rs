use std::net::{Ipv4Addr, SocketAddr};
use std::path::PathBuf;

use anyhow::{bail, Context, Result};
use clap::Parser;
use doomvpn_gateway::{Gateway, GatewayConfig};
use doomvpn_transport::{identity_from_pem, roots_from_pem};
use tracing_subscriber::EnvFilter;

#[derive(Debug, Parser)]
#[command(
    name = "doomvpn-gateway",
    version,
    about = "DoomVpn gateway: one authenticated QUIC endpoint per path"
)]
struct Args {
    /// Address to listen on.
    #[arg(long, default_value = "0.0.0.0:4433")]
    bind: SocketAddr,
    /// PEM CA that signs device certificates.
    #[arg(long)]
    ca: PathBuf,
    /// PEM gateway certificate chain.
    #[arg(long)]
    cert: PathBuf,
    /// PEM gateway private key (PKCS#8 or PKCS#1).
    #[arg(long)]
    key: PathBuf,
    /// The only tenant this gateway admits.
    #[arg(long, default_value = "tenant-a")]
    tenant: String,
    /// Stable gateway identifier, echoed in ACCEPT.
    #[arg(long, default_value = "gw-1")]
    gateway_id: String,
    /// Private client network, e.g. 10.66.0.0/16.
    #[arg(long, default_value = "10.66.0.0/16")]
    lease_network: String,
    /// Session lifetime in seconds.
    #[arg(long, default_value_t = 43_200)]
    session_ttl_secs: u64,
    /// Join grant lifetime in seconds (capped at 300).
    #[arg(long, default_value_t = 60)]
    grant_ttl_secs: u64,
    /// Maximum concurrent logical sessions.
    #[arg(long, default_value_t = 4096)]
    max_sessions: usize,
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let args = Args::parse();
    let (lease_network, lease_prefix) = parse_network(&args.lease_network)?;

    let ca_pem =
        std::fs::read(&args.ca).with_context(|| format!("reading CA {}", args.ca.display()))?;
    let cert_pem = std::fs::read(&args.cert)
        .with_context(|| format!("reading certificate {}", args.cert.display()))?;
    let key_pem =
        std::fs::read(&args.key).with_context(|| format!("reading key {}", args.key.display()))?;

    let roots = roots_from_pem(&ca_pem).context("loading trust anchors")?;
    let identity = identity_from_pem(&cert_pem, &key_pem).context("loading gateway identity")?;

    let config = GatewayConfig {
        gateway_id: args.gateway_id,
        tenant: args.tenant,
        lease_network,
        lease_prefix,
        session_ttl_secs: args.session_ttl_secs,
        grant_ttl_secs: args.grant_ttl_secs,
        max_sessions: args.max_sessions,
    };

    let gateway = Gateway::bind(args.bind, roots, &identity, config)?;
    gateway.run().await
}

fn parse_network(value: &str) -> Result<(Ipv4Addr, u8)> {
    let (address, prefix) = value
        .split_once('/')
        .context("lease network must be written as ADDRESS/PREFIX")?;
    let address: Ipv4Addr = address.parse().context("invalid lease network address")?;
    let prefix: u8 = prefix.parse().context("invalid lease prefix")?;
    if !(8..=30).contains(&prefix) {
        bail!("lease prefix must be between 8 and 30");
    }
    Ok((address, prefix))
}
