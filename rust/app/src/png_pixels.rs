use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_png_pixels::{decode, dimensions, header_channel_depth};

fn size(limit: u64, input: &[u8], output: &mut [u8]) -> bool {
    if limit == 0 && output.len() == 1 {
        let Some(depth) = header_channel_depth(input) else { return false };
        output[0] = depth;
        return true;
    }
    let Ok(limit) = usize::try_from(limit) else { return false };
    let [a, b, c, d] = output else { return false };
    let Some((width, height)) = dimensions(input, limit) else { return false };
    [*a, *b] = (width as u16).to_le_bytes();
    [*c, *d] = (height as u16).to_le_bytes();
    true
}

fn pixels(frame: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let width = (frame & 0xffff) as usize;
        let height = usize::try_from(frame >> 16).ok()?;
        let limit = width.checked_mul(height)?;
        let picture = decode(input, limit, Some((width, height)), |_| true, loom_wire_bytes::inflate_zlib)?;
        Some(picture.rgba)
    })
}

loom_bridge::border! {
    fill telegram_png_dimensions = size;
}

loom_bridge::border! {
    answer telegram_png_pixels = pixels;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checks_the_pixel_budget_before_inflation_and_the_frame_on_decode() {
        let cases = include_bytes!("../../png-pixels/tests/swift.bin");
        let length = u32::from_be_bytes(cases[..4].try_into().unwrap()) as usize;
        let file = &cases[4..4 + length];
        let mut output = [0; 4];
        assert!(!size(0, file, &mut output));
        assert!(!size(1, file, &mut output[..3]));
        assert!(!size(1, &file[..length - 1], &mut output));
        assert!(size(1, file, &mut output));
        assert_eq!(output, [1, 0, 1, 0]);
        let mut depth = [0u8; 1];
        assert!(size(0, file, &mut depth));
        assert_eq!(depth, [1]);
        assert!(!size(0, &file[..20], &mut depth));
        let refused = bytes(|| None);
        assert_eq!(pixels(2 | (1 << 16), file), refused);
        assert_eq!(pixels(u64::MAX, file), refused);
        assert_ne!(pixels(1 | (1 << 16), file), refused);
    }
}
