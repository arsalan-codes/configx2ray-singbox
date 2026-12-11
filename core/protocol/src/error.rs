use thiserror::Error;

/// Everything that can be wrong with bytes received from a peer.
///
/// Decoding errors are deliberately free of peer-controlled text so they can be
/// logged without echoing attacker data.
#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum ProtocolError {
    #[error("datagram too short: {len} bytes, need at least {min}")]
    TooShort { len: usize, min: usize },

    #[error("bad magic")]
    BadMagic,

    #[error("unsupported protocol version {0}")]
    UnsupportedVersion(u8),

    #[error("unknown packet kind {0}")]
    UnknownPacketKind(u8),

    #[error("unknown envelope flags 0x{0:02x}")]
    UnknownFlags(u8),

    #[error("reserved envelope byte must be zero, got {0}")]
    ReservedNotZero(u8),

    #[error("payload too large: {len} bytes, maximum {max}")]
    PayloadTooLarge { len: usize, max: usize },

    #[error("buffer too small: need {needed} bytes, have {actual}")]
    BufferTooSmall { needed: usize, actual: usize },

    #[error("control frame too short: {len} bytes, need at least {min}")]
    FrameTooShort { len: usize, min: usize },

    #[error("control frame too large: {len} bytes, maximum {max}")]
    FrameTooLarge { len: usize, max: usize },

    #[error("unknown control kind {0}")]
    UnknownControlKind(u8),

    #[error("control frame length mismatch: declared {declared}, actual {actual}")]
    FrameLengthMismatch { declared: usize, actual: usize },

    #[error("control frame kind does not match body")]
    ControlKindMismatch,

    #[error("invalid control body: {0}")]
    InvalidControlBody(String),

    #[error("invalid field: {0}")]
    InvalidField(&'static str),
}
