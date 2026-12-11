use crate::{ProtocolError, MAGIC, PROTOCOL_VERSION};

/// Fixed portion of every datagram envelope, in bytes.
pub const ENVELOPE_HEADER_LEN: usize = 32;

/// Upper bound for one encrypted datagram, chosen to stay below a 1500-byte
/// outer MTU after QUIC, TLS and UDP headers on every supported path.
pub const MAX_DATAGRAM_SIZE: usize = 1350;

/// Largest payload an envelope can carry.
pub const MAX_PAYLOAD_LEN: usize = MAX_DATAGRAM_SIZE - ENVELOPE_HEADER_LEN;

const FLAG_FRAGMENT: u8 = 0b0000_0001;
const FLAG_RESERVED_MASK: u8 = !FLAG_FRAGMENT;

/// What a datagram carries.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum PacketKind {
    /// One inner IP packet (or one fragment of one, in a future version).
    Data = 1,
    /// Bounded measurement probe. Carries no user payload.
    Probe = 2,
    /// Authenticated aggregate feedback for one direction.
    Feedback = 3,
}

impl PacketKind {
    pub fn from_u8(value: u8) -> Result<Self, ProtocolError> {
        match value {
            1 => Ok(Self::Data),
            2 => Ok(Self::Probe),
            3 => Ok(Self::Feedback),
            other => Err(ProtocolError::UnknownPacketKind(other)),
        }
    }
}

/// A logical packet identity plus its payload.
///
/// Every copy of the same logical packet uses an identical envelope, so a
/// receiver can deduplicate copies that arrive on different paths.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Envelope<'a> {
    pub kind: PacketKind,
    pub session_id: u64,
    pub epoch: u32,
    pub flow_id: u32,
    pub sequence: u64,
    pub fragment: bool,
    pub payload: &'a [u8],
}

impl<'a> Envelope<'a> {
    /// Builds an envelope, rejecting payloads that cannot fit one datagram.
    pub fn new(
        kind: PacketKind,
        session_id: u64,
        epoch: u32,
        flow_id: u32,
        sequence: u64,
        payload: &'a [u8],
    ) -> Result<Self, ProtocolError> {
        if payload.len() > MAX_PAYLOAD_LEN {
            return Err(ProtocolError::PayloadTooLarge {
                len: payload.len(),
                max: MAX_PAYLOAD_LEN,
            });
        }
        Ok(Self {
            kind,
            session_id,
            epoch,
            flow_id,
            sequence,
            fragment: false,
            payload,
        })
    }

    /// Number of bytes this envelope occupies on the wire.
    pub fn encoded_len(&self) -> usize {
        ENVELOPE_HEADER_LEN + self.payload.len()
    }

    /// Writes the envelope into `out`, returning the number of bytes written.
    pub fn encode_into(&self, out: &mut [u8]) -> Result<usize, ProtocolError> {
        let needed = self.encoded_len();
        if out.len() < needed {
            return Err(ProtocolError::BufferTooSmall {
                needed,
                actual: out.len(),
            });
        }
        if self.payload.len() > MAX_PAYLOAD_LEN {
            return Err(ProtocolError::PayloadTooLarge {
                len: self.payload.len(),
                max: MAX_PAYLOAD_LEN,
            });
        }

        out[0..4].copy_from_slice(&MAGIC);
        out[4] = PROTOCOL_VERSION;
        out[5] = self.kind as u8;
        out[6] = if self.fragment { FLAG_FRAGMENT } else { 0 };
        out[7] = 0;
        out[8..16].copy_from_slice(&self.session_id.to_be_bytes());
        out[16..20].copy_from_slice(&self.epoch.to_be_bytes());
        out[20..24].copy_from_slice(&self.flow_id.to_be_bytes());
        out[24..32].copy_from_slice(&self.sequence.to_be_bytes());
        out[ENVELOPE_HEADER_LEN..needed].copy_from_slice(self.payload);
        Ok(needed)
    }

    /// Appends the envelope to a reusable buffer.
    pub fn encode_to_vec(&self, out: &mut Vec<u8>) -> Result<(), ProtocolError> {
        let start = out.len();
        out.resize(start + self.encoded_len(), 0);
        self.encode_into(&mut out[start..])?;
        Ok(())
    }

    /// Allocates the encoded datagram.
    pub fn to_vec(&self) -> Result<Vec<u8>, ProtocolError> {
        let mut out = Vec::with_capacity(self.encoded_len());
        self.encode_to_vec(&mut out)?;
        Ok(out)
    }

    /// Parses a datagram, rejecting anything that is not exactly one envelope.
    ///
    /// The returned payload borrows from `buf`, so decoding never allocates.
    pub fn decode(buf: &'a [u8]) -> Result<Self, ProtocolError> {
        if buf.len() < ENVELOPE_HEADER_LEN {
            return Err(ProtocolError::TooShort {
                len: buf.len(),
                min: ENVELOPE_HEADER_LEN,
            });
        }
        if buf[0..4] != MAGIC {
            return Err(ProtocolError::BadMagic);
        }
        if buf[4] != PROTOCOL_VERSION {
            return Err(ProtocolError::UnsupportedVersion(buf[4]));
        }
        let kind = PacketKind::from_u8(buf[5])?;
        let flags = buf[6];
        if flags & FLAG_RESERVED_MASK != 0 {
            return Err(ProtocolError::UnknownFlags(flags));
        }
        if buf[7] != 0 {
            return Err(ProtocolError::ReservedNotZero(buf[7]));
        }
        if buf.len() > MAX_DATAGRAM_SIZE {
            return Err(ProtocolError::PayloadTooLarge {
                len: buf.len() - ENVELOPE_HEADER_LEN,
                max: MAX_PAYLOAD_LEN,
            });
        }

        let session_id = u64::from_be_bytes(buf[8..16].try_into().expect("fixed slice"));
        let epoch = u32::from_be_bytes(buf[16..20].try_into().expect("fixed slice"));
        let flow_id = u32::from_be_bytes(buf[20..24].try_into().expect("fixed slice"));
        let sequence = u64::from_be_bytes(buf[24..32].try_into().expect("fixed slice"));

        Ok(Self {
            kind,
            session_id,
            epoch,
            flow_id,
            sequence,
            fragment: flags & FLAG_FRAGMENT != 0,
            payload: &buf[ENVELOPE_HEADER_LEN..],
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;

    const VECTOR_JSON: &str = include_str!("../testdata/envelope_v1.json");

    #[derive(serde::Deserialize)]
    struct Vector {
        name: String,
        kind: String,
        session_id: u64,
        epoch: u32,
        flow_id: u32,
        sequence: u64,
        payload_hex: String,
        wire_hex: String,
    }

    fn kind_from(name: &str) -> PacketKind {
        match name {
            "data" => PacketKind::Data,
            "probe" => PacketKind::Probe,
            "feedback" => PacketKind::Feedback,
            other => panic!("unknown vector kind {other}"),
        }
    }

    #[test]
    fn published_test_vectors_round_trip_byte_exactly() {
        let vectors: Vec<Vector> = serde_json::from_str(VECTOR_JSON).expect("vector file");
        assert!(!vectors.is_empty());

        for vector in vectors {
            let payload = hex::decode(&vector.payload_hex).expect("payload hex");
            let envelope = Envelope::new(
                kind_from(&vector.kind),
                vector.session_id,
                vector.epoch,
                vector.flow_id,
                vector.sequence,
                &payload,
            )
            .expect("valid vector");
            let wire = envelope.to_vec().expect("encode");
            assert_eq!(hex::encode(&wire), vector.wire_hex, "{}", vector.name);

            let decoded = Envelope::decode(&wire).expect("decode");
            assert_eq!(decoded, envelope, "{}", vector.name);
            assert_eq!(decoded.payload, payload.as_slice(), "{}", vector.name);
        }
    }

    #[test]
    fn header_layout_is_fixed_and_network_ordered() {
        let (envelope, expected) = (
            Envelope::new(
                PacketKind::Data,
                0x0102_0304_0506_0708,
                0x0a0b_0c0d,
                7,
                9,
                b"Hi",
            )
            .unwrap(),
            "44564e3101010000\
             0102030405060708\
             0a0b0c0d\
             00000007\
             0000000000000009\
             4869",
        );
        assert_eq!(hex::encode(envelope.to_vec().unwrap()), expected);
        assert_eq!(envelope.encoded_len(), ENVELOPE_HEADER_LEN + 2);
    }

    #[test]
    fn rejects_short_bad_magic_and_versions() {
        assert!(matches!(
            Envelope::decode(&[0u8; 31]),
            Err(ProtocolError::TooShort { .. })
        ));

        let mut wire = Envelope::new(PacketKind::Data, 1, 1, 1, 1, b"x")
            .unwrap()
            .to_vec()
            .unwrap();
        wire[0] = b'X';
        assert!(matches!(
            Envelope::decode(&wire),
            Err(ProtocolError::BadMagic)
        ));

        let mut wire = Envelope::new(PacketKind::Data, 1, 1, 1, 1, b"x")
            .unwrap()
            .to_vec()
            .unwrap();
        wire[4] = 2;
        assert!(matches!(
            Envelope::decode(&wire),
            Err(ProtocolError::UnsupportedVersion(2))
        ));
    }

    #[test]
    fn rejects_unknown_kinds_flags_and_dirty_reserved_bytes() {
        let base = Envelope::new(PacketKind::Data, 1, 1, 1, 1, b"x")
            .unwrap()
            .to_vec()
            .unwrap();

        let mut wire = base.clone();
        wire[5] = 9;
        assert!(matches!(
            Envelope::decode(&wire),
            Err(ProtocolError::UnknownPacketKind(9))
        ));

        let mut wire = base.clone();
        wire[6] = 0x80;
        assert!(matches!(
            Envelope::decode(&wire),
            Err(ProtocolError::UnknownFlags(0x80))
        ));

        let mut wire = base;
        wire[7] = 1;
        assert!(matches!(
            Envelope::decode(&wire),
            Err(ProtocolError::ReservedNotZero(1))
        ));
    }

    #[test]
    fn enforces_datagram_and_buffer_bounds() {
        let payload = vec![0u8; MAX_PAYLOAD_LEN];
        let envelope = Envelope::new(PacketKind::Data, 1, 1, 1, 1, &payload).unwrap();
        assert_eq!(envelope.encoded_len(), MAX_DATAGRAM_SIZE);

        let too_big = vec![0u8; MAX_PAYLOAD_LEN + 1];
        assert!(matches!(
            Envelope::new(PacketKind::Data, 1, 1, 1, 1, &too_big),
            Err(ProtocolError::PayloadTooLarge { .. })
        ));

        let mut small = [0u8; ENVELOPE_HEADER_LEN];
        assert!(matches!(
            envelope.encode_into(&mut small),
            Err(ProtocolError::BufferTooSmall { .. })
        ));
    }

    proptest! {
        #[test]
        fn arbitrary_bytes_never_panic(buf in proptest::collection::vec(any::<u8>(), 0..4096)) {
            let _ = Envelope::decode(&buf);
        }

        #[test]
        fn valid_envelopes_round_trip(
            kind in prop_oneof![Just(PacketKind::Data), Just(PacketKind::Probe), Just(PacketKind::Feedback)],
            session_id in any::<u64>(),
            epoch in any::<u32>(),
            flow_id in any::<u32>(),
            sequence in any::<u64>(),
            payload in proptest::collection::vec(any::<u8>(), 0..=MAX_PAYLOAD_LEN),
        ) {
            let envelope = Envelope::new(kind, session_id, epoch, flow_id, sequence, &payload)
                .expect("bounded payload");
            let wire = envelope.to_vec().expect("encode");
            prop_assert!(wire.len() <= MAX_DATAGRAM_SIZE);
            let decoded = Envelope::decode(&wire).expect("decode");
            prop_assert_eq!(decoded, envelope);
            prop_assert_eq!(decoded.payload, payload.as_slice());
        }
    }
}
