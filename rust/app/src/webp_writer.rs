use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_webp_writer::{
    ColorSpace, encode as encode_webp, encode_alpha, levels as webp_levels,
};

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

pub fn alpha(dimensions: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let width = usize::try_from(dimensions & 0xFFFF_FFFF).ok()?;
        let height = usize::try_from(dimensions >> 32).ok()?;
        encode_alpha(input, width, height)
    })
}

pub fn levels(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != 64 || output.len() != 44 {
        return false;
    }
    let mut rows = [[0i32; 4]; 4];
    for (index, chunk) in input.chunks_exact(4).enumerate() {
        let Ok(word) = chunk.try_into() else {
            return false;
        };
        rows[index / 4][index % 4] = i32::from_le_bytes(word);
    }
    let (values, last, has_values, details) = webp_levels(rows);
    for (index, value) in values.into_iter().enumerate() {
        output[index * 2..index * 2 + 2].copy_from_slice(&value.to_le_bytes());
    }
    output[32..36].copy_from_slice(&last.to_le_bytes());
    output[36..40].copy_from_slice(&u32::from(has_values).to_le_bytes());
    output[40..44].copy_from_slice(&details.to_le_bytes());
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
    }

    #[test]
    fn encodes_valid_picture_alpha_and_levels_and_refuses_bad_inputs() {
        assert!(!is_done(encode(0, &[0; 8])));
        let mut input = Vec::with_capacity(24 + 64);
        input.extend_from_slice(&4i64.to_le_bytes());
        input.extend_from_slice(&4i64.to_le_bytes());
        input.extend_from_slice(&85.0f64.to_le_bytes());
        input.extend_from_slice(&[255u8; 64]);
        assert!(is_done(encode(0, &input)));
        assert!(!is_done(encode(1, &input)));
        assert!(!is_done(encode(2, &input)));

        assert!(is_done(alpha(4 | (4 << 32), &[255u8; 16])));
        assert!(!is_done(alpha(4 | (4 << 32), &[255u8; 15])));

        let mut out = [0u8; 44];
        assert!(levels(0, &[0u8; 64], &mut out));
        assert_eq!(i32::from_le_bytes(out[32..36].try_into().unwrap()), -1);
        assert_eq!(u32::from_le_bytes(out[36..40].try_into().unwrap()), 0);
        assert!(!levels(0, &[0u8; 60], &mut out));
        assert!(!levels(0, &[0u8; 64], &mut [0u8; 40]));
    }
}
