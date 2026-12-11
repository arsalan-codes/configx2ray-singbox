# DoomVpn threat model (working draft)

Status: internal working model for M0. It is **not** an independent security
review. No claim of anonymity or of a complete logging policy follows from it.

## 1. Assets

- Inner traffic: contents, endpoints and metadata of everything a user sends.
- Device private keys and the deployment CA key.
- Session state: session ids, epochs, leases, path bindings, join grants.
- Operator policy: tenant, routes, metered consent, budgets.
- Availability of the gateway and of the user's working connections.

## 2. Trust boundaries

| Boundary | What crosses it | Who is trusted |
|---|---|---|
| Device ↔ gateway | QUIC/TLS 1.3 datagrams and control frames | Device trusts the pinned CA and the gateway's TLS identity; gateway trusts only CA-issued device certificates |
| Gateway ↔ internet | Plain IP packets after decapsulation | Gateway operator can observe destinations and plaintext of non-TLS traffic |
| Client ↔ local OS | TUN, routes, DNS, firewall entries | Client process must be the only writer of state it owns |
| Operator ↔ gateway | Config, tenant, leases, keys | Operator is trusted for policy; not for user payload retention |
| Lab ↔ host | Namespaces, veth, nftables, tc | Root in the lab VM; changes are scoped to namespaces and reverted |

The VPN moves trust: the exit operator can see traffic that is not end-to-end
encrypted. DoomVpn cannot protect against a compromised gateway, a compromised
device, or services that identify users independently of IP address.

## 3. Adversaries and mitigations

### A1. Hostile or untrusted network on a path

Attempts: block, throttle, inject, replay, redirect, or impersonate the gateway.

- TLS 1.3 with normal chain and name validation, pinned CA, ALPN check.
- 0-RTT disabled, so captured early data cannot be replayed.
- Nonce echo binds HELLO to its ACCEPT.
- Multiple independent paths reduce the impact of one hostile path (M1+).
- Fail-closed handling when no eligible path remains (M1).

Residual: a network can still block all paths, observe timing/volume, and force
gateway re-selection.

### A2. Malicious or buggy client

Attempts: open unlimited sessions, forge identity, replay grants, exhaust leases,
spoof source addresses, attack other clients.

- Identity comes from the certificate, not from the client's claims.
- Session and epoch identifiers are random, non-zero, and checked on every use.
- Grants are HMAC-bound, single-use, expiring, and limited per session.
- Leases are exclusive; the pool reports exhaustion instead of wrapping.
- Admission is rate-limited by connection and bounded by `max_sessions`; the
  gateway sends stable errors and closes.
- DATAGRAM spoofing requires the TLS session; source checks inside the tunnel
  are part of M1 and are currently **not implemented**.

Residual: a client authorized by the CA can still consume its own quota and
create load within `max_sessions`; per-tenant accounting is M4.

### A3. Rogue or compromised gateway

- Clients pin the deployment CA and verify the server name; a rogue gateway
  without a valid certificate is rejected (verified in `doomvpn selftest`).
- A gateway with a valid certificate but malicious operation can read
  non-end-to-end-encrypted traffic. Operators must disclose this.
- Private gateways (M3+) are intended to reduce third-party exposure, not to
  remove the operator's visibility.

### A4. Compromised credentials

- Device certificates are per device; revocation is designed for the control
  service (M3/M4) and is not implemented.
- The lab CA private key lives on disk (0600) and is disposable. Production key
  custody is an owner decision.

### A5. Resource exhaustion

- Control frames are bounded at 8 KiB; envelopes at 1350 bytes.
- Session count and per-session paths/grants are capped.
- Dedup windows are fixed-size bitsets, one per (session, flow), shared across
  paths; flow tables are capped per session and per process.
- No unbounded queue or allocation is reachable from a malformed frame in the
  loopback harness.
- DATAGRAM rate limiting, per-flow byte caps, conntrack limits and CPU budgets
  are M1/M2 work and are currently absent.

### A6. Supply chain and build integrity

- Dependencies are pinned in `Cargo.lock`; build uses maintained crates only.
- No third-party analytics, no auto-update channel, no store distribution yet.
- SBOM, dependency scanning, signed builds and provenance are M6.

## 4. Data handling in M0

- Gateway logs: session id, lease address, gateway id/tenant, admission outcome
  and stable error codes. It does **not** log payloads, destinations, DNS names,
  tokens, or certificate bodies.
- Sessions and grants are in memory only and disappear on restart.
- Evidence files under `docs/evidence/` contain test results, versions and
  timestamps; no user data.
- The CLI writes ephemeral lab keys to the requested directory.

This must be re-audited when the data path, resolver and diagnostics land
(PRIV-01). "No logs" is not claimed.

## 5. Explicit non-goals in version 1

- Anonymity against the gateway operator or destination services.
- Protecting traffic that bypasses the tunnel.
- IPv6 transport (blocked; see ADR-0005).
- Resisting a compromised OS kernel, rooted device, or physical attacker.
- Wire compatibility with any other VPN product.

## 6. Review status

No independent review has been performed. Before any public deployment or
release candidate: review protocol parsing, TLS configuration, the privileged
network helper, mobile enforcement and the privacy inventory; resolve critical
and high findings; record reviewer names, dates and scope.
