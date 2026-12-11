# ADR-0004: Coexistence with the existing config generator and Flutter client

Date: 2026-12-11
Status: accepted

## Context

The repository already contains a Node-based sing-box configuration generator
(`src/`, `dist/`, `test/`) and a Flutter client (`app/`) for a subscription
profile. The new project brief describes DoomVpn, an independent bonding VPN
with its own protocol and clients. Replacing the existing product in place would
destroy working user assets and history.

## Decision

- DoomVpn is added as a root-level Cargo workspace: `core/`, `services/`,
  `clients/cli/`, `docs/`.
- The existing generator, tests and Flutter app are left in place and unchanged.
  `app/` was rebranded earlier in a separate commit and is not part of the
  DoomVpn protocol or its verification chain.
- DoomVpn documentation lives under `docs/`; the existing `README.md` keeps its
  content and gains a short pointer to this project.
- No shared code or config is assumed between the two products.

## Consequences

- Two products share one git history; commits and docs must name the product
  they affect.
- CI, if added, must scope Rust and Node jobs separately.
- The Flutter client is not evidence for any DoomVpn client requirement. DoomVpn
  UX work starts fresh on its own stack.
- Repository-root commands (`cargo ...`) act on DoomVpn only.
