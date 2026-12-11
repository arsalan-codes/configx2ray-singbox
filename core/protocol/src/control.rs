use crate::{ProtocolError, PROTOCOL_VERSION};

/// Bytes before the JSON body: one kind byte and a big-endian `u16` length.
pub const CONTROL_HEADER_LEN: usize = 3;

/// A peer may never force a larger allocation than this for one control frame.
pub const MAX_CONTROL_FRAME: usize = 8 * 1024;

/// Maximum JSON body length.
pub const MAX_CONTROL_BODY: usize = MAX_CONTROL_FRAME - CONTROL_HEADER_LEN;

/// Maximum length of a device, tenant or gateway identifier.
pub const MAX_IDENTITY_LEN: usize = 96;

/// Maximum number of negotiated capabilities in HELLO.
pub const MAX_CONTROL_CAPABILITIES: usize = 16;

/// Maximum length of one capability token.
pub const MAX_CAPABILITY_LEN: usize = 32;

/// Maximum length of an opaque join grant.
pub const MAX_GRANT_LEN: usize = 512;

/// Maximum length of a human-readable error or close message.
pub const MAX_MESSAGE_LEN: usize = 256;

/// Reliable control-plane messages.
///
/// Version 1 carries JSON bodies inside a compact binary frame. Fields are
/// additive; an unknown field is ignored, an unknown `type` is rejected.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ControlMessage {
    /// First message on a new authenticated connection.
    Hello {
        version: u8,
        device_id: String,
        tenant: String,
        #[serde(default)]
        capabilities: Vec<String>,
        /// 16 random bytes, lowercase hex, echoed in ACCEPT to bind the reply.
        nonce: String,
    },
    /// Session admitted on the path that sent HELLO.
    Accept {
        session_id: u64,
        epoch: u32,
        /// Address lease assigned to the logical tunnel.
        address: std::net::Ipv4Addr,
        prefix_len: u8,
        resolver: String,
        policy_generation: u64,
        max_datagram_size: u16,
        expires_at_unix: u64,
        session_grace_secs: u32,
        gateway_id: String,
        /// Path this ACCEPT belongs to (0 is the opening path).
        path_id: u32,
        /// Echo of the HELLO or JOIN nonce, binding the reply to this handshake.
        nonce: String,
    },
    /// Attach a second path to an existing logical session.
    Join {
        grant: String,
        path_id: u32,
        nonce: String,
    },
    /// The gateway validated the path transport and is ready to schedule on it.
    PathReady {
        path_id: u32,
    },
    Heartbeat {
        seq: u64,
    },
    Close {
        reason: CloseReason,
        #[serde(default)]
        message: Option<String>,
    },
    Error {
        code: ErrorCode,
        message: String,
        retryable: bool,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CloseReason {
    ClientRequest,
    ServerShutdown,
    SessionExpired,
    PolicyViolation,
    IdleTimeout,
    ProtocolError,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    BadVersion,
    Unauthenticated,
    Forbidden,
    SessionExpired,
    UnknownSession,
    GrantInvalid,
    GrantReused,
    GrantExpired,
    NoCapacity,
    DatagramsUnsupported,
    PolicyViolation,
    Internal,
}

impl ControlMessage {
    /// Frame kind byte, fixed per variant so a body cannot change its meaning.
    pub fn kind(&self) -> u8 {
        match self {
            Self::Hello { .. } => 1,
            Self::Accept { .. } => 2,
            Self::Join { .. } => 3,
            Self::PathReady { .. } => 4,
            Self::Heartbeat { .. } => 5,
            Self::Close { .. } => 6,
            Self::Error { .. } => 7,
        }
    }

    fn kind_matches(kind: u8, message: &Self) -> bool {
        kind == message.kind()
    }

    /// Checks field bounds. Called on both encode and decode.
    pub fn validate(&self) -> Result<(), ProtocolError> {
        match self {
            Self::Hello {
                version,
                device_id,
                tenant,
                capabilities,
                nonce,
            } => {
                if *version != PROTOCOL_VERSION {
                    return Err(ProtocolError::UnsupportedVersion(*version));
                }
                validate_identity(device_id, "device_id")?;
                validate_identity(tenant, "tenant")?;
                if capabilities.len() > MAX_CONTROL_CAPABILITIES {
                    return Err(ProtocolError::InvalidField("capabilities"));
                }
                for capability in capabilities {
                    if capability.is_empty() || capability.len() > MAX_CAPABILITY_LEN {
                        return Err(ProtocolError::InvalidField("capability"));
                    }
                }
                if nonce.len() != 32 || !nonce.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return Err(ProtocolError::InvalidField("nonce"));
                }
            }
            Self::Accept {
                prefix_len,
                resolver,
                max_datagram_size,
                gateway_id,
                nonce,
                ..
            } => {
                if !(1..=32).contains(prefix_len) {
                    return Err(ProtocolError::InvalidField("prefix_len"));
                }
                if resolver.is_empty() || resolver.len() > MAX_IDENTITY_LEN {
                    return Err(ProtocolError::InvalidField("resolver"));
                }
                if *max_datagram_size < 576 {
                    return Err(ProtocolError::InvalidField("max_datagram_size"));
                }
                validate_identity(gateway_id, "gateway_id")?;
                if nonce.len() != 32 || !nonce.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return Err(ProtocolError::InvalidField("nonce"));
                }
            }
            Self::Join {
                grant,
                path_id,
                nonce,
            } => {
                if grant.is_empty() || grant.len() > MAX_GRANT_LEN {
                    return Err(ProtocolError::InvalidField("grant"));
                }
                if *path_id == 0 {
                    return Err(ProtocolError::InvalidField("path_id"));
                }
                if nonce.len() != 32 || !nonce.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return Err(ProtocolError::InvalidField("nonce"));
                }
            }
            Self::Close { message, .. } => {
                validate_message(message)?;
            }
            Self::Error { message, .. } => {
                if message.len() > MAX_MESSAGE_LEN {
                    return Err(ProtocolError::InvalidField("message"));
                }
            }
            Self::PathReady { .. } | Self::Heartbeat { .. } => {}
        }
        Ok(())
    }
}

fn validate_identity(value: &str, field: &'static str) -> Result<(), ProtocolError> {
    if value.is_empty() || value.len() > MAX_IDENTITY_LEN {
        return Err(ProtocolError::InvalidField(field));
    }
    // Identifiers are opaque, but must not smuggle control characters into logs.
    if value.chars().any(|c| c.is_control()) {
        return Err(ProtocolError::InvalidField(field));
    }
    Ok(())
}

fn validate_message(message: &Option<String>) -> Result<(), ProtocolError> {
    if let Some(text) = message {
        if text.len() > MAX_MESSAGE_LEN {
            return Err(ProtocolError::InvalidField("message"));
        }
    }
    Ok(())
}

/// Encodes one control frame: `kind`, `u16` body length, JSON body.
pub fn encode_control(message: &ControlMessage) -> Result<Vec<u8>, ProtocolError> {
    message.validate()?;
    let body = serde_json::to_vec(message)
        .map_err(|error| ProtocolError::InvalidControlBody(error.to_string()))?;
    if body.len() > MAX_CONTROL_BODY {
        return Err(ProtocolError::FrameTooLarge {
            len: body.len() + CONTROL_HEADER_LEN,
            max: MAX_CONTROL_FRAME,
        });
    }
    let mut out = Vec::with_capacity(CONTROL_HEADER_LEN + body.len());
    out.push(message.kind());
    out.extend_from_slice(&(body.len() as u16).to_be_bytes());
    out.extend_from_slice(&body);
    Ok(out)
}

/// Parses exactly one control frame.
pub fn decode_control(frame: &[u8]) -> Result<ControlMessage, ProtocolError> {
    if frame.len() < CONTROL_HEADER_LEN {
        return Err(ProtocolError::FrameTooShort {
            len: frame.len(),
            min: CONTROL_HEADER_LEN,
        });
    }
    let kind = frame[0];
    if !(1..=7).contains(&kind) {
        return Err(ProtocolError::UnknownControlKind(kind));
    }
    let declared = u16::from_be_bytes([frame[1], frame[2]]) as usize;
    let actual = frame.len() - CONTROL_HEADER_LEN;
    if declared != actual {
        return Err(ProtocolError::FrameLengthMismatch { declared, actual });
    }
    if declared > MAX_CONTROL_BODY {
        return Err(ProtocolError::FrameTooLarge {
            len: frame.len(),
            max: MAX_CONTROL_FRAME,
        });
    }

    let message: ControlMessage = serde_json::from_slice(&frame[CONTROL_HEADER_LEN..])
        .map_err(|error| ProtocolError::InvalidControlBody(error.to_string()))?;

    if !ControlMessage::kind_matches(kind, &message) {
        return Err(ProtocolError::ControlKindMismatch);
    }
    message.validate()?;
    Ok(message)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    fn hello() -> ControlMessage {
        ControlMessage::Hello {
            version: 1,
            device_id: "device-01".into(),
            tenant: "tenant-a".into(),
            capabilities: vec!["datagram".into(), "resilient".into()],
            nonce: "00112233445566778899aabbccddeeff".into(),
        }
    }

    fn accept() -> ControlMessage {
        ControlMessage::Accept {
            session_id: 42,
            epoch: 7,
            address: "10.66.0.2".parse().unwrap(),
            prefix_len: 16,
            resolver: "10.66.0.1".into(),
            policy_generation: 3,
            max_datagram_size: 1200,
            expires_at_unix: 1_800_000_000,
            session_grace_secs: 30,
            gateway_id: "gw-test".into(),
            path_id: 0,
            nonce: "ffeeddccbbaa99887766554433221100".into(),
        }
    }

    #[test]
    fn all_messages_round_trip() {
        let messages = vec![
            hello(),
            accept(),
            ControlMessage::Join {
                grant: "grant-token".into(),
                path_id: 2,
                nonce: "00112233445566778899aabbccddeeff".into(),
            },
            ControlMessage::PathReady { path_id: 2 },
            ControlMessage::Heartbeat { seq: 99 },
            ControlMessage::Close {
                reason: CloseReason::ClientRequest,
                message: None,
            },
            ControlMessage::Error {
                code: ErrorCode::GrantInvalid,
                message: "join grant is not valid".into(),
                retryable: false,
            },
        ];

        for message in messages {
            let frame = encode_control(&message).expect("encode");
            let decoded = decode_control(&frame).expect("decode");
            assert_eq!(decoded, message);
        }
    }

    #[test]
    fn frame_header_is_kind_then_big_endian_length() {
        let frame = encode_control(&ControlMessage::Heartbeat { seq: 1 }).unwrap();
        assert_eq!(frame[0], 5);
        let declared = u16::from_be_bytes([frame[1], frame[2]]) as usize;
        assert_eq!(declared, frame.len() - CONTROL_HEADER_LEN);
        assert!(frame.len() < MAX_CONTROL_FRAME);
    }

    #[test]
    fn rejects_wrong_length_unknown_kind_and_kind_spoofing() {
        let frame = encode_control(&ControlMessage::PathReady { path_id: 1 }).unwrap();

        assert!(matches!(
            decode_control(&frame[..2]),
            Err(ProtocolError::FrameTooShort { .. })
        ));

        let mut truncated = frame.clone();
        truncated.pop();
        assert!(matches!(
            decode_control(&truncated),
            Err(ProtocolError::FrameLengthMismatch { .. })
        ));

        let mut trailing = frame.clone();
        trailing.push(0);
        assert!(matches!(
            decode_control(&trailing),
            Err(ProtocolError::FrameLengthMismatch { .. })
        ));

        let mut unknown = frame.clone();
        unknown[0] = 9;
        assert!(matches!(
            decode_control(&unknown),
            Err(ProtocolError::UnknownControlKind(9))
        ));

        // Claim the frame is HELLO while the body is PATH_READY.
        let mut spoofed = frame;
        spoofed[0] = 1;
        assert!(matches!(
            decode_control(&spoofed),
            Err(ProtocolError::ControlKindMismatch)
        ));
    }

    #[test]
    fn rejects_oversized_frames_and_invalid_fields() {
        let mut oversized = vec![0u8; MAX_CONTROL_FRAME + 1];
        oversized[0] = 1;
        let body_len = (MAX_CONTROL_FRAME + 1 - CONTROL_HEADER_LEN) as u16;
        oversized[1..3].copy_from_slice(&body_len.to_be_bytes());
        assert!(matches!(
            decode_control(&oversized),
            Err(ProtocolError::FrameTooLarge { .. })
        ));

        let bad_version = ControlMessage::Hello {
            version: 2,
            device_id: "device-01".into(),
            tenant: "tenant-a".into(),
            capabilities: vec![],
            nonce: "00112233445566778899aabbccddeeff".into(),
        };
        assert!(matches!(
            encode_control(&bad_version),
            Err(ProtocolError::UnsupportedVersion(2))
        ));

        let long_nonce = ControlMessage::Hello {
            version: 1,
            device_id: "d".into(),
            tenant: "t".into(),
            capabilities: vec![],
            nonce: "abc".into(),
        };
        assert!(matches!(
            encode_control(&long_nonce),
            Err(ProtocolError::InvalidField("nonce"))
        ));

        let bad_address = ControlMessage::Accept {
            session_id: 42,
            epoch: 7,
            address: "10.66.0.2".parse().unwrap(),
            prefix_len: 0,
            resolver: "10.66.0.1".into(),
            policy_generation: 3,
            max_datagram_size: 1200,
            expires_at_unix: 1_800_000_000,
            session_grace_secs: 30,
            gateway_id: "gw-test".into(),
            path_id: 0,
            nonce: "ffeeddccbbaa99887766554433221100".into(),
        };
        assert!(matches!(
            encode_control(&bad_address),
            Err(ProtocolError::InvalidField("prefix_len"))
        ));
    }

    proptest! {
        #[test]
        fn arbitrary_frames_never_panic(frame in proptest::collection::vec(any::<u8>(), 0..16384)) {
            let _ = decode_control(&frame);
        }

        #[test]
        fn hello_identifiers_round_trip(
            device in "[a-z0-9-]{1,64}",
            tenant in "[a-z0-9-]{1,64}",
            nonce in "[0-9a-f]{32}",
        ) {
            let message = ControlMessage::Hello {
                version: 1,
                device_id: device,
                tenant,
                capabilities: vec!["datagram".into()],
                nonce,
            };
            let frame = encode_control(&message).expect("encode");
            prop_assert_eq!(decode_control(&frame).expect("decode"), message);
        }
    }
}
