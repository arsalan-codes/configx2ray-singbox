# ADR-0001: Rust workspace and QUIC stack

Date: 2026-12-11
Status: accepted for M0

## Context

The core needs one packet implementation that can be tested deterministically
and reused by the Linux service, gateway and CLI. The brief requires QUIC v1,
TLS 1.3, QUIC DATAGRAM and no custom transport cryptography.

## Decision

- A Cargo workspace with `core/{protocol,session,scheduler,transport}`,
  `services/gateway` and `clients/cli`.
- QUIC: `quinn 0.11` with the `rustls-ring` provider. TLS: `rustls 0.23` with
  the ring provider. Certificates: `rcgen 0.13` for lab/test PKI only.
- Versions are pinned by `Cargo.lock`; the lock file is committed.
- Rust edition 2021, minimum supported version declared as 1.80.

## Consequences

- The data plane can use QUIC DATAGRAM without inventing a transport.
- Two dependency trees (ring vs aws-lc) are possible later; the ring provider is
  the current reviewed default.
- QUIC requires a tokio runtime; the portable scheduler and codecs stay
  runtime-free and unit-testable.
- Windows native builds require MSVC and NASM for ring; only the Linux toolchain
  is verified at M0.

## Verification

`cargo build --workspace --all-targets` and `cargo test --workspace` pass on
Linux (WSL2, rustc 1.100.1). The handshake is exercised by `doomvpn selftest`.

## References

- RFC 9000 (QUIC), RFC 9001 (TLS), RFC 9221 (DATAGRAM), listed in the master
  brief. No live specification fetch was performed in this session; the stack's
  behaviour is established by the executable handshake tests, not by memory of
  the RFCs.
