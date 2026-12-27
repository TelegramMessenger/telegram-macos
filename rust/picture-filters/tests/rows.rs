#![forbid(unsafe_code)]

use telegram_picture_filters::*;

struct Dice(u64);

impl Dice {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0 >> 16
    }

    fn part(&mut self) -> f32 {
        const RARE: [f32; 8] = [0.0, -0.0, 1.0, -0.4, 1.7, 65504.0, f32::NAN, f32::INFINITY];
        let value = self.next();
        if value.is_multiple_of(9) { RARE[(value >> 8) as usize % 8] } else { (value >> 8 & 0xffff) as f32 / 65535.0 }
    }
}

type Pixel<'a> = Box<dyn FnMut(Ink, f64, f64) -> Ink + 'a>;
type Row<'a> = Box<dyn FnMut(&mut [Ink], f64, f64) + 'a>;
type Bytes<'a> = Box<dyn Fn(&mut [u8], usize, usize, usize) -> bool + 'a>;

fn cube(dimension: usize) -> ColorCube {
    let mut dice = Dice(77);
    let mut data = Vec::new();
    for _ in 0..dimension.pow(3) {
        let alpha = if dice.next().is_multiple_of(3) { 0.5 } else { 1.0 };
        for part in [dice.next() % 256, dice.next() % 256, dice.next() % 256, 255] {
            data.extend_from_slice(&(part as f32 / 255.0 * alpha).to_le_bytes());
        }
    }
    ColorCube::new(&data, dimension).unwrap()
}

fn adjustments() -> Vec<PictureAdjustments> {
    let colors =
        PictureAdjustments { shadows_color: [0.2, 0.6, 0.8], highlights_color: [0.9, 0.5, 0.3], ..Default::default() };
    vec![
        PictureAdjustments { shadows: 0.4, highlights: -0.3, ..colors },
        PictureAdjustments { contrast: -0.5, fade: 0.4, ..colors },
        PictureAdjustments { saturation: 0.7, shadows_tint: 0.5, highlights_tint: -0.5, ..colors },
        PictureAdjustments { exposure: -0.6, warmth: 0.8, ..colors },
        PictureAdjustments { shadows: -0.4, exposure: 0.3, warmth: -0.5, vignette: 0.7, ..colors },
    ]
}

fn check(name: &str, extent: Rect, mut pixel: Pixel, mut row: Row, bytes: Bytes) {
    let mut dice = Dice(41);
    for width in (0..20).chain([71]) {
        let source: Vec<Ink> = (0..width).map(|_| [dice.part(), dice.part(), dice.part(), dice.part()]).collect();
        let (first, y) = (extent.x - 2.0, extent.y + 1.5);
        let mut line = source.clone();
        row(&mut line, first, y);
        for (index, (ink, changed)) in source.iter().zip(&line).enumerate() {
            let expected = pixel(*ink, first + index as f64 + 0.5, y);
            let is_same =
                expected.iter().zip(changed).all(|(a, b)| a.to_bits() == b.to_bits() || a.is_nan() && b.is_nan());
            assert!(is_same, "{name}, row of {width}, pixel {index} {ink:?}: {changed:?} instead of {expected:?}");
        }
        if width == 0 {
            continue;
        }
        let (height, row_bytes) = (3, width * 4 + 3);
        let before: Vec<u8> = (0..height * row_bytes)
            .map(|index| if index % row_bytes % 4 == 3 && width % 2 == 0 { 255 } else { dice.next() as u8 })
            .collect();
        let mut after = before.clone();
        assert!(bytes(&mut after, width, height, row_bytes));
        for line in 0..height {
            for column in 0..width {
                let at = line * row_bytes + column * 4;
                let [r, g, b, a] = before[at..at + 4].try_into().unwrap();
                let (x, y) = (extent.x + column as f64 + 0.5, extent.y + height as f64 - line as f64 - 0.5);
                let ink = pixel(rgba_to_ink(r, g, b, a), x, y);
                let expected = if a == 0 { [0; 4] } else { ink_to_rgba(ink) };
                assert_eq!(after[at..at + 4], expected, "{name}, {width} wide, column {column}, line {line}");
            }
            let gap = line * row_bytes + width * 4..(line + 1) * row_bytes;
            assert_eq!(after[gap.clone()], before[gap]);
        }
    }
}

fn clear_or(ink: Ink, change: impl FnOnce(Ink) -> Ink) -> Ink {
    let alpha = ink[3];
    if alpha > 0.0 {
        change([ink[0] / alpha, ink[1] / alpha, ink[2] / alpha, 1.0]).map(|part| part * alpha)
    } else {
        [0.0; 4]
    }
}

#[test]
fn rows_and_bytes_equal_single_pixels() {
    let extent = Rect::new(-3.5, 2.25, 40.0, 12.0);
    for values in adjustments() {
        let filter = AdjustmentFilter::new(extent, values).unwrap();
        check(
            "adjustments",
            extent,
            Box::new(|ink, x, y| filter.apply(ink, x, y)),
            Box::new(|line, first, y| filter.apply_row(line, first, y)),
            Box::new(|pixels, width, height, row_bytes| filter.apply_rgba(pixels, width, height, row_bytes)),
        );
    }
    for (vignette, grain) in [(0.8, 0.0), (0.0, 0.9), (-0.6, 0.5)] {
        let filter = VignetteAndGrain::new(extent, vignette, grain).unwrap();
        let (mut single, mut rows) = (filter.clone(), filter.clone());
        check(
            "vignette and grain",
            extent,
            Box::new(|ink, x, y| single.apply(ink, x, y)),
            Box::new(|line, first, y| rows.apply_row(line, first, y)),
            Box::new(|pixels, width, height, row_bytes| filter.apply_rgba(pixels, width, height, row_bytes)),
        );
    }
    for linear in [false, true] {
        for shadows in [-0.7, 0.6] {
            let filter = HighlightsAndShadows::new(0.4, shadows).unwrap();
            check(
                "highlights and shadows",
                extent,
                Box::new(|ink, _, _| clear_or(ink, |color| filter.apply(color, linear))),
                Box::new(|line, _, _| filter.apply_row(line, linear)),
                Box::new(|pixels, width, height, row_bytes| {
                    filter.apply_rgba(pixels, width, height, row_bytes, linear)
                }),
            );
        }
        let filter = WhiteBalance::new(6500.0, 3800.0).unwrap();
        check(
            "white balance",
            extent,
            Box::new(|ink, _, _| clear_or(ink, |color| filter.apply(color, linear))),
            Box::new(|line, _, _| filter.apply_row(line, linear)),
            Box::new(|pixels, width, height, row_bytes| filter.apply_rgba(pixels, width, height, row_bytes, linear)),
        );
    }
    let filter = cube(9);
    check(
        "colour cube",
        extent,
        Box::new(|ink, _, _| clear_or(ink, |color| filter.lookup(color))),
        Box::new(|line, _, _| filter.apply_row(line)),
        Box::new(|pixels, width, height, row_bytes| filter.apply_rgba(pixels, width, height, row_bytes)),
    );
    let sample: Vec<u8> =
        (0..64 * 64 * 4).map(|at| if at % 4 == 3 { 255 } else { 30 + (at * 7 % 180) as u8 }).collect();
    let filter = Enhancement::new(&sample, 64, 64, srgb_encode, srgb_decode).unwrap();
    check(
        "enhancement",
        extent,
        Box::new(|ink, _, _| clear_or(ink, |color| filter.apply(color))),
        Box::new(|line, _, _| filter.apply_row(line)),
        Box::new(|pixels, width, height, row_bytes| filter.apply_rgba(pixels, width, height, row_bytes)),
    );
}
