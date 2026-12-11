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
- The gateway must keep per-session state across connections and must
  reference-count paths before releasing a session (M1).
- MTU, congestion and RTT are measured per path, matching the scheduler model.
- The gateway address must be reachable from every path; discovery/affinity is
  a later concern (M4).
- Currently, admission creates one session per connection and closing it
  releases the session. JOIN over the transport is not wired yet; that is the
  first M1 task after the data path foundation.

## Verification

`doomvpn selftest` shows one admitted path, its exclusive lease and session
release on close. Multi-path behaviour is not yet implemented.
