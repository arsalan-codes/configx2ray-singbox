# ADR-0005: Block IPv6 in protocol version 1

Date: 2026-12-11
Status: accepted, disclosed limitation

## Context

RFC 8200 requires a usable IPv6 link MTU of at least 1280 bytes, and IPv6
carries extension headers and fragmentation rules that a v1 tunnel cannot yet
handle safely. Shipping half-working IPv6 would create silent black holes and
firewall bypass risk.

## Decision

- Version 1 carries IPv4 only.
- The client and gateway reject IPv6 inner packets and block IPv6 at the
  firewall when the tunnel is protected.
- The limitation is shown in client UI and documentation; there is no
  "IPv6 out of scope" silence.

## Consequences

- A dual-stack service reachable over IPv6 can still be used, but only via the
  IPv4 tunnel; native IPv6-only destinations and IPv6 literals fail.
- Users on IPv6-only access networks cannot use version 1.
- Adding IPv6 later requires an MTU plan, extension-header parsing, fragment
  handling and new tests (NET-07), not just an envelope flag.
- This decision must be revisited before claiming general availability on
  IPv6-heavy carriers.

## Verification

Envelope and admission tests are IPv4-only. No IPv6 path has been executed, so
none is claimed.
