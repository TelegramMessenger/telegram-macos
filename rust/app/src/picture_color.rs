use telegram_headless_pictures::{ColorSpace, color_sums, convert};
use telegram_picture_filters::averaged_into;

const BATCH_BYTES: usize = 1 << 20;

fn spaces(direction: u64) -> Option<(ColorSpace, ColorSpace)> {
    use ColorSpace::{DisplayP3, Srgb};
    match direction {
        0 => Some((Srgb, Srgb)),
        1 => Some((Srgb, DisplayP3)),
        2 => Some((DisplayP3, Srgb)),
        _ => None,
    }
}

fn converted(direction: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((from, to)) = spaces(direction) else {
        return false;
    };
    if from == to
        || input.len() != output.len()
        || input.len() > BATCH_BYTES
        || !input.len().is_multiple_of(4)
    {
        return false;
    }
    output.copy_from_slice(input);
    convert(output, from, to)
}

fn sums(direction: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((from, to)) = spaces(direction) else {
        return false;
    };
    if output.len() != 24 || input.len() > BATCH_BYTES {
        return false;
    }
    let Some(channels) = color_sums(input, from, to) else {
        return false;
    };
    for (bytes, value) in output.chunks_exact_mut(8).zip(channels) {
        bytes.copy_from_slice(&(value as u64).to_ne_bytes());
    }
    true
}

pub fn story_histograms(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 4 * 48 * 2 {
        return false;
    }
    let Some(bins) = telegram_picture_filters::story_image_histograms(input) else { return false };
    for (part, count) in output.as_chunks_mut::<2>().0.iter_mut().zip(bins.as_flattened()) {
        *part = count.to_ne_bytes();
    }
    true
}

pub fn averaged(key: u64, input: &[u8], output: &mut [u8]) -> bool {
    if (key >> 63) != 0 {
        return false;
    }
    let src_w = (key & 0x7FFF_FFFF) as usize;
    let dst_w = ((key >> 31) & 0x7FFF_FFFF) as usize;
    let rounded = ((key >> 62) & 1) != 0;
    let (Some(src_row), Some(dst_row)) = (src_w.checked_mul(4), dst_w.checked_mul(4)) else {
        return false;
    };
    if src_row == 0 || dst_row == 0 || input.len() % src_row != 0 || output.len() % dst_row != 0 {
        return false;
    }
    let (src_h, dst_h) = (input.len() / src_row, output.len() / dst_row);
    averaged_into(
        input,
        (src_w, src_h),
        src_row,
        output,
        (dst_w, dst_h),
        dst_row,
        rounded,
    )
}

loom_bridge::border! {
    fill telegram_picture_convert = converted;
    fill telegram_picture_color_sums = sums;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn story_channels_use_native_counts() {
        let mut out = [0; 384];
        let pixels = [255, 0, 0, 255].repeat(4096);
        assert!(story_histograms(0, &pixels, &mut out));
        for i in [10, 95, 96, 144] {
            assert_eq!(out[2 * i..2 * i + 2], 4096u16.to_ne_bytes());
        }
        assert!(!story_histograms(0, &pixels, &mut out[1..]));
        assert!(!story_histograms(0, &pixels[1..], &mut out));
    }

    #[test]
    fn rejects_unknown_directions_partial_pixels_and_wrong_output_sizes() {
        for direction in [3, u64::MAX] {
            assert!(!converted(direction, &[0; 4], &mut [0; 4]));
            assert!(!sums(direction, &[0; 4], &mut [0; 24]));
        }
        assert!(!converted(0, &[0; 4], &mut [0; 4]));
        assert!(!converted(1, &[0; 4], &mut [0; 8]));
        let mut partial = [42; 3];
        assert!(!converted(2, &[0; 3], &mut partial));
        assert_eq!(partial, [42; 3]);
        assert!(!sums(1, &[], &mut [0; 24]));
        assert!(!sums(0, &[0; 5], &mut [0; 24]));
        assert!(!sums(2, &[0; 4], &mut [0; 23]));
        assert!(!sums(2, &[0; 4], &mut [0; 25]));
        let large = vec![0; BATCH_BYTES + 4];
        let mut output = vec![42; large.len()];
        assert!(!converted(1, &large, &mut output));
        assert!(output.iter().all(|&value| value == 42));
        assert!(!sums(1, &large, &mut [0; 24]));
    }

    #[test]
    fn directions_match_the_picture_color_spaces() {
        use ColorSpace::{DisplayP3, Srgb};
        let source = [255, 0, 0, 255, 1, 40, 128, 192, 9, 10, 11, 0];
        for (direction, from, to) in [(1, Srgb, DisplayP3), (2, DisplayP3, Srgb)] {
            let mut expected = source;
            assert!(convert(&mut expected, from, to));
            let mut result = [0; 12];
            assert!(converted(direction, &source, &mut result));
            assert_eq!(result, expected);
        }
    }

    #[test]
    fn sends_unrounded_sums_and_keeps_the_source_alpha() {
        let pixels = [255, 10, 30, 50, 0, 0, 0, 0, 20, 9, 1, 255];
        let mut result = [0; 24];
        assert!(sums(0, &pixels, &mut result));
        assert_eq!(result, [70u64, 19, 31].map(u64::to_ne_bytes).as_flattened());
        for direction in [1, 2] {
            let mut changed = [0; 12];
            assert!(converted(direction, &pixels, &mut changed));
            assert_eq!([changed[3], changed[7], changed[11]], [50, 0, 255]);
            assert!(sums(direction, &pixels, &mut result));
            let mut expected = [0; 24];
            assert!(sums(0, &changed, &mut expected));
            assert_eq!(result, expected);
        }
    }
}
