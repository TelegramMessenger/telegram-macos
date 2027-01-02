mod canvas;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{ColorSpace, Effect, Picture, Rect, Renderer};

fn strip(pixels: &[u8]) -> Picture<'static> {
    image(pixels.len() / 4, 1, ColorSpace::Srgb, pixels.to_vec())
}

fn grays(gray: impl Fn(i32) -> i32) -> Picture<'static> {
    strip(&(0..256).flat_map(|index| [gray(index) as u8; 3].into_iter().chain([255])).collect::<Vec<_>>())
}

fn ramp(start: i32, end: i32) -> Picture<'static> {
    grays(|index| start + (end - start) * index / 255)
}

fn drawn(picture: &Picture<'_>) -> Vec<u8> {
    bytes(PLAIN, picture, picture.extent())
}

#[test]
fn enhance_lifts_dim_frames_and_expands_contrast() {
    let still = ramp(15, 78);
    let result = drawn(&still.enhancer().unwrap().enhance(&still));
    let pixels = result.as_chunks::<4>().0;
    assert!(pixels.is_sorted_by_key(|pixel| pixel[0]));
    assert!(pixels[255][0] - pixels[0][0] > 90);
    assert!(pixels[128][0] > 90);
    assert!(pixels.iter().all(|&[r, g, b, alpha]| [g, b, alpha] == [r, r, 255]));
}

#[test]
fn same_enhancer_and_dissolve_across_different_frames() {
    let correction = ramp(0, 80).enhancer().unwrap();
    let other = ramp(149, 243).enhancer().unwrap();
    let first = strip(&[48, 48, 48, 255, 24, 24, 24, 128]);
    let second = strip(&[48, 48, 48, 255, 225, 225, 225, 255]).transformed(moved(-35.0, 10.0));
    let adjusted = correction.enhance(&second);
    assert_eq!(adjusted.extent(), second.extent());
    let full = drawn(&adjusted);
    assert_eq!(full[0], drawn(&correction.enhance(&first))[0]);
    assert_ne!(full, drawn(&other.enhance(&second)));
    let half = drawn(&second.applying(Effect::Dissolve { target: adjusted.clone(), amount: 0.5 }));
    assert!((2 * i32::from(half[0]) - 48 - i32::from(full[0])).abs() <= 1);
    assert_eq!(drawn(&adjusted), full);
}

#[test]
fn tone_and_shadow_levels_against_core_image() {
    for (input, samples) in [
        (ramp(0, 255), [0_u8, 61, 103, 165, 213, 236, 255]),
        (ramp(15, 78), [43, 66, 92, 132, 162, 174, 184]),
        (grays(|index| 48 + index / 64 * 32), [50, 50, 106, 158, 205, 205, 205]),
    ] {
        let result = drawn(&input.enhancer().unwrap().enhance(&input));
        for (x, expected) in [0, 32, 64, 128, 192, 224, 255].into_iter().zip(samples) {
            assert!(result[4 * x].abs_diff(expected) <= 6, "sample {x} is {}, expected {expected}", result[4 * x]);
        }
    }
}

#[test]
fn non_opaque_frames_remain_premultiplied() {
    let pixels = [0, 0, 0, 0, 8, 24, 16, 32, 32, 96, 64, 128, 64, 191, 128, 255];
    let result = ramp(15, 78).enhancer().unwrap().enhance(&strip(&pixels));
    for renderer in [PLAIN, LINEAR] {
        let output = bytes(renderer, &result, result.extent());
        assert_ne!(output, pixels);
        for (output, input) in output.as_chunks::<4>().0.iter().zip(pixels.as_chunks::<4>().0) {
            assert_eq!(output[3], input[3]);
            assert!(output.iter().all(|&byte| byte <= input[3]));
        }
    }
}

#[test]
fn a_saturated_display_p3_frame_keeps_its_color_space_and_endpoints() {
    let pixels: Vec<u8> = (0..32 * 64)
        .flat_map(|index| {
            let red = (index % 64 * 255 / 63) as u8;
            [red, (index / 64 * 255 / 31) as u8, 255 - red, 255]
        })
        .collect();
    let frame = image(64, 32, ColorSpace::DisplayP3, pixels.clone());
    let enhanced = frame.enhancer().unwrap().enhance(&frame);
    for linear in [false, true] {
        let result = bytes(Renderer { output: ColorSpace::DisplayP3, linear }, &enhanced, frame.extent());
        assert_eq!(result.len(), pixels.len());
        assert!(result.iter().zip(&pixels).all(|(one, other)| one.abs_diff(*other) <= 2));
    }
}

#[test]
fn enhancer_uses_a_bounded_sample_and_rejects_missing_input() {
    let colors = [color(0.0, 0.0, 0.0, 1.0), color(1.0, 1.0, 1.0, 1.0)];
    let gradient = Picture::linear_gradient(colors, (0.0, 0.0), (100_000.0, 0.0));
    assert!(gradient.enhancer().is_none());
    let large = gradient.cropped(Rect::new(0.0, -10.0, 100_000.0, 2.0));
    assert_eq!(large.enhancer().unwrap().enhance(&large).extent(), large.extent());
    assert!(strip(&[0; 4]).enhancer().is_none());
    assert!(image(1, 1, ColorSpace::Other(7), vec![32, 44, 2, 255]).enhancer().is_none());
    assert!(ramp(0, 255).applying(Effect::Blur { sigma: f64::NAN }).enhancer().is_none());
}
