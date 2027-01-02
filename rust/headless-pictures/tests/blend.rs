mod canvas;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{Color, ColorSpace, Effect, Picture, Rect, Renderer, Transform, missing, unbounded};

fn solid(red: f64, green: f64, blue: f64, alpha: f64) -> Picture<'static> {
    Picture::color(color(red, green, blue, alpha))
}

fn red() -> Picture<'static> {
    solid(1.0, 0.0, 0.0, 1.0)
}

fn blue() -> Picture<'static> {
    solid(0.0, 0.0, 1.0, 1.0)
}

fn black() -> Picture<'static> {
    solid(0.0, 0.0, 0.0, 1.0)
}

fn white() -> Color {
    color(1.0, 1.0, 1.0, 1.0)
}

fn masked(mask: Picture<'static>, background: Picture<'static>, by_alpha: bool) -> Effect<'static> {
    Effect::Masked { mask, background, by_alpha }
}

fn one(renderer: Renderer, picture: &Picture<'_>) -> Vec<u8> {
    bytes(renderer, picture, Rect::new(0.0, 0.0, 1.0, 1.0))
}

fn pixel(bytes: &[u8], width: usize, column: usize, row: usize) -> [u8; 4] {
    bytes.as_chunks::<4>().0[row * width + column]
}

#[test]
fn a_photo_over_a_vertical_gradient_uses_a_rounded_mask() {
    let bounds = Rect::new(0.0, 0.0, 10.0, 10.0);
    let colors = [color(1.0, 0.0, 0.0, 1.0), color(0.0, 0.0, 1.0, 1.0)];
    let background = Picture::linear_gradient(colors, (0.0, 0.0), (0.0, 10.0)).cropped(bounds);
    let photo = image(8, 8, ColorSpace::Srgb, [0, 255, 0, 255].repeat(64)).transformed(moved(1.0, 1.0));
    let mask = Picture::rounded_rect(Rect::new(1.0, 1.0, 8.0, 8.0), 4.0, white());
    let result = bytes(PLAIN, &photo.applying(masked(mask, background, true)).cropped(bounds), bounds);
    assert_eq!(pixel(&result, 10, 0, 0), [13, 0, 242, 255]);
    assert_eq!(pixel(&result, 10, 0, 9), [242, 0, 13, 255]);
    assert_eq!(pixel(&result, 10, 1, 1), [38, 0, 217, 255]);
    assert_eq!(pixel(&result, 10, 5, 5), [0, 255, 0, 255]);
}

#[test]
fn an_opaque_black_mask_distinguishes_alpha_from_luminance() {
    assert_eq!(one(PLAIN, &red().applying(masked(black(), blue(), true))), [255, 0, 0, 255]);
    assert_eq!(one(PLAIN, &red().applying(masked(black(), blue(), false))), [0, 0, 255, 255]);
}

#[test]
fn source_over_produces_premultiplied_rgba() {
    let blend = solid(1.0, 0.0, 0.0, 0.2).composited(&solid(0.0, 0.0, 1.0, 2.0 / 3.0));
    assert_eq!(one(PLAIN, &blend), [51, 0, 136, 187]);
}

#[test]
fn a_radial_gradient_interpolates_between_its_radii() {
    let gradient = Picture::radial_gradient([white(), color(0.0, 0.0, 0.0, 1.0)], (3.5, 2.5), (1.0, 4.0));
    let result = bytes(PLAIN, &gradient, Rect::new(0.0, 0.0, 8.0, 6.0));
    for (column, gray) in [(3, 255), (1, 170), (5, 170), (7, 0)] {
        assert_eq!(pixel(&result, 8, column, 3), [gray, gray, gray, 255]);
    }
}

#[test]
fn dissolve_and_linear_light_change_the_middle_gray() {
    let blend = black().applying(Effect::Dissolve { target: Picture::color(white()), amount: 0.5 });
    assert_eq!(one(PLAIN, &blend), [128, 128, 128, 255]);
    assert_eq!(one(LINEAR, &blend), [188, 188, 188, 255]);
    assert_eq!(one(PLAIN, &red().applying(Effect::Maximum(blue()))), [255, 0, 255, 255]);
}

#[test]
fn a_matching_renderer_preserves_the_space() {
    let picture = image(1, 1, ColorSpace::DisplayP3, vec![51, 0, 136, 187]);
    for linear in [false, true] {
        let output = Renderer { output: ColorSpace::DisplayP3, linear }.image(&picture, picture.extent()).unwrap();
        assert_eq!((output.space, &output.pixels[..]), (ColorSpace::DisplayP3, &[51, 0, 136, 187][..]));
    }
    assert_eq!(one(LINEAR, &picture), [56, 0, 142, 187]);
}

#[test]
fn a_matching_p3_photo_accepts_the_standard_white_mask() {
    let photo = image(1, 1, ColorSpace::DisplayP3, vec![86, 122, 151, 192]);
    let mask = Picture::rounded_rect(photo.extent(), 0.0, white());
    let layer = photo.applying(masked(mask, red(), true));
    for linear in [false, true] {
        let renderer = Renderer { output: ColorSpace::DisplayP3, linear };
        assert_eq!(one(renderer, &layer), [86, 122, 151, 192]);
        assert_eq!(one(renderer, &red()), [234, 51, 35, 255]);
    }
}

#[test]
fn linear_blending_keeps_wide_gamut_until_the_output() {
    let foreground = Picture::color(Color { space: ColorSpace::DisplayP3, components: [1.0, 0.0, 0.0, 0.5] });
    assert_eq!(one(LINEAR, &foreground.composited(&solid(0.5, 0.5, 0.5, 1.0))), [221, 83, 88, 255]);
    assert_eq!(one(LINEAR, &foreground), [128, 0, 0, 128]);
}

#[test]
fn a_fractional_mask_keeps_the_opaque_background_outside_the_crop() {
    let (frame, bounds) = (Rect::new(1.75, 1.0, 4.0, 5.0), Rect::new(0.0, 0.0, 8.0, 7.0));
    let mask = Picture::rounded_rect(frame, 2.0, white());
    let overlay = red().cropped(frame).applying(masked(mask, blue(), true));
    let result = bytes(PLAIN, &overlay.cropped(bounds), bounds);
    assert_eq!(pixel(&result, 8, 1, 3), [0, 0, 255, 255]);
    assert_eq!(pixel(&result, 8, 3, 3), [255, 0, 0, 255]);
    assert!(result.as_chunks::<4>().0.iter().all(|pixel| pixel[3] == 255));
}

#[test]
fn no_partial_image_for_unavailable_inputs_or_excessive_work() {
    let bounds = Rect::new(0.0, 0.0, 4.0, 4.0);
    for bad in [missing(), unbounded(), Rect::new(0.0, 0.0, 0.0, 0.0), Rect::new(0.0, 0.0, 8192.0, 8192.0)] {
        assert!(PLAIN.image(&red(), bad).is_none(), "{bad:?}");
    }
    let flat = Transform { m11: 0.0, m12: 0.0, m21: 0.0, m22: 0.0, x: 0.0, y: 0.0 };
    for bad in [
        image(isize::MAX as usize, 3, ColorSpace::Srgb, Vec::new()),
        solid(f64::NAN, 0.0, 1.0, 1.0),
        red().transformed(flat),
        red().applying(Effect::Temperature { neutral: 0.0, target: 4500.0 }),
        (0..80).fold(red(), |many, _| many.composited(&many)),
    ] {
        assert!(PLAIN.image(&bad, bounds).is_none());
    }
}
