mod canvas;

use std::borrow::Cow;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{ColorSpace, Effect, Picture, PictureAdjustments, Rect, Renderer};

fn strip(pixels: &[u8]) -> Picture<'static> {
    image(pixels.len() / 4, 1, ColorSpace::Srgb, pixels.to_vec())
}

fn drawn(renderer: Renderer, picture: &Picture<'_>) -> Vec<u8> {
    bytes(renderer, picture, picture.extent())
}

fn cube(dimension: usize, rgba: impl Fn(f32, f32, f32) -> [f32; 4]) -> Effect<'static> {
    let part = |index: usize| index as f32 / (dimension - 1) as f32;
    let data = (0..dimension.pow(3))
        .flat_map(|i| rgba(part(i % dimension), part(i / dimension % dimension), part(i / dimension / dimension)))
        .flat_map(f32::to_le_bytes)
        .collect();
    Effect::ColorCube { data: Cow::Owned(data), dimension }
}

fn neutral() -> Effect<'static> {
    Effect::ColorControls { brightness: 0.0, contrast: 1.0, saturation: 1.0 }
}

fn temperature(neutral: f64, target: f64) -> Effect<'static> {
    Effect::Temperature { neutral, target }
}

fn levels(highlights: f64, shadows: f64) -> Effect<'static> {
    Effect::HighlightShadow { highlights, shadows }
}

fn story_curve() -> Effect<'static> {
    Effect::ToneCurve(vec![0.06, 0.17, 0.62, 0.92, 1.0])
}

#[test]
fn story_fade_in_linear_renderer_preserves_alpha() {
    let result = strip(&[0, 32, 96, 128, 0, 0, 0, 0])
        .applying(Effect::EncodeSrgb)
        .applying(Effect::Polynomial([0.2878 * 0.9, 1.0 - 1.1603 * 0.9, 1.708 * 0.9, -0.9772 * 0.9]))
        .applying(Effect::DecodeSrgb);
    assert_eq!(drawn(LINEAR, &result), [33, 42, 92, 128, 0, 0, 0, 0]);
}

fn finish(source: &Picture<'static>, vignette: f64, grain: f64) -> Vec<u8> {
    let result = source
        .applying(Effect::EncodeSrgb)
        .applying(Effect::VignetteAndGrain { vignette, grain })
        .applying(Effect::DecodeSrgb);
    assert_eq!(result.extent(), source.extent());
    drawn(LINEAR, &result)
}

#[test]
fn vignette_shades_straight_color_around_the_center_of_the_extent() {
    let source = Picture::color(color(0.25, 0.5, 0.75, 0.5)).cropped(Rect::new(-4.0, 7.0, 7.0, 5.0));
    let (dark, light) = (finish(&source, 1.0, 0.0), finish(&source, -1.0, 0.0));
    let pixel = |bytes: &[u8], index: usize| bytes[index * 4..][..4].to_vec();
    assert_eq!(pixel(&dark, 0), [9, 30, 61, 128]);
    assert_eq!(pixel(&light, 0), [66, 98, 119, 128]);
    assert_eq!(pixel(&dark, 2 * 7), [21, 51, 85, 128]);
    for result in [dark, light] {
        assert_eq!(pixel(&result, 2 * 7 + 3), [32, 64, 96, 128]);
        assert_eq!(pixel(&result, 34), pixel(&result, 0));
    }
}

#[test]
fn grain_follows_the_vignette_and_moves_with_the_picture() {
    let black = Picture::color(color(0.0, 0.0, 0.0, 0.5)).cropped(Rect::new(0.0, 0.0, 17.0, 13.0));
    let (light, grain) = (finish(&black, -1.0, 0.0), finish(&black, -1.0, 1.0));
    assert_eq!(finish(&black, 0.0, 1.0), drawn(PLAIN, &black));
    assert_eq!(finish(&black, -1.0, 1.0), grain);
    assert_eq!(finish(&black.transformed(moved(9.0, -6.0)), -1.0, 1.0), grain);
    let pixels = || grain.as_chunks::<4>().0.iter().zip(light.as_chunks::<4>().0);
    assert!(pixels().any(|(grain, light)| grain[0] < light[0]));
    assert!(pixels().any(|(grain, light)| grain[0] > light[0]));
    assert!(pixels().all(|(&[r, g, b, alpha], _)| [g, b, alpha] == [r, r, 128]));
}

#[test]
fn cube_interpolates_products_of_different_axes() {
    let result = strip(&[64, 128, 192, 255]).applying(cube(2, |r, g, b| [r * g, g * b, b * r, 1.0]));
    assert_eq!(drawn(PLAIN, &result), [32, 96, 48, 255]);
}

#[test]
fn cube_interpolates_premultiplied_values_before_alpha_mask() {
    let source = strip(&[64, 0, 0, 128]);
    let mask = Picture::color(color(0.0, 0.0, 0.0, 0.5)).cropped(source.extent());
    let result = source
        .applying(cube(2, |r, _, _| [0.75 * r, 0.0, 0.25 * (1.0 - r), 0.25 + 0.5 * r]))
        .applying(Effect::Masked { mask, background: strip(&[0; 4]), by_alpha: true });
    assert_eq!(drawn(PLAIN, &result), [24, 0, 8, 32]);
}

#[test]
fn identity_cube_and_neutral_color_controls_keep_pixel_bytes() {
    let pixels = [41, 90, 197, 255, 74, 3, 119, 147, 0, 0, 0, 0];
    let source = strip(&pixels);
    assert_eq!(drawn(PLAIN, &source.applying(cube(3, |r, g, b| [r, g, b, 1.0]))), pixels);
    assert_eq!(drawn(PLAIN, &source.applying(neutral())), pixels);
    assert_eq!(finish(&source, 0.0, 0.0), pixels);
}

#[test]
fn neutral_adjustments_are_drawn_byte_for_byte() {
    let pixels = [40, 90, 200, 255, 220, 180, 60, 255, 15, 12, 30, 255, 64, 32, 16, 128];
    let nearly = PictureAdjustments {
        warmth: 0.005,
        vignette: -0.005,
        shadows_color: [1.0, 0.0, 0.0],
        ..PictureAdjustments::default()
    };
    for values in [PictureAdjustments::default(), nearly] {
        assert_eq!(drawn(PLAIN, &strip(&pixels).applying(Effect::Adjustments(values))), pixels);
    }
}

#[test]
fn brightness_moves_straight_channels_and_clamps_to_alpha() {
    let brighter = Effect::ColorControls { brightness: 0.2, contrast: 1.0, saturation: 1.0 };
    assert_eq!(drawn(PLAIN, &strip(&[40, 80, 140, 160]).applying(brighter)), [72, 112, 160, 160]);
}

#[test]
fn neutral_color_controls_keep_wide_gamut_until_after_blur() {
    let source = image(2, 1, ColorSpace::DisplayP3, vec![0, 0, 0, 255, 255, 0, 0, 255]);
    let blur = || Effect::Blur { sigma: 1.0 };
    let expected = [163, 0, 0, 255, 238, 0, 0, 255];
    assert_eq!(drawn(LINEAR, &source.applying(blur())), expected);
    for contrast in [1.0, 1.0 + 1.0 / 67_108_864.0, 1.00001] {
        let near = source.applying(Effect::ColorControls { brightness: 0.0, contrast, saturation: 1.0 });
        assert_eq!(drawn(LINEAR, &near.applying(blur())), expected, "{contrast}");
    }
}

fn check(
    renderer: Renderer,
    pixels: &[u8],
    effects: impl IntoIterator<Item = Effect<'static>>,
    expected: &[u8],
    tolerance: u8,
) {
    let source = image(pixels.len() / 4, 1, renderer.output, pixels.to_vec());
    let output = drawn(renderer, &effects.into_iter().fold(source, |picture, effect| picture.applying(effect)));
    assert_eq!(output.len(), expected.len());
    for (index, (&byte, &expected)) in output.iter().zip(expected).enumerate() {
        let alpha = index | 3;
        assert!(byte <= pixels[alpha]);
        let tolerance = if index == alpha { 0 } else { tolerance };
        assert!(byte.abs_diff(expected) <= tolerance, "byte {index} is {byte}, expected {expected}");
    }
}

#[test]
fn temperature_moves_the_white_point_and_keeps_alpha() {
    let pixels = [112, 112, 112, 255, 80, 56, 20, 128, 0, 0, 0, 0];
    let warm = [147, 107, 63, 255, 99, 53, 10, 128, 0, 0, 0, 0];
    let cold = [98, 112, 143, 255, 72, 57, 27, 128, 0, 0, 0, 0];
    check(PLAIN, &pixels, [temperature(6500.0, 4200.0)], &warm, 2);
    check(PLAIN, &pixels, [temperature(6500.0, 8800.0)], &cold, 2);
    check(PLAIN, &pixels, [temperature(4200.0, 4200.0)], &pixels, 0);
}

#[test]
fn highlights_and_shadows_on_straight_colors() {
    let pixels = [24, 18, 9, 255, 203, 161, 95, 255, 80, 56, 20, 128];
    let lifted = [43, 33, 18, 255, 197, 148, 77, 255, 79, 53, 16, 128];
    let lowered = [19, 13, 4, 255, 185, 134, 63, 255, 71, 45, 11, 128];
    check(PLAIN, &pixels, [levels(0.7, 0.4)], &lifted, 4);
    check(PLAIN, &pixels, [levels(0.5, -0.5)], &lowered, 3);
    check(PLAIN, &pixels, [levels(1.0, 0.0)], &pixels, 0);
}

#[test]
fn master_curve_uses_perceptual_knots_and_preserves_transparent_black() {
    let pixels = [0, 0, 0, 0, 0, 0, 0, 255, 42, 79, 135, 255, 61, 111, 88, 192];
    let plain = [0, 0, 0, 0, 1, 1, 1, 255, 57, 139, 213, 255, 107, 167, 147, 192];
    let linear = [0, 0, 0, 0, 15, 15, 15, 255, 24, 66, 171, 255, 52, 143, 104, 192];
    check(PLAIN, &pixels, [story_curve()], &plain, 1);
    check(LINEAR, &pixels, [story_curve()], &linear, 1);
    check(LINEAR, &pixels, [Effect::ToneCurve(vec![0.0, 0.25, 0.5, 0.75, 1.0])], &pixels, 0);
}

#[test]
fn strong_shadow_lift_keeps_saturated_colors_and_alpha() {
    let pixels = [127, 127, 15, 255, 15, 47, 111, 255, 31, 0, 63, 255, 50, 44, 11, 117];
    let lifted = [186, 186, 63, 255, 45, 95, 170, 255, 70, 0, 116, 255, 80, 73, 35, 117];
    let curved = [127, 127, 14, 255, 14, 27, 105, 255, 19, 10, 40, 255, 47, 38, 7, 117];
    check(LINEAR, &pixels, [levels(0.0, 1.0)], &lifted, 6);
    check(LINEAR, &pixels, [Effect::ToneCurve(vec![0.04, 0.16])], &curved, 1);
}

#[test]
fn story_adjustments_preserve_the_matching_display_p3_space() {
    let pixels = [148, 91, 41, 255, 66, 48, 121, 182, 51, 126, 75, 255, 0, 0, 0, 0, 210, 219, 166, 255];
    let expected = [206, 99, 43, 255, 83, 41, 150, 182, 86, 185, 73, 255, 0, 0, 0, 0, 247, 246, 168, 255];
    let renderer = Renderer { output: ColorSpace::DisplayP3, linear: true };
    check(renderer, &pixels, [temperature(6500.0, 5200.0), levels(0.7, 0.4), story_curve()], &expected, 4);
}

#[test]
fn shadows_keep_saturated_display_p3_colors() {
    let renderer = Renderer { output: ColorSpace::DisplayP3, linear: true };
    let expected = [0, 238, 0, 255, 37, 216, 255, 255];
    check(renderer, &[0, 240, 0, 255, 48, 224, 255, 255], [levels(0.7, 0.4)], &expected, 1);
}

#[test]
fn story_adjustments_in_render_order() {
    let pixels = [0, 0, 0, 0, 112, 112, 112, 255, 80, 56, 20, 128, 61, 111, 88, 192];
    let expected = [0, 0, 0, 0, 184, 171, 148, 255, 112, 70, 10, 128, 85, 157, 102, 192];
    check(LINEAR, &pixels, [temperature(6500.0, 5200.0), levels(0.7, 0.4), story_curve()], &expected, 5);
}

#[test]
fn incomplete_and_nonfinite_color_effects_are_rejected() {
    let source = strip(&[0, 0, 0, 255]);
    let Effect::ColorCube { data, .. } = cube(2, |r, g, b| [r, g, b, 1.0]) else { unreachable!() };
    for effect in [
        Effect::ColorCube { data: Cow::Borrowed(&data[..data.len() - 1]), dimension: 2 },
        cube(2, |r, g, b| [if r + g + b == 3.0 { f32::NAN } else { r }, g, b, 1.0]),
        Effect::Polynomial([0.0, f64::INFINITY, 0.0, 0.0]),
        temperature(f64::NAN, 4200.0),
        levels(1.0, f64::INFINITY),
        Effect::ToneCurve(vec![0.0, f64::NAN, 0.5, 0.75, 1.0]),
        Effect::ColorControls { brightness: 0.0, contrast: 1.0, saturation: f64::NAN },
    ] {
        assert!(PLAIN.image(&source.applying(effect), source.extent()).is_none());
    }
}
