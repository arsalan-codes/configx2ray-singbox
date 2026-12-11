# DoomVpn protocol, version 1

Status: **experimental**. Version 1 is implemented far enough for the M0 secure
handshake and session admission. The DATAGRAM data path, JOIN wiring,
deduplication and MTU adaptation are specified here and marked *planned*; they
are not implemented and must not be advertised.

The design is original. It is informed by public descriptions of bonded VPNs
and by QUIC RFCs; it claims no compatibility with any other product.

## 1. Transport

| Property | Value |
|---|---|
| Transport | QUIC v1 (RFC 9000) |
| Security | TLS 1.3 (RFC 8446), AEAD from rustls/ring |
| Application protocol | ALPN `doomvpn/1`, verified on both ends |
| 0-RTT | Disabled (`max_early_data_size = 0`, `enable_early_data = false`) |
| Client authentication | X.509 certificate from the deployment CA; CN = device id, OU = tenant |
| Server authentication | Normal chain and name validation against the pinned CA |
| Datagrams | QUIC DATAGRAM (RFC 9221) required; HELLO must list `datagram` |
| Reliable control | One bidirectional QUIC stream per connection |
| Paths | One independently authenticated QUIC connection per physical path to the same gateway |

No fallback to plaintext exists. A client that cannot use DATAGRAM fails closed
with `datagrams_unsupported`.

## 2. Packet envelope (DATAGRAM)

Every inner packet copy is wrapped in a fixed 32-byte header. All integers are
big-endian. A decoder rejects anything outside the limits below.

| Offset | Size | Field | Meaning |
|---|---|---|---|
| 0 | 4 | magic | ASCII `DVN1` (`44 56 4e 31`) |
| 4 | 1 | version | `1` |
| 5 | 1 | kind | `1` data, `2` probe, `3` feedback |
| 6 | 1 | flags | bit 0 = fragment (reserved for a later version) |
| 7 | 1 | reserved | must be zero |
| 8 | 8 | session_id | unpredictable logical session identifier |
| 16 | 4 | epoch | fresh per session; stale epochs are rejected |
| 20 | 4 | flow_id | bounded per-session flow identifier |
| 24 | 8 | sequence | per-direction flow sequence number |
| 32 | n | payload | inner IP packet or fragment |

Limits:

- Maximum datagram: **1350 bytes**; maximum payload 1318 bytes.
- Inner IPv4 MTU promised: at least **576 bytes**. IPv6 has a minimum link MTU
  of 1280 bytes but is blocked in version 1 (ADR-0005).
- Unknown kinds, unknown flag bits, non-zero reserved bytes, short headers and
  oversized datagrams are rejected. Decoding never allocates.
- `MAX_DATAGRAM_SIZE` is an upper bound, not a promise: the effective envelope
  size is the minimum of this bound and the path's negotiated datagram size.

Copies of the same logical packet carry byte-identical envelopes, which is what
makes deduplication and first-copy delivery possible across paths. The envelope
does not contain a checksum: QUIC provides integrity.

### Test vector

```
kind=data session=0x0102030405060708 epoch=0x0a0b0c0d flow=7 seq=9 payload="Hello"
44564e31 01 01 0000 0102030405060708 0a0b0c0d 00000007 0000000000000009 48656c6c6f
```

The full set of vectors is `core/protocol/testdata/envelope_v1.json`; the codec
tests assert byte equality in both directions.

## 3. Control stream

Layout: `kind (u8)`, `body length (u16, big-endian)`, body.

- Maximum frame: 8192 bytes; maximum JSON body: 8189 bytes.
- The declared length must equal the bytes actually present.
- The frame kind must match the body's `type`; this prevents type confusion.
- Bodies are JSON in version 1. Unknown fields are ignored, unknown `type`
  values are rejected, and every field is bounds-checked after decoding.

| Kind | Message | Direction | Purpose |
|---|---|---|---|
| 1 | `hello` | client → gateway | version, device, tenant, capabilities, 16-byte hex nonce |
| 2 | `accept` | gateway → client | session id, epoch, lease address/prefix, resolver, policy generation, datagram size, expiry, grace, gateway id, nonce echo |
| 3 | `join` | client → gateway | single-use grant, path id |
| 4 | `path_ready` | gateway → client | path validated and schedulable |
| 5 | `heartbeat` | both | liveness, echoed with the same sequence |
| 6 | `close` | both | reason and optional bounded message |
| 7 | `error` | gateway → client | stable code, bounded message, retryable flag |

Stable error codes: `bad_version`, `unauthenticated`, `forbidden`,
`session_expired`, `unknown_session`, `grant_invalid`, `grant_reused`,
`grant_expired`, `no_capacity`, `datagrams_unsupported`, `policy_violation`,
`internal`.

## 4. Admission sequence (implemented)

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    C->>G: QUIC handshake (TLS 1.3, ALPN doomvpn/1, client cert)
    G->>G: verify chain, CN=device, OU=tenant, DATAGRAM
    C->>G: stream: HELLO (version, device, tenant, caps, nonce)
    G->>G: verify HELLO matches certificate and deployment tenant
    G->>G: allocate session id, epoch and exclusive address lease
    G->>C: ACCEPT (lease, resolver, limits, nonce echo)
    C->>G: DATAGRAM path (planned M1)
    G->>C: inner packet return path (planned M1)
```

Rules enforced today:

- The certificate, not the HELLO body, is the identity authority. A HELLO with
  a different device id or tenant is rejected with `forbidden`.
- The ACCEPT nonce must equal the HELLO nonce; a reply from another handshake is
  never accepted.
- `session_id` and `epoch` are generated from an OS CSPRNG and never zero.
- Address leases are exclusive for the session lifetime; the gateway address is
  offset 1 of the lease network (default `10.66.0.1/16`).
- Closing the QUIC path releases the session, its lease and its grants.
- Sessions expire after a bounded TTL (default 12 hours).

## 5. Join grants (implemented for the opening path and JOIN)

A join grant lets a second authenticated path attach to an existing logical
session. It is never sufficient on its own: the new connection must present a
certificate for the same device and tenant.

- Token format: `{22-char base64url id}.{64 hex chars}`.
- The tag is HMAC-SHA256 over a domain string and the binding fields: session
  id, epoch, device id, tenant, expiry and grant id.
- The server stores the grant record, not the token; the tag is compared in
  constant time.
- Redemption requires a live session with the same id and epoch, the same device
  and tenant as the certificate, an unused, unexpired grant, and an unused path
  id. The grant is marked used before the path is inserted.
- A JOIN connection sends `join { grant, path_id, nonce }` as its first control
  frame. The gateway resolves the grant, redeems it, echoes the same ACCEPT
  fields as the session (id, epoch, lease) with its own `path_id`, then runs the
  path.
- The gateway keeps a per-session path registry. A session closes only when its
  last path closes; closing one path of two keeps the session, epoch and lease.
- Grants expire after 60 seconds by default (capped at 300) and never outlive
  the session. At most 16 grant records are retained per session; expired
  unused grants are pruned.
- Replayed, tampered, cross-session, cross-tenant and expired grants have
  dedicated tests.

## 6. Data path in version 1 (harness)

Implemented and verified on loopback:

- A client opens one QUIC connection per path; additional paths JOIN the same
  session.
- Each synthetic inner packet is wrapped once in an envelope and sent as a QUIC
  DATAGRAM on one path.
- The gateway checks ALPN, DATAGRAM availability, session id, epoch, kind, flow
  and sequence, then consults **one dedup window per (session, flow) shared by
  every path**. The first valid copy is delivered; later copies, stale sequences
  and far-ahead sequences are dropped.
- In harness mode the accepted datagram is echoed unchanged, which proves the
  authenticated round trip. TUN injection and egress replace the echo next.
- Flow tables are capped per session (256) and process-wide (16 384); exceeding a
  cap drops new flows instead of growing memory.
- Closing the first path leaves the session alive on the remaining path; the
  session closes when its last path closes.

Still planned: TUN, routing/NAT, reordering buffering, flow expiry timers, MTU
adaptation, fragmentation, return-path scheduling and real aggregation.

## 7. Version negotiation and downgrade

- The version is in the envelope and in HELLO. A peer receiving any other
  version rejects with `bad_version`/`UnsupportedVersion`; there is no implicit
  downgrade and no plaintext mode.
- `accept.policy_generation` is monotonic; a client that sees an older
  generation than it already applied must treat the gateway as stale.
- Future versions may add frames and envelope kinds; unknown values remain fatal
  in version 1 so a downgrade cannot silently weaken policy.
