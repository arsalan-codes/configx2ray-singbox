use std::process::Command;

use serde::Serialize;

/// Result of one environment prerequisite.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Pass,
    Warn,
    Fail,
    Skip,
}

#[derive(Clone, Debug, Serialize)]
pub struct Check {
    pub id: &'static str,
    pub status: Status,
    pub detail: String,
}

impl Check {
    fn new(id: &'static str, status: Status, detail: impl Into<String>) -> Self {
        Self {
            id,
            status,
            detail: detail.into(),
        }
    }

    pub fn pass(id: &'static str, detail: impl Into<String>) -> Self {
        Self::new(id, Status::Pass, detail)
    }
    pub fn warn(id: &'static str, detail: impl Into<String>) -> Self {
        Self::new(id, Status::Warn, detail)
    }
    pub fn fail(id: &'static str, detail: impl Into<String>) -> Self {
        Self::new(id, Status::Fail, detail)
    }
    pub fn skip(id: &'static str, detail: impl Into<String>) -> Self {
        Self::new(id, Status::Skip, detail)
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct PlatformInfo {
    pub os: &'static str,
    pub arch: &'static str,
    pub kernel: String,
    pub cli_version: &'static str,
    pub git_revision: String,
}

#[derive(Clone, Debug, Serialize)]
pub struct DoctorReport {
    pub platform: PlatformInfo,
    pub checks: Vec<Check>,
    pub verdict: Status,
}

impl DoctorReport {
    pub fn has_failures(&self) -> bool {
        self.checks.iter().any(|check| check.status == Status::Fail)
    }
}

/// Collects local prerequisite results. This never changes host state except
/// for creating and deleting a uniquely named, empty network namespace.
pub fn collect() -> DoctorReport {
    let mut checks = Vec::new();

    checks.push(Check::pass(
        "process",
        format!(
            "pid {} executable {}",
            std::process::id(),
            std::env::current_exe()
                .map(|p| p.display().to_string())
                .unwrap_or_default()
        ),
    ));

    #[cfg(target_os = "linux")]
    {
        checks.push(check_tun());
        checks.push(check_netns());
        checks.push(check_command("nft", &["--version"], "nftables"));
        checks.push(check_command("tc", &["-Version"], "traffic shaping"));
        checks.push(check_ip_forward());
        checks.push(Check::pass(
            "ipv6",
            "IPv6 is blocked by policy in protocol version 1",
        ));
    }

    #[cfg(not(target_os = "linux"))]
    {
        checks.push(Check::warn(
            "linux-lab",
            "this host is not Linux: privileged TUN, namespace and leak tests must run on Linux",
        ));
        checks.push(Check::skip("tun", "not applicable on this host"));
        checks.push(Check::skip("netns", "not applicable on this host"));
        checks.push(Check::skip("nft", "not applicable on this host"));
        checks.push(Check::skip("tc", "not applicable on this host"));
        checks.push(Check::skip("ip-forward", "not applicable on this host"));
    }

    checks.push(Check::pass(
        "quic-runtime",
        format!(
            "doomvpn-transport {} (quinn/rustls)",
            env!("CARGO_PKG_VERSION")
        ),
    ));

    let verdict = if checks.iter().any(|check| check.status == Status::Fail) {
        Status::Fail
    } else if checks.iter().any(|check| check.status == Status::Warn) {
        Status::Warn
    } else {
        Status::Pass
    };

    DoctorReport {
        platform: current_platform(),
        checks,
        verdict,
    }
}

pub fn current_platform() -> PlatformInfo {
    PlatformInfo {
        os: std::env::consts::OS,
        arch: std::env::consts::ARCH,
        kernel: kernel_version(),
        cli_version: env!("CARGO_PKG_VERSION"),
        git_revision: git_revision(),
    }
}

fn kernel_version() -> String {
    if cfg!(target_os = "linux") {
        std::fs::read_to_string("/proc/sys/kernel/osrelease")
            .map(|value| value.trim().to_string())
            .unwrap_or_else(|_| "unknown".into())
    } else {
        std::process::Command::new("cmd")
            .args(["/c", "ver"])
            .output()
            .ok()
            .map(|output| String::from_utf8_lossy(&output.stdout).trim().to_string())
            .unwrap_or_else(|| "unknown".into())
    }
}

fn git_revision() -> String {
    Command::new("git")
        .args(["rev-parse", "--short", "HEAD"])
        .output()
        .ok()
        .filter(|output| output.status.success())
        .map(|output| String::from_utf8_lossy(&output.stdout).trim().to_string())
        .unwrap_or_else(|| "unknown".into())
}

#[cfg(target_os = "linux")]
fn check_tun() -> Check {
    match std::fs::metadata("/dev/net/tun") {
        Ok(_) => Check::pass("tun", "/dev/net/tun is present"),
        Err(error) => Check::fail("tun", format!("/dev/net/tun unavailable: {error}")),
    }
}

#[cfg(target_os = "linux")]
fn check_netns() -> Check {
    let name = format!("doomvpn-doctor-{}", std::process::id());
    let add = Command::new("ip").args(["netns", "add", &name]).output();
    match add {
        Err(error) => return Check::skip("netns", format!("ip command unavailable: {error}")),
        Ok(output) if !output.status.success() => {
            return Check::fail(
                "netns",
                format!(
                    "cannot create a network namespace (needs CAP_SYS_ADMIN or user namespaces): {}",
                    String::from_utf8_lossy(&output.stderr).trim()
                ),
            );
        }
        Ok(_) => {}
    }

    let deleted = Command::new("ip").args(["netns", "del", &name]).output();
    match deleted {
        Ok(output) if output.status.success() => {
            Check::pass("netns", "network namespaces can be created and deleted")
        }
        Ok(output) => Check::fail(
            "netns",
            format!(
                "namespace created but cleanup failed: {}",
                String::from_utf8_lossy(&output.stderr).trim()
            ),
        ),
        Err(error) => Check::fail("netns", format!("namespace cleanup failed: {error}")),
    }
}

#[cfg(target_os = "linux")]
fn check_command(command: &str, args: &[&str], label: &str) -> Check {
    match Command::new(command).args(args).output() {
        Ok(output) if output.status.success() => {
            let version = String::from_utf8_lossy(&output.stdout)
                .lines()
                .next()
                .unwrap_or_default()
                .trim()
                .to_string();
            Check::pass(if command == "nft" { "nft" } else { "tc" }, version)
        }
        Ok(_) => Check::fail(
            if command == "nft" { "nft" } else { "tc" },
            format!("{label} is not usable"),
        ),
        Err(_) => Check::warn(
            if command == "nft" { "nft" } else { "tc" },
            format!("{label} is not installed"),
        ),
    }
}

#[cfg(target_os = "linux")]
fn check_ip_forward() -> Check {
    match std::fs::read_to_string("/proc/sys/net/ipv4/ip_forward") {
        Ok(value) => {
            let value = value.trim();
            // The lab sets forwarding inside its own namespaces; host-wide
            // forwarding is reported, never silently changed.
            Check::pass("ip-forward", format!("host net.ipv4.ip_forward={value}"))
        }
        Err(error) => Check::warn("ip-forward", format!("cannot read ip_forward: {error}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn report_flags_failures() {
        let report = DoctorReport {
            platform: current_platform(),
            checks: vec![Check::fail("tun", "missing")],
            verdict: Status::Fail,
        };
        assert!(report.has_failures());
    }
}
