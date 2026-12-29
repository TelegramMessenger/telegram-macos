use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_png_pixels::ico::{decode, frame_count};

const FLAG_FRAME_INDEX: u64 = 1 << 63;
const FLAG_TARGET_SIZE: u64 = 1 << 62;
const LIMIT_MASK: u64 = (1 << 62) - 1;

fn count(_flags: u64, input: &[u8], output: &mut [u8]) -> bool {
    let [a, b, c, d] = output else { return false };
    let Some(total) = frame_count(input) else { return false };
    let Ok(total) = u32::try_from(total) else { return false };
    [*a, *b, *c, *d] = total.to_le_bytes();
    true
}

fn preview(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let pixel_limit = usize::try_from(flags & LIMIT_MASK).ok()?;
        let has_frame = flags & FLAG_FRAME_INDEX != 0;
        let has_target = flags & FLAG_TARGET_SIZE != 0;
        if has_frame && has_target {
            return None;
        }
        let (target, frame_index, payload) = if has_frame {
            let (raw, rest) = input.split_first_chunk::<4>()?;
            (None, Some(u32::from_le_bytes(*raw) as usize), rest)
        } else if has_target {
            let (raw, rest) = input.split_first_chunk::<16>()?;
            let w = f64::from_le_bytes(raw[0..8].try_into().ok()?);
            let h = f64::from_le_bytes(raw[8..16].try_into().ok()?);
            (Some((w, h)), None, rest)
        } else {
            (None, None, input)
        };
        let mut picture = decode(payload, target, pixel_limit, frame_index, loom_wire_bytes::inflate_zlib)?;
        let width = u32::try_from(picture.width).ok()?;
        let height = u32::try_from(picture.height).ok()?;
        picture.rgba.reserve_exact(8);
        picture.rgba.extend_from_slice(&width.to_le_bytes());
        picture.rgba.extend_from_slice(&height.to_le_bytes());
        Some(picture.rgba)
    })
}

loom_bridge::border! {
    fill telegram_ico_frame_count = count;
}

loom_bridge::border! {
    answer telegram_ico_preview = preview;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_and_decodes_ico_frames_through_the_border() {
        let mut icon = vec![0, 0, 1, 0, 1, 0, 2, 1, 0, 0, 1, 0, 32, 0, 56, 0, 0, 0, 22, 0, 0, 0];
        icon.extend_from_slice(&[40, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 32, 0]);
        icon.extend_from_slice(&[0; 24]);
        icon.extend_from_slice(&[0, 0, 255, 255, 255, 0, 0, 128]);
        icon.extend_from_slice(&[0; 8]);
        let mut out = [0u8; 4];
        assert!(count(0, &icon, &mut out));
        assert_eq!(out, [1, 0, 0, 0]);
        assert!(!count(0, &icon, &mut out[..3]));
        assert!(!count(0, b"nope", &mut out));
        let refused = bytes(|| None);
        assert_eq!(preview(0, &icon), refused);
        assert_eq!(preview(1, &icon), refused);
        assert_eq!(preview(FLAG_FRAME_INDEX | FLAG_TARGET_SIZE | 4, &icon), refused);
        let mut with_frame = 0u32.to_le_bytes().to_vec();
        with_frame.extend_from_slice(&icon);
        assert_ne!(preview(FLAG_FRAME_INDEX | 4, &with_frame), refused);
        let mut bad_frame = 1u32.to_le_bytes().to_vec();
        bad_frame.extend_from_slice(&icon);
        assert_eq!(preview(FLAG_FRAME_INDEX | 4, &bad_frame), refused);
    }
}
