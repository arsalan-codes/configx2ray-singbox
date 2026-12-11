# ADR-0002: One QUIC connection per physical path

Date: 2026-12-11
Status: accepted for M0, implemented for admission

## Context

Bonding requires packets from one logical tunnel to travel over several
independent networks at the same time. QUIC connection migration moves one
connection between addresses but does not keep two paths carrying traffic
simultaneously.

## Decision

A logical tunnel owns a stable session id, epoch and address lease. Each
eligible physical path establishes its **own** QUIC connection to the same
gateway instance, authenticated with the same device identity. One connection
becomes the opening path; additional paths attach with a single-use join grant
and share the session.

## Consequences

- Loss or loss of an interface affects one connection, not the whole session.
- The gateway keeps per-session state across connections; a path registry closes
  the session only when its last path closes.
- MTU, congestion and RTT are measured per path, matching the scheduler model.
- The gateway address must be reachable from every path; discovery/affinity is
  a later concern (M4).
- Path ids are chosen by the client for joins; the opening path is id 0. A
  duplicate path id and a fifth joined path are rejected.
- The loopback harness (`doomvpn demo`) verifies JOIN, shared-session continuity
  and the path-loss behaviour; OS-level routing is still missing.

## Verification

`doomvpn selftest` shows one admitted path, its exclusive lease and session
release on close. `doomvpn demo` joins path B to path A's session, exchanges
encrypted DATAGRAMs on both, drops a duplicate copy, closes path A and continues
on path B with the same session id, epoch and lease.
