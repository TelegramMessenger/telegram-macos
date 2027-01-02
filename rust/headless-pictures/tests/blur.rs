mod canvas;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{ColorSpace, Effect, Picture, Rect};

fn picture(width: usize, height: usize, pixels: &[u8]) -> Picture<'static> {
    image(width, height, ColorSpace::Srgb, pixels.to_vec())
}

fn blurred(picture: &Picture<'static>, sigma: f64) -> Picture<'static> {
    picture.applying(Effect::Blur { sigma })
}

fn gaussian(index: usize, bytes: &[u8], width: i64, height: i64, sigma: f64) -> f64 {
    let (column, row, channel) = (index as i64 / 4 % width, index as i64 / 4 / width, index % 4);
    let radius = (3.0 * sigma).ceil() as i64;
    let (mut weighted, mut total) = (0.0, 0.0);
    for dy in -radius..=radius {
        let y = (row + dy).clamp(0, height - 1);
        for dx in -radius..=radius {
            let x = (column + dx).clamp(0, width - 1);
            let weight = (-((dx * dx + dy * dy) as f64) / (2.0 * sigma * sigma)).exp();
            weighted += f64::from(bytes[(y * width + x) as usize * 4 + channel]) * weight;
            total += weight;
        }
    }
    weighted / total
}

fn near(byte: u8, expected: f64, label: usize) {
    assert!((f64::from(byte) - expected.round()).abs() <= 1.0, "{label}: {byte}, expected {expected}");
}

#[test]
fn blur_keeps_extent_and_flat_color_at_every_edge() {
    let bounds = Rect::new(0.0, 0.0, 8.0, 4.0);
    let result = blurred(&Picture::color(color(1.0, 0.0, 0.0, 1.0)).cropped(bounds), 3.0);
    assert_eq!(result.extent(), bounds);
    assert_eq!(bytes(PLAIN, &result, bounds), [255, 0, 0, 255].repeat(32));
}

#[test]
fn blur_matches_direct_gaussian_on_translated_bitmap() {
    let pixels = [255, 0, 12, 255, 2, 30, 190, 255, 0, 0, 0, 0, 4, 90, 37, 128, 9, 36, 12, 48, 150, 180, 51, 255];
    let result = blurred(&picture(3, 2, &pixels).transformed(moved(-4.0, 7.0)), 0.85);
    let bounds = Rect::new(-4.0, 7.0, 3.0, 2.0);
    assert_eq!(result.extent(), bounds);
    for (index, byte) in bytes(PLAIN, &result, bounds).into_iter().enumerate() {
        near(byte, gaussian(index, &pixels, 3, 2, 0.85), index);
    }
}

#[test]
fn color_managed_blur_averages_premultiplied_linear_light() {
    let pixels = [0, 0, 0, 255, 128, 128, 128, 128];
    let source = picture(2, 1, &pixels);
    let actual = bytes(LINEAR, &blurred(&source, 1.0), source.extent());
    for offset in [0, 4] {
        let [light, alpha] = [offset, offset + 3].map(|index| gaussian(index, &pixels, 2, 1, 1.0));
        let encoded = 1.055 * (light / alpha).powf(1.0 / 2.4) - 0.055;
        for channel in 0..3 {
            near(actual[offset + channel], encoded * alpha, offset + channel);
        }
        near(actual[offset + 3], alpha, offset + 3);
    }
}

#[test]
fn blur_preserves_interior_after_half_pixel_translation_and_back() {
    let pair = [0, 0, 0, 255, 255, 255, 255, 255];
    let source = picture(8, 1, &pair.repeat(4));
    let interior = Rect::new(2.0, 0.0, 4.0, 1.0);
    let translated = blurred(&source.transformed(moved(0.5, 0.0)), 0.1).transformed(moved(-0.5, 0.0));
    assert_eq!(bytes(PLAIN, &blurred(&source, 0.1), interior), pair.repeat(2));
    assert_eq!(bytes(PLAIN, &translated, interior), pair.repeat(2));
}

#[test]
fn story_linear_focus_blurs_both_sides_and_feathers_the_transition() {
    let (width, height) = (54, 9);
    let grays = [0_u8, 255, 0, 240, 32, 215, 30, 190, 65];
    let pixels: Vec<u8> = grays.iter().flat_map(|&gray| [gray, gray, gray, 255].repeat(width)).collect();
    let source = picture(width, height, &pixels);
    let bounds = source.extent();
    let (middle_x, middle_y) = (width as f64 / 2.0, height as f64 / 2.0);
    let [below, above] = [-1.0, 1.0].map(|sign| {
        let colors = [color(0.0, 0.0, 0.0, 1.0), color(1.0, 1.0, 1.0, 1.0)];
        Picture::linear_gradient(colors, (middle_x, middle_y + sign * 0.5), (middle_x, middle_y + sign * 3.5))
    });
    let mask =
        below.applying(Effect::Maximum(above)).cropped(bounds).applying(Effect::Polynomial([0.0, 0.0, 3.0, -2.0]));
    let sigma = 20.0 * bounds.width / 1080.0;
    let result =
        blurred(&source, sigma).applying(Effect::Masked { mask, background: source, by_alpha: false }).cropped(bounds);
    assert_eq!(result.extent(), bounds);
    let actual = bytes(PLAIN, &result, bounds);
    for (row, &gray) in grays.iter().enumerate() {
        let offset = row * width * 4;
        let part = ((row.abs_diff(height / 2) as f64 - 0.5) / 3.0).clamp(0.0, 1.0);
        let feather = part * part * (3.0 - 2.0 * part);
        let (sharp, soft) = (f64::from(gray), gaussian(offset, &pixels, width as i64, height as i64, sigma));
        for channel in 0..3 {
            near(actual[offset + channel], sharp + (soft - sharp) * feather, row);
        }
        assert_eq!(actual[offset + 3], 255);
    }
}

#[test]
fn zero_sigma_keeps_original_pixels() {
    let pixels = [193, 91, 2, 200, 21, 65, 34, 128];
    let source = picture(2, 1, &pixels);
    let result = blurred(&source, 0.0);
    assert_eq!(result.extent(), source.extent());
    assert_eq!(bytes(PLAIN, &result, source.extent()), pixels);
}

#[test]
fn wide_blur_keeps_clamped_borders_and_matches_the_full_resolution_profile() {
    let samples: Vec<u8> =
        (0..391).map(|x| if x == 0 || (87..194).contains(&x) || x == 390 { 255 } else { 0 }).collect();
    let pixels: Vec<u8> = samples.iter().flat_map(|&gray| [gray, gray, gray, 255]).collect();
    let source = picture(391, 1, &pixels);
    let actual = bytes(PLAIN, &blurred(&source, 83.0), source.extent());
    let weights: Vec<f64> = (-249..=249).map(|dx| (-0.5 * (f64::from(dx) / 83.0).powi(2)).exp()).collect();
    let total: f64 = weights.iter().sum();
    for x in (0..391).step_by(13) {
        let value: f64 = weights
            .iter()
            .zip(x - 249..)
            .map(|(weight, at)| weight * f64::from(samples[at.clamp(0, 390) as usize]))
            .sum();
        near(actual[4 * x as usize], value / total, x as usize);
        assert_eq!(actual[4 * x as usize + 3], 255);
    }
}

#[test]
fn blur_rejects_invalid_sigma_and_unbounded_extent() {
    let bounds = Rect::new(0.0, 0.0, 2.0, 3.0);
    let solid = Picture::color(color(1.0, 0.0, 0.0, 1.0));
    for sigma in [-1.0, f64::NAN, f64::INFINITY, f64::MAX] {
        assert!(PLAIN.image(&blurred(&solid.cropped(bounds), sigma), bounds).is_none(), "{sigma}");
    }
    assert!(PLAIN.image(&blurred(&solid, 1.0), bounds).is_none());
}
