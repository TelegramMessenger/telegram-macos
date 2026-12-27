use telegram_headless_pictures::{ColorSpace, color_sums, convert};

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

loom_bridge::border! {
    fill telegram_picture_convert = converted;
    fill telegram_picture_color_sums = sums;
}

#[cfg(test)]
mod tests {
    use super::*;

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
