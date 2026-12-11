# DoomVpn project status

Last updated: 2026-12-11 (session 1)

## Milestone

**M0 — repository audit, design decisions, doctor, executable harness, first secure handshake: COMPLETE and verified.**
Next milestone: **M1 — Linux single-path VPN (TUN client, gateway data path, DNS, protection, lab teardown).**

## Current revision

- Base revision before M0 work: `b9df4d1`.
- M0 commit: `M0_COMMIT_PLACEHOLDER` (this commit).
- Verified tree: M0 commit, no local modifications except generated `target/` and `app/release/` (git-ignored).

## What actually works

Verified on Linux (WSL2, kernel 6.6.114.1-microsoft-standard-WSL2, root):

| Capability | State | Evidence |
|---|---|---|
| `doomvpn doctor` reports TUN, netns, nftables, tc, forwarding | verified | `docs/evidence/m0-doctor-linux.txt` |
| Real QUIC v1 + TLS 1.3 + mTLS handshake (ALPN `doomvpn/1`, DATAGRAM required) | verified | `docs/evidence/m0-selftest-linux.txt` |
| Gateway admits a device, allocates an exclusive lease, binds it to the certificate CT/OU | verified | `docs/evidence/m0-selftest-linux.txt` |
| Wrong CA, wrong server name, missing client certificate, foreign ALPN, HELLO/certificate identity mismatch, missing DATAGRAM capability rejected | verified | `docs/evidence/m0-selftest-linux.txt` |
| Session released when the admitted path closes | verified | `docs/evidence/m0-selftest-linux.txt` |
| Versioned packet envelope codec with fixed test vectors, bounds and property tests | verified (unit) | `cargo test -p doomvpn-protocol` |
| Single-use HMAC join grants bound to device/tenant/session/epoch, with expiry, replay and path-limit tests | verified (unit) | `cargo test -p doomvpn-session` |
| Deterministic scheduler decision layer (roles, metered consent, budgets, Aggregate/Resilient/Standby/Live plans, baselines) | verified (unit) | `cargo test -p doomvpn-scheduler` |

Not implemented yet (do not claim otherwise):

- No TUN device, no inner IP packet path, no DNS resolver, no NAT/conntrack, no kill switch.
- QUIC DATAGRAM data path is not wired; `JOIN`/`PATH_READY` are parsed but not scheduled.
- No Linux lab namespaces yet, no `make lab-up`.
- No Android, Windows, Apple or router client for DoomVpn.
- No control service, accounts, portal, billing or fleet.
- No public release, signing, or independent security review.

## Exact commands

All commands run from the repository root.

Linux (WSL2 here; also works on a normal Linux host):

```bash
cargo build --workspace --all-targets
cargo test --workspace
cargo run -p doomvpn-cli -- doctor
cargo run -p doomvpn-cli -- selftest
cargo run -p doomvpn-cli -- pki --out /tmp/doomvpn-pki
cargo run -p doomvpn-gateway -- --ca ... --cert ... --key ... --tenant tenant-a
```

Windows (development only; privileged features report as skipped):

```powershell
cargo run -p doomvpn-cli -- doctor
cargo test --workspace
```

Note for this machine: Rust is not installed on Windows; use WSL `archlinux`. Build artifacts are redirected with `CARGO_TARGET_DIR=/root/doom-target` for speed because `/mnt/c` is slow.

Make targets: `make doctor`, `make test`, `make selftest`, `make verify`, `make build`, `make fmt`, `make clippy`.

## Last successful verification

- 2026-12-11: `cargo test --workspace` → all tests pass (50 tests: protocol 13, session 18, scheduler 11, transport 3, gateway 2, CLI 3).
- 2026-12-11: `doomvpn doctor` → verdict `pass` on Linux (TUN present, netns create/delete, nft 1.1.7, tc 7.3.0).
- 2026-12-11: `doomvpn selftest` → 11/11 checks pass, including 6 rejection cases.

## Known failures and limitations

- Windows native build of the Rust workspace is unverified (no Rust toolchain installed there).
- The Flutter client in `app/` is the earlier sing-box-based product, not part of the DoomVpn protocol chain. Its Windows release zip must be rebuilt if it is still wanted; the APK is present at `app/release/DoomVpn-0.3.0.apk`. Its wordmark glyphs also need a visual fix (last screenshot analysis found the “Vpn” glyphs overlapping).
- In-memory session state is lost on gateway restart; reattachment after total link loss is designed but not implemented.
- Single tenant per gateway; no control service yet.
- Join-grant redemption is unit-tested but not wired to the QUIC transport.

## Decisions that need the owner

- License for the DoomVpn code (none declared yet; `publish = false`).
- Whether the legacy sing-box generator and Flutter client stay in this repository (ADR-0004 keeps them untouched).
- Hosted multi-tenant service scope and timeline.

## Next exact task

M1 step 1: implement the inner packet pipeline foundation without TUN first:

1. `core/protocol`: sender/receiver packet IDs are ready; add a bounded deduplication window with tests (sliding window per flow, late-copy rejection, tombstones).
2. `services/gateway`: accept QUIC DATAGRAM frames, parse the envelope, enforce session/epoch, deduplicate, echo a synthetic inner packet (harness endpoint).
3. `clients/cli`: add `doomvpn demo` that sends IP fixtures through two local QUIC connections with deterministic impairment and proves dedup/failover continuity.

Then the privileged Linux lab (`lab/netns.sh`), TUN, nftables and DNS.

## Evidence index

- `docs/evidence/m0-doctor-linux.txt`
- `docs/evidence/m0-selftest-linux.txt`
- `target/evidence/handshake-selftest.json` (machine-readable, regenerated by `doomvpn selftest`)
- `docs/PROTOCOL.md`, `docs/THREAT_MODEL.md`, `docs/adr/`
