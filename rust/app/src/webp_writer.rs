use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_webp_writer::{ColorSpace, encode as encode_webp};

const HEADER_BYTES: usize = 24;

pub fn encode(color_space: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < HEADER_BYTES {
            return None;
        }
        let space = match color_space {
            0 => ColorSpace::Srgb,
            1 => ColorSpace::DisplayP3,
            _ => return None,
        };
        let width = i64::from_le_bytes(input[0..8].try_into().ok()?);
        let height = i64::from_le_bytes(input[8..16].try_into().ok()?);
        let quality = f64::from_le_bytes(input[16..24].try_into().ok()?);
        encode_webp(width, height, &input[HEADER_BYTES..], space, quality)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    #[test]
    fn encodes_valid_picture_and_refuses_bad_inputs() {
        assert!(!is_done(encode(0, &[0; 8])));
        let mut input = Vec::with_capacity(24 + 64);
        input.extend_from_slice(&4i64.to_le_bytes());
        input.extend_from_slice(&4i64.to_le_bytes());
        input.extend_from_slice(&85.0f64.to_le_bytes());
        input.extend_from_slice(&[255u8; 64]);
        assert!(is_done(encode(0, &input)));
        assert!(!is_done(encode(1, &input)));
        assert!(!is_done(encode(2, &input)));
    }
}
