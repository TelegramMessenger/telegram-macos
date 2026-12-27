use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_clipboard_pictures::{
    Bitmap, MAXIMUM_PASTED_BITMAP_BYTES, MAXIMUM_PIXELS, bitmap_bytes as total_bitmap_bytes,
    write_bitmap as encode_dib,
};

const HEADER_BYTES: usize = 40;

pub fn bitmap_bytes(dimensions: u64, _input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let width = (dimensions & 0xFFFF_FFFF) as usize;
    let height = (dimensions >> 32) as usize;
    let Some(total) = total_bitmap_bytes(width, height) else {
        return false;
    };
    let Some(pixel_bytes) = total.checked_sub(HEADER_BYTES) else {
        return false;
    };
    output.copy_from_slice(&(pixel_bytes as u64).to_le_bytes());
    true
}

pub fn write_bitmap(dimensions: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let width = (dimensions & 0xFFFF_FFFF) as usize;
        let height = (dimensions >> 32) as usize;
        encode_dib(width, height, input)
    })
}

fn open_bitmap(max_pixels: u64, input: &[u8]) -> Option<Bitmap<'_>> {
    if input.len() > MAXIMUM_PASTED_BITMAP_BYTES {
        return None;
    }
    let limit = usize::try_from(max_pixels).ok()?.min(MAXIMUM_PIXELS);
    if limit == 0 {
        return None;
    }
    let bitmap = Bitmap::new(input, limit)?;
    if bitmap.width.checked_mul(bitmap.height)? > MAXIMUM_PIXELS {
        return None;
    }
    Some(bitmap)
}

pub fn probe_bitmap(max_pixels: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let Some(bitmap) = open_bitmap(max_pixels, input) else {
        return false;
    };
    let (Ok(width), Ok(height)) = (u32::try_from(bitmap.width), u32::try_from(bitmap.height))
    else {
        return false;
    };
    output[0..4].copy_from_slice(&width.to_le_bytes());
    output[4..8].copy_from_slice(&height.to_le_bytes());
    true
}

pub fn decode_bitmap(max_pixels: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(bitmap) = open_bitmap(max_pixels, input) else {
        return false;
    };
    bitmap.paint_into(output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
    }

    #[test]
    fn enforces_limits_and_roundtrips_bitmap() {
        let mut out = [0u8; 8];
        assert!(bitmap_bytes(4 | (3 << 32), &[], &mut out));
        assert_eq!(u64::from_le_bytes(out), 48);
        assert!(!bitmap_bytes(32_769 | (1 << 32), &[], &mut out));
        assert!(!bitmap_bytes(4096 | (4097 << 32), &[], &mut out));

        let rgba = [10u8, 20, 30, 255].repeat(4);
        assert!(is_done(write_bitmap(2 | (2 << 32), &rgba)));
        assert!(!is_done(write_bitmap(2 | (2 << 32), &rgba[..15])));

        let dib = encode_dib(2, 2, &rgba).unwrap();
        let mut dims = [0u8; 8];
        assert!(probe_bitmap(MAXIMUM_PIXELS as u64, &dib, &mut dims));
        assert_eq!(u32::from_le_bytes(dims[0..4].try_into().unwrap()), 2);
        assert_eq!(u32::from_le_bytes(dims[4..8].try_into().unwrap()), 2);
        assert!(!probe_bitmap(0, &dib, &mut dims));

        let mut decoded = [0u8; 16];
        assert!(decode_bitmap(MAXIMUM_PIXELS as u64, &dib, &mut decoded));
        assert_eq!(decoded, rgba.as_slice());
        assert!(!decode_bitmap(MAXIMUM_PIXELS as u64, &dib, &mut [0u8; 12]));
    }
}
