use telegram_gift_background::{Background, COLOR_STOPS, Ellipse, Glyph, Gradient, Pattern, Rect};

const MAX_SIDE: f64 = 4096.0;
const MAX_PIXELS: f64 = 8_388_608.0;
const MAX_FRAMES: usize = 64;
const MAX_GLYPH: usize = 512;

struct Numbers<'a>(&'a [[u8; 8]]);

fn rect([x, y, width, height]: [f64; 4]) -> Rect {
    Rect {
        x,
        y,
        width,
        height,
    }
}

impl Numbers<'_> {
    fn take<const N: usize>(&mut self) -> Option<[f64; N]> {
        let (first, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(first.map(f64::from_le_bytes))
    }

    fn ellipse_and_clip(&mut self) -> Option<(Ellipse, Rect)> {
        let ([x, y, across, down], clip) = (self.take()?, self.take()?);
        let (center, radii) = ([x, y], [across, down]);
        Some((Ellipse { center, radii }, rect(clip)))
    }

    fn colors(&mut self) -> Option<[[f64; 3]; COLOR_STOPS]> {
        let mut colors = [[0.0; 3]; COLOR_STOPS];
        for color in &mut colors {
            *color = self.take()?;
        }
        Some(colors)
    }

    fn frames(&mut self) -> Option<Vec<Rect>> {
        if self.0.len() > MAX_FRAMES * 4 {
            return None;
        }
        let mut frames = Vec::with_capacity(self.0.len() / 4);
        while let Some(frame) = self.take() {
            frames.push(rect(frame));
        }
        Some(frames)
    }
}

fn fits(width: f64, height: f64) -> bool {
    let (width, height) = (width.ceil(), height.ceil());
    width <= MAX_SIDE && height <= MAX_SIDE && width * height <= MAX_PIXELS
}

fn draw(size: u64, input: &[u8], bgra: &mut [u8]) -> Option<()> {
    let (glyph_width, glyph_height) = ((size >> 32) as usize, size as u32 as usize);
    if glyph_width.max(glyph_height) > MAX_GLYPH {
        return None;
    }
    let numbers = input.len().checked_sub(glyph_width * glyph_height)?;
    let (numbers, alpha) = input.split_at(numbers);
    let (numbers, []) = numbers.as_chunks() else {
        return None;
    };
    let mut numbers = Numbers(numbers);
    let [width, height, scale, corner_radius, fill, gradient, pattern] = numbers.take()?;
    if !fits(width * scale, height * scale) {
        return None;
    }
    let mut background = Background {
        width,
        height,
        scale,
        corner_radius,
        fill: None,
        gradient: None,
        pattern: None,
    };
    if fill == 1.0 {
        background.fill = Some(numbers.take()?);
    }
    if gradient == 1.0 {
        let ((ellipse, clip), colors) = (numbers.ellipse_and_clip()?, numbers.colors()?);
        background.gradient = Some(Gradient {
            ellipse,
            clip,
            colors,
        });
    }
    let frames;
    if pattern == 1.0 {
        let (ellipse, clip) = numbers.ellipse_and_clip()?;
        let (color, [color_alpha, glyph_alpha]) = (numbers.take()?, numbers.take()?);
        frames = numbers.frames()?;
        background.pattern = Some(Pattern {
            ellipse,
            clip,
            color,
            color_alpha,
            glyph: Glyph {
                width: glyph_width,
                height: glyph_height,
                alpha,
            },
            glyph_alpha,
            frames: &frames,
        });
    }
    numbers.0.is_empty().then(|| background.render_into(bgra))?
}

loom_bridge::border! {
    fill telegram_gift_background = |size, input, bgra| draw(size, input, bgra).is_some();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packed(numbers: &[f64], alpha: usize) -> Vec<u8> {
        let mut input: Vec<u8> = numbers
            .iter()
            .flat_map(|number| number.to_le_bytes())
            .collect();
        input.resize(input.len() + alpha, 255);
        input
    }

    fn white(width: f64, height: f64, scale: f64, length: usize) -> bool {
        let numbers = [width, height, scale, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 1.0];
        draw(0, &packed(&numbers, 0), &mut vec![0; length]).is_some()
    }

    #[test]
    fn sizes_far_beyond_a_gift_are_refused() {
        assert!(white(600.0, 240.0, 5.0, 12_032 * 1200));
        assert!(white(4096.0, 2048.0, 1.0, 16_384 * 2048));
        assert!(!white(4096.0, 2049.0, 1.0, 16_384 * 2049));
        assert!(!white(4097.0, 1.0, 1.0, 16_448));
        assert!(!white(1.0, 4097.0, 1.0, 64 * 4097));
        for wrong in [f64::NAN, f64::INFINITY, -1.0, 0.0, 1e300] {
            assert!(!white(wrong, 1.0, 1.0, 64));
            assert!(!white(1.0, wrong, 1.0, 64));
            assert!(!white(1.0, 1.0, wrong, 64));
        }
    }

    #[test]
    fn a_wrong_buffer_list_or_glyph_is_refused() {
        for (length, expected) in [(256, true), (255, false), (257, false), (0, false)] {
            assert_eq!(white(4.0, 4.0, 1.0, length), expected);
        }
        let head = [4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        let pattern = [
            2.0, 2.0, 4.0, 4.0, 0.0, 0.0, 4.0, 4.0, 1.0, 1.0, 1.0, 0.6, 0.8,
        ];
        let mut list = [
            &head[..],
            &pattern,
            &[1.0, 1.0, 2.0, 2.0].repeat(MAX_FRAMES),
        ]
        .concat();
        let drawn = |list: &[f64], length, [width, height]: [u64; 2]| {
            draw(width << 32 | height, &packed(list, length), &mut [0; 256]).is_some()
        };
        assert!(drawn(&list, 4, [2, 2]));
        assert!(!drawn(&list, 3, [2, 2]));
        assert!(!drawn(&list, 5, [2, 2]));
        assert!(!drawn(&list, 513, [513, 1]));
        assert!(!drawn(&[], 0, [512, 512]));
        assert!(!drawn(&list, 4, [u32::MAX.into(), u32::MAX.into()]));
        for length in 0..20 {
            assert!(!drawn(&list[..length], 4, [2, 2]));
        }
        assert!(!drawn(&list[..list.len() - 1], 4, [2, 2]));
        list.extend([1.0; 4]);
        assert!(!drawn(&list, 4, [2, 2]));
    }
}
