# ADR-0006: Verification and evidence policy

Date: 2026-12-11
Status: accepted, applies to every milestone

## Context

The brief forbids claiming a feature from a mock, a successful compile or a UI
toggle, and requires reproducible evidence. Multi-session work also needs a
state file another session can trust.

## Decision

- A requirement becomes `verified` only after a command runs on a stated
  platform and writes evidence under `docs/evidence/` or `target/evidence/`.
- Every evidence file records: commit revision, platform and kernel, command,
  tool versions where relevant, timestamp, and the observed result.
- Unit tests must exercise the real implementation, not a test double. A test
  double may only cover an external boundary, and the evidence must say so.
- Privileged tests run on the Linux target (WSL2 or a Linux host). Anything not
  executed is marked `planned` or `blocked` with the missing environment named.
- Thresholds from the brief are never loosened; an unmet target is a tracked
  failure, not a redefinition.
- `docs/STATUS.md` and `docs/REQUIREMENTS.md` are updated in the same commit as
  the work they describe.

## Consequences

- Some milestones stay partially verified; that is the intended state.
- Evidence adds small files to the repository; they contain no user data.
- A future CI job can regenerate evidence and compare it.
