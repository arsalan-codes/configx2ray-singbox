//! DoomVpn wire format, version 1.
//!
//! Two encodings share one version number:
//!
//! * A fixed-size, network-byte-order **packet envelope** for payloads carried
//!   in QUIC DATAGRAM frames. The envelope is a logical packet identity that is
//!   repeated on every transport that carries a copy of the same packet.
//! * Length-prefixed **control frames** carried on a reliable QUIC stream.
//!   Bodies are JSON in version 1 so that field additions stay inspectable;
//!   frame length is capped so a peer can never force an unbounded allocation.
//!
//! Nothing in this crate performs I/O, so it can be fuzzed and property-tested
//! without a network.

mod control;
mod envelope;
mod error;

pub use control::{
    decode_control, encode_control, CloseReason, ControlMessage, ErrorCode, CONTROL_HEADER_LEN,
    MAX_CAPABILITY_LEN, MAX_CONTROL_BODY, MAX_CONTROL_CAPABILITIES, MAX_CONTROL_FRAME,
    MAX_GRANT_LEN, MAX_IDENTITY_LEN, MAX_MESSAGE_LEN,
};
pub use envelope::{Envelope, PacketKind, ENVELOPE_HEADER_LEN, MAX_DATAGRAM_SIZE};
pub use error::ProtocolError;

/// Application protocol identifier negotiated with ALPN.
pub const ALPN: &[u8] = b"doomvpn/1";

/// Current protocol version. A peer must reject anything else.
pub const PROTOCOL_VERSION: u8 = 1;

/// Four-byte magic at the start of every datagram, ASCII `DVN1`.
pub const MAGIC: [u8; 4] = *b"DVN1";

/// Minimum inner IPv4 MTU we promise to carry. Transports that cannot carry an
/// envelope of this size plus a full inner packet are not eligible for IPv4.
pub const MIN_INNER_MTU_V4: usize = 576;

/// Inner IPv6 minimum link MTU required by RFC 8200. Version 1 does not yet
/// carry IPv6 and blocks it explicitly at the firewall layer.
pub const MIN_INNER_MTU_V6: usize = 1280;
