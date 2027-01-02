use std::borrow::Cow;

use telegram_headless_pictures::{
    Color, ColorSpace, Effect, Image, Picture, PictureAdjustments, Rect, Renderer, Transform, average_color, convert,
    missing, unbounded,
};

const RED: [u8; 4] = [255, 0, 0, 255];
const GREEN: [u8; 4] = [0, 255, 0, 255];
const BLUE: [u8; 4] = [0, 0, 255, 255];
const YELLOW: [u8; 4] = [255, 255, 0, 255];
const MAGENTA: [u8; 4] = [255, 0, 255, 255];
const CYAN: [u8; 4] = [0, 255, 255, 255];
const STACK: usize = if cfg!(debug_assertions) { 1 << 21 } else { 1 << 19 };
const PLAIN: Renderer = Renderer { output: ColorSpace::Srgb, linear: false };
const LINEAR: Renderer = Renderer { output: ColorSpace::Srgb, linear: true };

fn picture(width: usize, height: usize, pixels: &[[u8; 4]]) -> Picture<'static> {
    let pixels = Cow::Owned(pixels.as_flattened().to_vec());
    Picture::image(Image { width, height, space: ColorSpace::Srgb, pixels })
}

fn asymmetric() -> Picture<'static> {
    picture(2, 3, &[RED, GREEN, BLUE, YELLOW, MAGENTA, CYAN])
}

fn flat(width: usize, height: usize, color: [u8; 4]) -> Picture<'static> {
    picture(width, height, &vec![color; width * height])
}

fn moved(m11: f64, m22: f64, x: f64, y: f64) -> Transform {
    Transform { m11, m12: 0.0, m21: 0.0, m22, x, y }
}

fn turned(width: usize, height: usize, quarters: usize, side: f64) -> Transform {
    let (width, height) = (width as f64, height as f64);
    let (across, up) = if quarters.is_multiple_of(2) { (width, height) } else { (height, width) };
    let (sine, cosine) = (quarters as f64 * std::f64::consts::FRAC_PI_2).sin_cos();
    let (m11, m12, m21, m22) = (side * cosine, sine, -side * sine, cosine);
    let x = across / 2.0 - m11 * width / 2.0 - m21 * height / 2.0;
    let y = up / 2.0 - m12 * width / 2.0 - m22 * height / 2.0;
    Transform { m11, m12, m21, m22, x, y }
}

fn assert_pixels(renderer: Renderer, picture: &Picture<'_>, area: Rect, expected: &[[u8; 4]]) {
    let image = renderer.image(picture, area).unwrap();
    assert_eq!((image.width as f64, image.height as f64), (area.width, area.height));
    assert_eq!(image.pixels.as_chunks::<4>().0, expected);
}

fn is_drawn(picture: &Picture<'_>) -> bool {
    LINEAR.image(picture, Rect::new(0.0, 0.0, 2.0, 2.0)).is_some()
}

#[test]
fn an_opaque_crop_covers_an_unavailable_background_in_both_renderers() {
    let background = picture(1, 1, &[]);
    let crop = Rect::new(1.0, 0.0, 1.0, 2.0);
    let front = asymmetric().cropped(crop).transformed(moved(1.0, 1.0, -3.0, 4.0));
    let area = front.extent();
    let layers = front.composited(&background);
    for renderer in [LINEAR, PLAIN] {
        assert_pixels(renderer, &layers, area, &[YELLOW, CYAN]);
        assert_pixels(renderer, &layers.cropped(area), Rect::new(-2.0, 4.0, 1.0, 1.0), &[CYAN]);
        assert!(renderer.image(&layers, Rect::new(-3.0, 4.0, 2.0, 2.0)).is_none());
    }
}

#[test]
fn copying_requires_an_opaque_source_in_the_output_space() {
    let background = picture(1, 1, &[]);
    let area = Rect::new(0.0, 0.0, 1.0, 1.0);
    for source in [picture(2, 1, &[RED, [0; 4]]), picture(2, 1, &[RED]), picture(1, 1, &[RED, BLUE])] {
        assert!(LINEAR.image(&source.composited(&background), area).is_none());
    }
    let p3 = Renderer { output: ColorSpace::DisplayP3, linear: true };
    assert!(p3.image(&asymmetric().composited(&background), area).is_none());
}

#[test]
fn scaling_fractional_translation_and_color_edits_require_drawing() {
    let source = asymmetric();
    let background = picture(1, 1, &[]);
    for front in [
        source.resized(4.0, 6.0),
        source.transformed(moved(2.0, 2.0, 0.0, 0.0)),
        source.transformed(moved(1.0, 1.0, 0.5, 0.0)),
        source.transformed(moved(1.0, 1.0, 1e9, 0.0)),
        source.applying(Effect::ColorControls { brightness: 0.1, contrast: 1.0, saturation: 1.0 }),
    ] {
        let area = Rect::new(front.extent().x.ceil(), 0.0, 1.0, 1.0);
        assert!(LINEAR.image(&front.composited(&background), area).is_none());
    }
}

#[test]
fn colors_keep_transparent_p3_channels() {
    let color = Color { space: ColorSpace::DisplayP3, components: [0.65, 0.45, 0.25, 0.0] };
    let rgb = color.converted_to_srgb().unwrap();
    assert_eq!(rgb.space, ColorSpace::Srgb);
    for (part, expected) in rgb.components.into_iter().zip([0.685172, 0.438972, 0.205964, 0.0]) {
        assert!((part - expected).abs() < 0.000001);
    }
    assert_eq!(rgb.converted_to_srgb(), Some(rgb));
    assert_eq!(Color { components: [f64::NAN, 0.0, 0.0, 1.0], ..color }.converted_to_srgb(), None);
    assert_eq!(Color { space: ColorSpace::Other(7), ..color }.converted_to_srgb(), None);
}

#[test]
fn a_full_size_bitmap_draw_preserves_valid_pixels_and_checks_the_input_length() {
    let stored = [[0, 0, 0, 0], [1, 38, 17, 41], [99, 80, 31, 255]];
    let source = picture(3, 1, &stored);
    assert_pixels(PLAIN, &source, source.extent(), &stored);
    assert_pixels(PLAIN, &source, Rect::new(1.0, 0.0, 1.0, 1.0), &stored[1..2]);
    let short = picture(3, 1, &stored[..2]);
    assert!(PLAIN.image(&short, short.extent()).is_none());
    let long = picture(2, 1, &stored);
    assert!(PLAIN.image(&long, long.extent()).is_none());
}

#[test]
fn pictures_keep_their_geometry() {
    let picture = flat(4, 2, RED);
    assert_eq!(picture.extent(), Rect::new(0.0, 0.0, 4.0, 2.0));
    assert_eq!(picture.transformed(moved(-2.0, 3.0, 0.0, 0.0)).extent(), Rect::new(-8.0, 0.0, 8.0, 6.0));
    assert_eq!(picture.transformed(moved(0.0, 3.0, 0.0, 0.0)).extent(), missing());
    assert_eq!(picture.cropped(Rect::new(1.0, 1.0, 9.0, 9.0)).extent(), Rect::new(1.0, 1.0, 3.0, 1.0));
    assert_eq!(picture.resized(9.0, 5.0).extent(), Rect::new(0.0, 0.0, 9.0, 5.0));
    let color = Picture::color(Color { space: ColorSpace::Srgb, components: [0.0, 0.0, 0.0, 1.0] });
    assert_eq!(color.extent(), unbounded());
    assert_eq!(color.cropped(picture.extent()).composited(&picture).extent(), picture.extent());
}

#[test]
fn almost_singular_transforms_match_foundations_inversion_limit() {
    let picture = flat(2, 2, RED);
    let limit = 2.22045e-16_f64;
    for sign in [-1.0, 1.0] {
        for scale in [1e-300, limit] {
            let collapsed = picture.transformed(moved(1.0, sign * scale, 0.0, 0.0));
            assert_eq!(collapsed.extent(), missing());
            assert!(!is_drawn(&collapsed));
        }
        let narrow = picture.transformed(moved(1.0, sign * limit.next_up(), 0.0, 0.0));
        assert_ne!(narrow.extent(), missing());
        assert!(is_drawn(&narrow));
    }
}

#[test]
fn rows_start_at_the_top_and_coordinates_at_the_bottom() {
    let picture = asymmetric();
    for renderer in [PLAIN, LINEAR] {
        assert_pixels(renderer, &picture, picture.extent(), &[RED, GREEN, BLUE, YELLOW, MAGENTA, CYAN]);
    }
    let reflected = picture.transformed(moved(1.0, 1.0, 5.0, -4.0)).transformed(moved(-1.0, 1.0, 0.0, 0.0));
    assert_eq!(reflected.extent(), Rect::new(-7.0, -4.0, 2.0, 3.0));
    assert_pixels(PLAIN, &reflected, reflected.extent(), &[GREEN, RED, YELLOW, BLUE, CYAN, MAGENTA]);
    let cropped = reflected.cropped(Rect::new(-8.0, -4.0, 2.0, 2.0));
    assert_eq!(cropped.extent(), Rect::new(-7.0, -4.0, 1.0, 2.0));
    assert_pixels(PLAIN, &cropped, cropped.extent(), &[YELLOW, CYAN]);
    let right = Rect::new(40.0, 0.0, 2.0, 3.0);
    let far = picture.transformed(moved(1.0, 1.0, 40.0, 0.0)).cropped(right);
    assert_pixels(PLAIN, &far, right, &[RED, GREEN, BLUE, YELLOW, MAGENTA, CYAN]);
    let turned = picture.transformed(Transform { m11: 0.0, m12: 1.0, m21: -1.0, m22: 0.0, x: 0.0, y: 0.0 });
    assert_eq!(turned.extent(), Rect::new(-3.0, 0.0, 3.0, 2.0));
    assert_pixels(PLAIN, &turned, turned.extent(), &[GREEN, YELLOW, CYAN, RED, BLUE, MAGENTA]);
}

#[test]
fn frames_turned_by_quarters_keep_whole_sides() {
    for (width, height) in [(1920, 1080), (1080, 1920), (1279, 717), (2, 3)] {
        for quarters in 0..4 {
            let (across, up) = if quarters % 2 == 0 { (width, height) } else { (height, width) };
            for side in [1.0, -1.0] {
                let frame = picture(width, height, &[]).transformed(turned(width, height, quarters, side));
                let expected = Rect::new(0.0, 0.0, across as f64, up as f64);
                assert_eq!(frame.extent(), expected, "{width} x {height}, {quarters} quarters, {side}");
            }
        }
    }
}

#[test]
fn turned_and_mirrored_frames_keep_every_pixel() {
    let (width, height) = (150, 70);
    let pixels: Vec<[u8; 4]> =
        (0..width * height).map(|i| [(i * 7) as u8, (i * 13 / 5) as u8, (i / 9) as u8, 255]).collect();
    let frame = picture(width, height, &pixels).applying(Effect::VignetteAndGrain { vignette: 0.6, grain: 0.3 });
    for renderer in [PLAIN, LINEAR] {
        let shown = renderer.image(&frame, frame.extent()).unwrap();
        let mut shown = shown.pixels.as_chunks::<4>().0.to_vec();
        let (mut across, mut up) = (width, height);
        for quarters in 0..4 {
            let whole = Rect::new(0.0, 0.0, across as f64, up as f64);
            let upright = frame.transformed(turned(width, height, quarters, 1.0)).cropped(whole);
            assert_pixels(renderer, &upright, whole, &shown);
            let mirrored = frame.transformed(turned(width, height, quarters, -1.0)).cropped(whole);
            let expected: Vec<_> = shown.chunks(across).flat_map(|row| row.iter().rev().copied()).collect();
            assert_pixels(renderer, &mirrored, whole, &expected);
            let places = (0..across).flat_map(|row| (0..up).map(move |column| (row, column)));
            shown = places.map(|(row, column)| shown[column * across + across - 1 - row]).collect();
            (across, up) = (up, across);
        }
    }
}

#[test]
fn an_adjusted_picture_is_the_same_as_a_whole_and_in_parts() {
    let pixels: Vec<[u8; 4]> = (0..90 * 50_u32)
        .map(|i| {
            let alpha = match i % 90 {
                40 => 120,
                80 => 0,
                _ => 255,
            };
            [(i * 7) as u8, (i / 5) as u8, (i * i / 90) as u8, 255].map(|part| part.min(alpha))
        })
        .collect();
    let values = PictureAdjustments { contrast: 0.3, warmth: -0.4, vignette: 0.6, ..Default::default() };
    for (space, width) in
        [ColorSpace::Srgb, ColorSpace::DisplayP3].into_iter().flat_map(|space| [(space, 35), (space, 80), (space, 90)])
    {
        let source: Vec<_> = pixels.chunks_exact(90).flat_map(|row| &row[..width]).copied().collect();
        let source = Image { width, height: 50, space, pixels: Cow::Borrowed(source.as_flattened()) };
        let black = Picture::color(Color { space, components: [0.0, 0.0, 0.0, 1.0] });
        let renderer = Renderer { output: space, linear: false };
        let frame = Rect::new(0.0, 0.0, width as f64, 50.0);
        let adjusted = Picture::image(source).applying(Effect::Adjustments(values)).cropped(frame);
        let shifted = adjusted.transformed(moved(1.0, 1.0, 4.0, -2.0));
        for (picture, x, y) in [(&adjusted, 0.0, 0.0), (&shifted, 4.0, -2.0), (&shifted.composited(&black), 4.0, -2.0)]
        {
            let part =
                |y, height| renderer.image(picture, Rect::new(x, y, width as f64, height)).unwrap().pixels.into_owned();
            assert_eq!(part(y, 50.0), [part(y + 20.0, 30.0), part(y, 20.0)].concat(), "{space:?} {width}");
        }
    }
}

#[test]
fn enhancement_reads_the_original_sample_across_integer_shifts() {
    let source = picture(2, 1, &[[60, 71, 52, 212], [117, 97, 249, 68]]);
    let shifted = source.transformed(moved(1.0, 1.0, 2.0, -3.0));
    for input in [source, shifted] {
        let enhanced = input.enhancer().unwrap().enhance(&input);
        assert_pixels(LINEAR, &enhanced, input.extent(), &[[37, 69, 8, 212], [68; 4]]);
    }
    assert!(picture(2, 1, &[RED]).enhancer().is_none());
    assert!(picture(2, 1, &[RED, GREEN, BLUE]).enhancer().is_none());
    assert!(picture(1, 1, &[[112, 0, 173, 0]]).enhancer().is_none());
}

#[test]
fn enhancement_renders_samples_that_need_conversion_or_resampling() {
    let pixels = [[60, 71, 52, 212], [117, 97, 249, 68]];
    let source = picture(2, 1, &pixels);
    let shifted = source.transformed(moved(1.0, 1.0, 0.5, 0.0));
    let enhanced = shifted.enhancer().unwrap().enhance(&shifted);
    assert_pixels(LINEAR, &enhanced, Rect::new(0.0, 0.0, 3.0, 1.0), &[[44, 75, 14, 212], [108, 112, 105, 140], [0; 4]]);
    let p3 = Picture::image(Image {
        width: 2,
        height: 1,
        space: ColorSpace::DisplayP3,
        pixels: Cow::Borrowed(pixels.as_flattened()),
    });
    let enhanced = p3.enhancer().unwrap().enhance(&p3);
    assert_pixels(LINEAR, &enhanced, p3.extent(), &[[30, 71, 4, 212], [68; 4]]);
}

#[test]
fn a_resized_flat_picture_stays_flat_on_every_side_of_the_thread_limits() {
    for (width, height) in [(5, 3), (64, 64), (300, 129), (700, 501)] {
        let resized = flat(2, 2, RED).resized(width as f64, height as f64);
        assert_eq!(resized.extent(), Rect::new(0.0, 0.0, width as f64, height as f64));
        assert_pixels(PLAIN, &resized, resized.extent(), &vec![RED; width * height]);
        let smaller = flat(width, height, CYAN).resized(3.0, 2.0);
        assert_pixels(PLAIN, &smaller, smaller.extent(), &[CYAN; 6]);
    }
}

#[test]
fn sides_and_areas_have_a_limit() {
    let color = Picture::color(Color { space: ColorSpace::Srgb, components: [1.0; 4] });
    let size = |width, height| PLAIN.size(&color, Rect::new(0.0, 0.0, width, height));
    assert_eq!(size(16_384.0, 1024.0), Some((16_384, 1024)));
    assert_eq!(size(0.2, 0.2), Some((1, 1)));
    for (width, height) in
        [(16_385.0, 1.0), (16_384.0, 1025.0), (0.0, 5.0), (-3.0, 5.0), (f64::NAN, 5.0), (f64::MAX, 5.0)]
    {
        assert_eq!(size(width, height), None);
    }
    assert_eq!(PLAIN.size(&color, unbounded()), None);
    assert_eq!(PLAIN.size(&color, missing()), None);
}

#[test]
fn depth_work_and_memory_have_a_limit() {
    let mut picture = flat(2, 2, RED);
    for _ in 1..128 {
        picture = picture.applying(Effect::EncodeSrgb);
    }
    assert!(is_drawn(&picture));
    assert!(!is_drawn(&picture.applying(Effect::EncodeSrgb)));
    for _ in 0..200_000 {
        picture = picture.transformed(moved(1.0, 1.0, 1.0, 0.0));
    }
    drop(picture);

    let white: Vec<u8> = [1.0_f32; 64 * 64 * 64 * 4].iter().flat_map(|part| part.to_le_bytes()).collect();
    let cubes = |count: usize| {
        (0..count).fold(flat(2, 2, RED), |picture, _| {
            picture.applying(Effect::ColorCube { data: Cow::Borrowed(&white), dimension: 64 })
        })
    };
    assert!(is_drawn(&cubes(16)));
    assert!(!is_drawn(&cubes(17)));

    let side = 4096;
    let bytes = vec![254; side * side * 4];
    let large = |bytes| Picture::image(Image { width: side, height: side, space: ColorSpace::Srgb, pixels: bytes });
    let [a, b, c] = [(); 3].map(|()| large(Cow::Borrowed(&bytes[..])));
    let three = a.composited(&b).composited(&c);
    assert!(is_drawn(&three.composited(&a)));
    assert!(!is_drawn(&three.composited(&flat(1, 1, RED))));

    let twice = |sigma| flat(1200, 900, RED).applying(Effect::Blur { sigma }).applying(Effect::Blur { sigma });
    assert!(is_drawn(&twice(20.0)));
    assert!(!is_drawn(&twice(128.1)));
}

#[test]
fn the_deepest_pictures_fit_a_small_stack() {
    let base = flat(40, 30, RED);
    let mask = flat(40, 30, [128; 4]);
    let turn = Transform { m11: 0.8, m12: 0.6, m21: -0.6, m22: 0.8, x: 1.0, y: 0.0 };
    let smaller = moved(0.99, 0.99, 0.0, 0.0);
    let steps: [&(dyn Fn(Picture<'static>, usize) -> Picture<'static> + Sync); 8] = [
        &|picture, i| if i < 127 { picture.applying(Effect::EncodeSrgb) } else { picture },
        &|picture, i| if i < 127 { picture.cropped(Rect::new(0.5, 0.5, 90.0, 90.0)) } else { picture },
        &|picture, i| if i < 126 { picture.transformed(if i == 0 { turn } else { smaller }) } else { picture },
        &|picture, i| if i < 127 { picture.resized(40.0 + (i % 2) as f64, 30.0) } else { picture },
        &|picture, i| if i < 63 { picture.composited(&base) } else { picture },
        &|picture, i| if i < 63 { base.composited(&picture) } else { picture },
        &|picture, i| {
            if i < 127 { picture.applying(Effect::VignetteAndGrain { vignette: 0.1, grain: 0.1 }) } else { picture }
        },
        &|picture, i| {
            let (mask, background) = (mask.clone(), base.clone());
            if i < 42 { picture.applying(Effect::Masked { mask, background, by_alpha: true }) } else { picture }
        },
    ];
    for (number, step) in steps.into_iter().enumerate() {
        let picture = (0..127).fold(base.clone(), step);
        let is_drawn = std::thread::scope(|scope| {
            let draw = || LINEAR.image(&picture, Rect::new(1.0, 1.0, 9.0, 9.0)).is_some();
            std::thread::Builder::new().stack_size(STACK).spawn_scoped(scope, draw).unwrap().join().unwrap()
        });
        assert!(is_drawn, "{number}");
    }
}

#[test]
fn pictures_with_a_wrong_size_or_an_unknown_space_are_not_drawn() {
    let image = |width, height, count, space| {
        let pixels = Cow::Owned(vec![9; count]);
        LINEAR.image(&Picture::image(Image { width, height, space, pixels }), Rect::new(0.0, 0.0, 2.0, 2.0))
    };
    assert!(image(2, 2, 16, ColorSpace::Srgb).is_some());
    for (width, height, count) in [(2, 2, 15), (2, 2, 20), (0, 0, 0), (0, 4, 0), (usize::MAX, 2, 16), (1 << 63, 2, 0)] {
        assert_eq!(image(width, height, count, ColorSpace::Srgb), None);
    }
    assert_eq!(image(2, 2, 16, ColorSpace::Other(1)), None);
    let same = Renderer { output: ColorSpace::Other(1), linear: false };
    let pixels = Cow::Owned(vec![9; 16]);
    let other = Picture::image(Image { width: 2, height: 2, space: ColorSpace::Other(1), pixels });
    assert_eq!(*same.image(&other, other.extent()).unwrap().pixels, [9; 16]);
}

#[test]
fn a_buffer_of_another_size_is_refused_before_writing() {
    let picture = asymmetric();
    for size in [0, 23, 25, 48] {
        let mut pixels = vec![7; size];
        assert!(!PLAIN.draw(&picture, picture.extent(), &mut pixels));
        assert!(pixels.iter().all(|byte| *byte == 7));
    }
    assert!(PLAIN.draw(&picture, picture.extent(), &mut [0; 24]));
}

#[test]
fn wide_pictures_over_each_other_are_drawn() {
    let layer = |color| flat(5000, 40, color).resized(4400.0, 30.0);
    let picture = layer(RED).composited(&layer(BLUE)).composited(&layer(GREEN));
    let image = LINEAR.image(&picture, picture.extent()).unwrap();
    assert!(image.pixels.as_chunks::<4>().0.iter().all(|pixel| *pixel == RED));
    let many = (0..11).fold(picture.clone(), |picture, _| layer([255; 4]).composited(&picture));
    let image = LINEAR.image(&many, many.extent()).unwrap();
    assert!(image.pixels.iter().all(|byte| *byte == 255));
}

#[test]
fn converted_pixels_keep_their_alpha() {
    let source: Vec<u8> =
        (0..70_000_u32).flat_map(|i| [i as u8, (i / 3) as u8, (i / 7) as u8, (i / 256) as u8]).collect();
    let mut pixels = source.clone();
    assert!(convert(&mut pixels, ColorSpace::Srgb, ColorSpace::Srgb));
    assert_eq!(pixels, source);
    assert!(convert(&mut pixels, ColorSpace::Srgb, ColorSpace::DisplayP3));
    assert_ne!(pixels, source);
    assert!(pixels.iter().skip(3).step_by(4).eq(source.iter().skip(3).step_by(4)));
    let before = pixels.clone();
    assert!(!convert(&mut pixels, ColorSpace::Srgb, ColorSpace::Other(3)));
    assert!(!convert(&mut pixels[1..], ColorSpace::Srgb, ColorSpace::DisplayP3));
    assert_eq!(pixels, before);
}

#[test]
fn sums_of_separate_batches_round_once_for_the_whole_picture() {
    use telegram_headless_pictures::color_sums;

    let first = [255, 0, 1, 255].repeat(262_144);
    let tail = [255, 200, 0, 85, 255, 255, 255, 0, 2, 2, 2, 1];
    let whole = [first.as_slice(), &tail].concat();
    for from in [ColorSpace::Srgb, ColorSpace::DisplayP3] {
        for to in [ColorSpace::Srgb, ColorSpace::DisplayP3] {
            let a = color_sums(&first, from, to).unwrap();
            let b = color_sums(&tail, from, to).unwrap();
            assert_eq!(color_sums(&whole, from, to), Some(std::array::from_fn(|i| a[i] + b[i])));
            let mut pixels = whole.clone();
            assert!(convert(&mut pixels, from, to));
            let count = pixels.len() / 4;
            let average = average_color(&whole, from, to).unwrap();
            for i in 0..3 {
                let sum = pixels.chunks_exact(4).map(|p| usize::from(p[i].min(p[3]))).sum::<usize>();
                assert_eq!(a[i] + b[i], sum);
                assert_eq!(average.components[i], ((sum + count / 2) / count) as f64 / 255.);
            }
        }
    }
}

#[test]
fn repeated_colors_use_the_whole_rgba_pixel_in_both_directions() {
    let source =
        [[0, 0, 0, 0], [255, 0, 8, 0], [1, 0, 1, 1], [92, 40, 17, 127], [92, 40, 17, 255], [255, 255, 255, 255]];
    let runs =
        |pixels: &[[u8; 4]]| pixels.iter().flat_map(|pixel| std::iter::repeat_n(*pixel, 23_001)).collect::<Vec<_>>();
    for (from, to) in [(ColorSpace::Srgb, ColorSpace::DisplayP3), (ColorSpace::DisplayP3, ColorSpace::Srgb)] {
        let mut single = source;
        assert!(convert(single.as_flattened_mut(), from, to));
        let mut repeated = runs(&source);
        assert_eq!(average_color(repeated.as_flattened(), from, to), average_color(single.as_flattened(), to, to));
        assert!(convert(repeated.as_flattened_mut(), from, to));
        assert_eq!(repeated, runs(&single));
    }
}

#[test]
fn a_mirrored_part_of_a_picture_is_blurred_in_its_exact_place() {
    let pixels: Vec<[u8; 4]> =
        (0..64 * 48_u32).map(|i| [(i.wrapping_mul(2654435761) >> 24) as u8, i as u8, (i / 9) as u8, 255]).collect();
    let by_rows = picture(64, 48, &pixels);
    let by_places = by_rows.transformed(moved(1.0, 1.0, 0.25, 0.25)).transformed(moved(1.0, 1.0, -0.25, -0.25));
    for turn in [moved(-1.0, 1.0, 64.0, 0.0), moved(1.0, -1.0, 0.0, 48.0), moved(-1.0, -1.0, 64.0, 48.0)] {
        let [rows, places] = [&by_rows, &by_places].map(|frame| {
            let part = frame.cropped(Rect::new(0.0, 0.5, 40.0, 30.0)).transformed(turn);
            let blurred = part.applying(Effect::Blur { sigma: 1.0 });
            PLAIN.image(&blurred, Rect::new(0.0, 0.0, 64.0, 48.0)).unwrap().pixels.into_owned()
        });
        let largest = rows.iter().zip(&places).map(|(a, b)| a.abs_diff(*b)).max();
        assert!(largest <= Some(1), "{turn:?}: {largest:?}");
    }
}
