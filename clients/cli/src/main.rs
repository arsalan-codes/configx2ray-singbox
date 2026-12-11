mod demo;
mod doctor;
mod pki_cmd;
mod selftest;

use std::path::PathBuf;
use std::process::ExitCode;

use clap::{Parser, Subcommand};

#[derive(Debug, Parser)]
#[command(
    name = "doomvpn",
    version,
    about = "DoomVpn command line: environment checks, selftest and lab PKI"
)]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// Check platform prerequisites for the encrypted tunnel and the Linux lab.
    Doctor {
        /// Print the machine-readable report.
        #[arg(long)]
        json: bool,
    },
    /// Run a real QUIC/TLS handshake against an in-process gateway and verify
    /// that wrong certificates, names, ALPNs and identities are rejected.
    Selftest {
        #[arg(long)]
        json: bool,
    },
    /// Loopback data-path harness: two paths, one session, encrypted DATAGRAM
    /// echo, duplicate suppression and continuity when a path is closed.
    Demo {
        #[arg(long)]
        json: bool,
    },
    /// Generate an ephemeral CA, gateway certificate and device certificate.
    Pki {
        #[arg(long)]
        out: PathBuf,
        #[arg(long, default_value = "gateway.test")]
        server_name: String,
        #[arg(long, default_value = "device-01")]
        device: String,
        #[arg(long, default_value = "tenant-a")]
        tenant: String,
    },
    /// Print versions.
    Version,
}

#[tokio::main]
async fn main() -> ExitCode {
    let cli = Cli::parse();
    match cli.command {
        Command::Doctor { json } => {
            let report = doctor::collect();
            if json {
                print_json(&report);
            } else {
                println!(
                    "DoomVpn doctor {} ({}) on {} {} · kernel {}",
                    report.platform.cli_version,
                    report.platform.git_revision,
                    report.platform.os,
                    report.platform.arch,
                    report.platform.kernel
                );
                for check in &report.checks {
                    println!(
                        "[{:<4}] {:<12} {}",
                        status_label(check.status),
                        check.id,
                        check.detail
                    );
                }
                println!("verdict: {}", status_label(report.verdict));
            }
            if report.has_failures() {
                ExitCode::FAILURE
            } else {
                ExitCode::SUCCESS
            }
        }
        Command::Selftest { json } => {
            let report = selftest::run().await;
            if json {
                print_json(&report);
            } else {
                println!(
                    "DoomVpn selftest · gateway {} · {}",
                    report.gateway, report.platform.git_revision
                );
                for result in &report.results {
                    println!(
                        "[{}] {} — {}",
                        if result.passed { "pass" } else { "FAIL" },
                        result.name,
                        result.detail
                    );
                }
                println!(
                    "result: {} · evidence {}",
                    if report.passed { "pass" } else { "FAIL" },
                    report.evidence_path
                );
            }
            if report.passed {
                ExitCode::SUCCESS
            } else {
                ExitCode::FAILURE
            }
        }
        Command::Demo { json } => match demo::run().await {
            Ok(report) => {
                if json {
                    print_json(&report);
                } else {
                    println!(
                        "DoomVpn data-path harness · session {} epoch {} · lease {}",
                        report.session_id, report.epoch, report.lease
                    );
                    println!(
                        "paths: A={} packet(s) before close, B={} packet(s) · echoed {}/20",
                        report.path_a_packets, report.path_b_packets, report.packets_echoed
                    );
                    println!(
                        "same lease after join: {} · session survived path A loss: {} · duplicate echoed: {}",
                        report.same_lease_after_join,
                        report.session_survived_path_loss,
                        report.duplicate_echoed
                    );
                    println!(
                        "result: pass in {} ms · evidence {}",
                        report.elapsed_ms, report.evidence_path
                    );
                }
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("data-path harness failed: {error:#}");
                ExitCode::FAILURE
            }
        },
        Command::Pki {
            out,
            server_name,
            device,
            tenant,
        } => match pki_cmd::generate(&out, &server_name, &device, &tenant) {
            Ok(pki) => {
                println!("CA          {}", pki.ca.display());
                println!(
                    "gateway     {} / {}",
                    pki.gateway_cert.display(),
                    pki.gateway_key.display()
                );
                println!(
                    "device      {} / {}",
                    pki.device_cert.display(),
                    pki.device_key.display()
                );
                ExitCode::SUCCESS
            }
            Err(error) => {
                eprintln!("pki generation failed: {error:#}");
                ExitCode::FAILURE
            }
        },
        Command::Version => {
            println!(
                "doomvpn {} · protocol {} · alpn {}",
                env!("CARGO_PKG_VERSION"),
                doomvpn_protocol::PROTOCOL_VERSION,
                String::from_utf8_lossy(doomvpn_protocol::ALPN)
            );
            ExitCode::SUCCESS
        }
    }
}

fn status_label(status: doctor::Status) -> &'static str {
    match status {
        doctor::Status::Pass => "pass",
        doctor::Status::Warn => "warn",
        doctor::Status::Fail => "FAIL",
        doctor::Status::Skip => "skip",
    }
}

fn print_json<T: serde::Serialize>(value: &T) {
    match serde_json::to_string_pretty(value) {
        Ok(json) => println!("{json}"),
        Err(error) => eprintln!("could not serialize report: {error}"),
    }
}
