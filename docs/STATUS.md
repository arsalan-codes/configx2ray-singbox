# DoomVpn project status

Last updated: 2026-12-11 (session 1)

## Milestone

**M0 complete and verified.**
**M1 in progress**: the portable data-path foundation is done — a second path joins
the same logical session, versioned envelopes travel as encrypted QUIC DATAGRAMs,
duplicates are suppressed by a per-session window, and traffic continues after the
first path is closed. The privileged Linux lab (client, two shaped WANs, gateway,
destination, DNS/HTTP traps) is provisioned and verified. TUN injection, real
routing, DNS and leak prevention are the remaining M1 work.

## Current revision

- M0 commit: `6f9a492`.
- M1 data-path commit: `4f642b2`.
- Evidence was regenerated at `2f495b9` (code identical to `4f642b2`; later commits are documentation only) and each evidence file prints its revision.

## What actually works

Verified on Linux (WSL2, kernel 6.6.114.1-microsoft-standard-WSL2, root):

| Capability | State | Evidence |
|---|---|---|
| `doomvpn doctor`: TUN present, netns create/delete, nftables, tc | verified | `docs/evidence/m0-doctor-linux.txt` |
| QUIC v1 + TLS 1.3 + mTLS, ALPN `doomvpn/1`, DATAGRAM required, 0-RTT off | verified | `docs/evidence/m0-selftest-linux.txt` |
| Wrong CA, wrong server name, missing client cert, foreign ALPN, HELLO/cert mismatch, missing DATAGRAM capability rejected | verified | `docs/evidence/m0-selftest-linux.txt` |
| Exclusive address lease bound to the certificate identity | verified | selftest and demo evidence |
| Single-use join grant (HMAC, identity/tenant/session/epoch bound, expiry, replay and path-limit tests) | verified (unit) | `cargo test -p doomvpn-session` |
| JOIN over a second independently authenticated QUIC connection to the same session | verified (loopback harness) | `docs/evidence/m1-datapath-demo.txt` |
| Versioned envelope carried as QUIC DATAGRAM, validated and echoed, byte-exact | verified (loopback harness) | same |
| Per-(session, flow) dedup window shared across paths; duplicate copies dropped | verified (harness + unit) | `m1-datapath-demo`, `cargo test -p doomvpn-session` |
| Session, epoch and lease survive loss of the first path | verified (loopback harness) | `m1-datapath-demo.txt` |
| Privileged Linux lab: 5 namespaces, two shaped WAN paths, gateway, destination, DNS/HTTP traps, clean teardown | verified | `docs/evidence/m1-lab-topology.txt` |
| Scheduler decision layer: roles, metered consent, budgets, four modes, baselines | verified (unit) | `cargo test -p doomvpn-scheduler` |

Not implemented (do not claim otherwise):

- No TUN device, no inner IP injection/routing, no NAT/conntrack, no DNS.
- No Linux lab namespaces; the harness is loopback only.
- No kill switch, no leak tests, no interface binding.
- No IPv6 (blocked by ADR-0005), no MTU adaptation or fragmentation.
- No persistence of sessions across gateway restart, no revocation.
- No mobile/desktop client UI; no control service, accounts, portal or billing.
- No throughput claim: the harness proves mechanics, not aggregation performance.

## Exact commands

From the repository root. On this machine use WSL: `wsl -d archlinux -e bash -lc '...'`
and set `CARGO_TARGET_DIR=/root/doom-target` for speed.

```bash
cargo build --workspace --all-targets
cargo test --workspace
cargo clippy --workspace --all-targets -- -D warnings
doomvpn doctor          # cargo run -p doomvpn-cli -- doctor
doomvpn selftest        # handshake + rejection matrix
doomvpn demo            # two paths, one session, DATAGRAM echo, failover
doomvpn pki --out /tmp/doomvpn-pki
```

`make doctor`, `make test`, `make selftest`, `make verify` wrap the same commands.
`make demo` is not added yet; run `cargo run -p doomvpn-cli -- demo` until the lab
targets land.

Windows native: toolchain not installed here. The doctor reports Linux-only
checks as skipped; the gateway and client are not verified on Windows.

## Last successful verification

- 2026-12-11: `cargo test --workspace` → 59 tests pass
  (protocol 13, session 25, scheduler 11, transport 3, gateway 2, CLI 5).
- 2026-12-11: `cargo clippy --workspace --all-targets -- -D warnings` → clean.
- 2026-12-11: `doomvpn demo` → 20/20 logical packets echoed, duplicate echo
  suppressed, path A closed, session and lease retained on path B.
- 2026-12-11: `doomvpn selftest` → 11/11, six rejection cases.

## Known failures and limitations

- The loopback harness does not prove real OS routing, DNS or leak behaviour.
- The gateway echoes inner packets in v1 harness mode; TUN egress is next.
- Dedup classifies a copy of an already-advanced sequence as stale (dropped,
  not counted as duplicate). Both are rejected; counters differ.
- Path 0 (the opening path) is tracked by the gateway registry, while the session
  store counts only joined paths; effective paths per session can be 1 + 4.
- Join grants are currently issued in-process by the demo; a real grant channel
  belongs to the control service (M3/M4).
- The legacy Flutter client is unrelated to DoomVpn. Its 0.8.x releases add the
  bundled Aether (WARP) core, merge sing-box with Xray into one automatic option
  and let a proxy chain start on Aether. The 0.8.2 route **Aether then Psiphon**
  is a real two-hop gateway: Aether exposes a loopback SOCKS5 listener, Psiphon
  is started with `UpstreamProxyURL` pointing at it (the pinned
  psiphon-tunnel-core v2.0.44 source confirms the field and the `socks5://`
  scheme), and the subscription servers sit on top of Psiphon's listener.
  Windows protects both helper executables from re-entering the tunnel.
  "Connected" is gated on a real HTTPS request through the engine's mixed
  inbound (`TunnelProbe`), with the engine controller's delay probe as a second
  signal. The probe distinguishes "no listener" from "listener without traffic":
  an engine that hides its loopback inbound is kept and marked unverified instead
  of disconnected. Tor additionally requires a built circuit and a successful
  SOCKS CONNECT. 0.8.3 fixed the two connectivity regressions seen on a real
  phone: the engine profile converted url-test groups into selectors pinned to
  the first member (a dead WireGuard endpoint in the live feed), so automatic
  mode sat on a node that could not carry a packet; groups stay url-test and a
  failed route is recovered by selecting a group and then single nodes inside the
  running VPN. Local-proxy profiles (Aether, Tor, Psiphon, chains) no longer
  advertise IPv6, answer DNS with `ipv4_only` and reject IPv6/UDP, which is what
  made v6-first apps such as Telegram hang on Aether while Instagram worked.
  Windows Tor, Xray, Aether, a full `Aether → server` chain and the automatic
  core were exercised against live endpoints on this machine: Tor bootstrapped to
  100 % and `check.torproject.org` reported `IsTor: true`, Xray carried traffic
  for two mapped nodes, Aether reported `warp=on`, the chain profile builder plus
  the real Aether sidecar and sing-box carried traffic to a subscription server,
  the Aether-based local profile answered `204` over IPv4 and refused an IPv6
  destination in 26 ms, and sing-box through `fast`/`auto`/`gemini` answered
  `204` after the profile fix. The Android runtime (core execution, VpnService
  routing, per-app exclusion) is still compile-verified only because no device or
  emulator is available here, and Psiphon's live tunnel (with or without the
  Aether upstream) is untested because its brokers are unreachable from this
  machine; its configuration path is covered by unit tests. `flutter analyze` is
  clean (aside from pre-existing style infos) and all app tests pass, including
  live tests gated behind environment variables (`DOOM_AETHER_BIN`,
  `DOOM_XRAY_BIN`, `DOOM_SINGBOX_BIN`, `DOOM_TEST_PROFILE`). Previous releases
  shipped as `app/release/DoomVpn-0.5.0.*` through `DoomVpn-0.6.6.*` and
  `app-v0.6.7`, `app-v0.7.0`, `app-v0.8.0`, `app-v0.8.1` on GitHub.
- The generator now deduplicates identical nodes before publishing
  (`outboundIdentity`). A full pipeline run is needed to put that into the live
  feed; a `--build-only` run must not be used for that because it skips the
  liveness, real-delay and speed filters and reintroduces stale nodes.

## Decisions that need the owner

- License for DoomVpn code (none declared; packages are `publish = false`).
- Keep or retire the legacy sing-box generator/Flutter app (ADR-0004 keeps both).
- Hosted multi-tenant scope and timeline.

## Next exact task

M1 step 3 — TUN data path on the verified lab:

1. `core/tun`: create/read/write a Linux TUN device without extra crates and
   test the ioctl layer.
2. `clients/linux` (or a CLI subcommand): read inner IPv4 packets, wrap them in
   the version 1 envelope, send over the authenticated path, and write returned
   packets back to TUN; configure the lease on the device.
3. Gateway: replace the echo with TUN injection plus return-path dispatch by
   lease address, keeping the reverse route and the destination trap intact.
4. Evidence for NET-01: ping, TCP/UDP, file hash, routing tables and absence of
   direct destination traffic; then the first NET-06 leak checks.

The lab is proven but **WSL2 does not keep namespace mounts between separate
`wsl` invocations**; run `bash lab/netns.sh up` and `verify` in one shell (as
`lab-up` does). On a normal Linux host this limitation does not apply.

## Evidence index

- `docs/evidence/m0-doctor-linux.txt`
- `docs/evidence/m0-selftest-linux.txt`
- `docs/evidence/m1-datapath-demo.txt` (and `target/evidence/datapath-demo.json`)
- `docs/evidence/m1-lab-topology.txt`
- `target/evidence/handshake-selftest.json`
- `docs/PROTOCOL.md`, `docs/THREAT_MODEL.md`, `docs/adr/`
