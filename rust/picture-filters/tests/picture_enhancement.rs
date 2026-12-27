#![forbid(unsafe_code)]

use telegram_picture_filters::{Enhancement, srgb_decode, srgb_encode};

fn ramp(start: usize, end: usize) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(256 * 4);
    for index in 0..=255 {
        let v = (start + (end - start) * index / 255) as u8;
        bytes.extend_from_slice(&[v, v, v, 255]);
    }
    bytes
}

#[test]
fn enhance_lifts_dim_frames_and_expands_contrast() {
    let still = ramp(15, 78);
    let enhancer = Enhancement::new(&still, 256, 1, srgb_encode, srgb_decode).unwrap();
    let mut result = still.clone();
    assert!(enhancer.apply_rgba(&mut result, 256, 1, 256 * 4));
    let gray: Vec<u8> = result.chunks_exact(4).map(|p| p[0]).collect();
    let mut sorted = gray.clone();
    sorted.sort();
    assert_eq!(sorted, gray);
    assert!(i32::from(gray[255]) - i32::from(gray[0]) > 90);
    assert!(gray[128] > 90);
    for px in result.chunks_exact(4) {
        assert_eq!(px[0], px[1]);
        assert_eq!(px[0], px[2]);
        assert_eq!(px[3], 255);
    }
}

#[test]
fn tone_and_shadow_levels_against_core_image() {
    let check = |input: Vec<u8>, samples: [i32; 7]| {
        let enhancer = Enhancement::new(&input, 256, 1, srgb_encode, srgb_decode).unwrap();
        let mut result = input;
        assert!(enhancer.apply_rgba(&mut result, 256, 1, 256 * 4));
        for (x, expected) in [0usize, 32, 64, 128, 192, 224, 255].into_iter().zip(samples) {
            assert!((i32::from(result[4 * x]) - expected).abs() <= 6, "sample {x}");
        }
    };
    check(ramp(0, 255), [0, 61, 103, 165, 213, 236, 255]);
    check(ramp(15, 78), [43, 66, 92, 132, 162, 174, 184]);
    let mut steps = Vec::with_capacity(256 * 4);
    for i in 0..256 {
        let v = (48 + (i / 64) * 32) as u8;
        steps.extend_from_slice(&[v, v, v, 255]);
    }
    check(steps, [50, 50, 106, 158, 205, 205, 205]);
}

#[test]
fn non_opaque_frames_remain_premultiplied() {
    let first = ramp(15, 78);
    let adjustment = Enhancement::new(&first, 256, 1, srgb_encode, srgb_decode).unwrap();
    let bytes: [u8; 16] = [0, 0, 0, 0, 8, 24, 16, 32, 32, 96, 64, 128, 64, 191, 128, 255];
    let mut pixels = bytes.to_vec();
    assert!(adjustment.apply_rgba(&mut pixels, 4, 1, 16));
    assert_ne!(pixels, bytes);
    for i in (0..bytes.len()).step_by(4) {
        assert_eq!(pixels[i + 3], bytes[i + 3]);
        for channel in 0..3 {
            assert!(pixels[i + channel] <= bytes[i + 3]);
        }
    }
}

#[test]
fn enhancer_uses_a_bounded_sample_and_rejects_missing_input() {
    assert!(Enhancement::new(&[0, 0, 0, 0], 1, 1, srgb_encode, srgb_decode).is_none());
    assert!(Enhancement::new(&vec![255u8; 257 * 4], 257, 1, srgb_encode, srgb_decode).is_none());
    assert!(Enhancement::new(&vec![255u8; 257 * 4], 1, 257, srgb_encode, srgb_decode).is_none());
    assert!(Enhancement::new(&[], 0, 0, srgb_encode, srgb_decode).is_none());
    assert!(Enhancement::new(&[255, 255, 255], 1, 1, srgb_encode, srgb_decode).is_none());
}
