use std::time::Duration;

use doomvpn_protocol::{
    decode_control, encode_control, ControlMessage, CONTROL_HEADER_LEN, MAX_CONTROL_BODY,
};
use quinn::{RecvStream, SendStream};
use rand::RngCore;

use crate::TransportError;

/// Generates the 16-byte hex nonce that binds HELLO to ACCEPT.
pub fn new_nonce() -> String {
    let mut bytes = [0u8; 16];
    rand::rngs::OsRng.fill_bytes(&mut bytes);
    hex::encode(bytes)
}

/// Writes exactly one control frame. The stream stays open for later frames.
pub async fn write_control(
    send: &mut SendStream,
    message: &ControlMessage,
) -> Result<(), TransportError> {
    let frame = encode_control(message)?;
    send.write_all(&frame).await?;
    Ok(())
}

/// Reads exactly one control frame, enforcing the protocol size cap.
pub async fn read_control(recv: &mut RecvStream) -> Result<ControlMessage, TransportError> {
    let mut header = [0u8; CONTROL_HEADER_LEN];
    recv.read_exact(&mut header).await?;
    let declared = u16::from_be_bytes([header[1], header[2]]) as usize;
    if declared > MAX_CONTROL_BODY {
        return Err(TransportError::Protocol(
            doomvpn_protocol::ProtocolError::FrameTooLarge {
                len: declared + CONTROL_HEADER_LEN,
                max: doomvpn_protocol::MAX_CONTROL_FRAME,
            },
        ));
    }

    let mut frame = vec![0u8; CONTROL_HEADER_LEN + declared];
    frame[..CONTROL_HEADER_LEN].copy_from_slice(&header);
    if declared > 0 {
        recv.read_exact(&mut frame[CONTROL_HEADER_LEN..]).await?;
    }
    Ok(decode_control(&frame)?)
}

/// Reads one control frame with a deadline.
pub async fn read_control_timeout(
    recv: &mut RecvStream,
    timeout: Duration,
) -> Result<ControlMessage, TransportError> {
    tokio::time::timeout(timeout, read_control(recv))
        .await
        .map_err(|_| TransportError::Timeout)?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nonces_are_32_hex_characters_and_unique() {
        let a = new_nonce();
        let b = new_nonce();
        assert_eq!(a.len(), 32);
        assert!(a.bytes().all(|byte| byte.is_ascii_hexdigit()));
        assert_ne!(a, b);
    }
}
