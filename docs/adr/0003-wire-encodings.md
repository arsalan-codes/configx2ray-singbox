# ADR-0003: Binary data envelope, bounded JSON control frames

Date: 2026-12-11
Status: accepted for protocol version 1

## Context

The data path must be compact and allocation-free on the hot path. The control
plane changes more often and benefits from inspectable messages during early
development. Both must be safe to parse from hostile input.

## Decision

- Data packets use a fixed 32-byte binary envelope, network byte order, with a
  version, kind, flags, session, epoch, flow and sequence; see
  `docs/PROTOCOL.md`.
- Control messages use a 3-byte frame header (kind + big-endian length) around a
  JSON body, capped at 8 KiB, with post-decode field validation and a strict
  kind/body match.
- Version 1 rejects unknown envelope kinds, flag bits and control kinds; there
  is no permissive fallback.

## Consequences

- The hot path never parses JSON and never allocates for envelope decoding.
- Control payloads are self-describing, so errors, future fields and
  diagnostics remain readable without a generated schema.
- JSON bodies are larger than binary ones. Control traffic is rare, so this is
  acceptable; a binary control codec can be introduced with a version bump if
  measurements justify it.
- Size limits and strict kind matching are tested with property tests over
  arbitrary bytes.

## Verification

`cargo test -p doomvpn-protocol` (fixed vectors, bounds, arbitrary-input
property tests).
