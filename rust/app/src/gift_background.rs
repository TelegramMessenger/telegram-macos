use loom_bridge::border;
use telegram_gift_background::{Background, COLOR_STOPS, Ellipse, Glyph, Gradient, Pattern, Rect};

border! {
    fill telegram_gift_background_render = render;
}

struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head)
    }

    fn u64(&mut self) -> Option<u64> {
        Some(u64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.u64()?))
    }

    fn rgb(&mut self) -> Option<[f64; 3]> {
        Some([self.f64()?, self.f64()?, self.f64()?])
    }

    fn ellipse(&mut self) -> Option<Ellipse> {
        Some(Ellipse {
            center: [self.f64()?, self.f64()?],
            radii: [self.f64()?, self.f64()?],
        })
    }

    fn rect(&mut self) -> Option<Rect> {
        Some(Rect {
            x: self.f64()?,
            y: self.f64()?,
            width: self.f64()?,
            height: self.f64()?,
        })
    }
}

pub fn render(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = Reader { rest: input };
    let Some(flags) = reader.u64() else { return false };
    let (Some(width), Some(height), Some(scale), Some(corner_radius)) =
        (reader.f64(), reader.f64(), reader.f64(), reader.f64())
    else {
        return false;
    };
    let fill = if flags & 1 != 0 {
        let Some(rgb) = reader.rgb() else { return false };
        Some(rgb)
    } else {
        None
    };
    let gradient = if flags & 2 != 0 {
        let (Some(ellipse), Some(clip)) = (reader.ellipse(), reader.rect()) else {
            return false;
        };
        let mut colors = [[0.0; 3]; COLOR_STOPS];
        for slot in &mut colors {
            let Some(rgb) = reader.rgb() else { return false };
            *slot = rgb;
        }
        Some(Gradient { ellipse, clip, colors })
    } else {
        None
    };
    let mut frames = Vec::new();
    let pattern = if flags & 4 != 0 {
        let (Some(ellipse), Some(clip), Some(color), Some(color_alpha), Some(glyph_alpha)) = (
            reader.ellipse(),
            reader.rect(),
            reader.rgb(),
            reader.f64(),
            reader.f64(),
        ) else {
            return false;
        };
        let Some(glyph_w) = reader.u64().and_then(|v| usize::try_from(v).ok()) else {
            return false;
        };
        let Some(glyph_h) = reader.u64().and_then(|v| usize::try_from(v).ok()) else {
            return false;
        };
        let Some(frame_count) = reader.u64().and_then(|v| usize::try_from(v).ok()) else {
            return false;
        };
        if frame_count.checked_mul(32).is_none_or(|n| n > reader.rest.len()) {
            return false;
        }
        frames.reserve(frame_count);
        for _ in 0..frame_count {
            let Some(rect) = reader.rect() else { return false };
            frames.push(rect);
        }
        let Some(alpha_len) = glyph_w.checked_mul(glyph_h) else {
            return false;
        };
        let Some(alpha) = reader.take(alpha_len) else {
            return false;
        };
        Some((ellipse, clip, color, color_alpha, glyph_alpha, glyph_w, glyph_h, alpha))
    } else {
        None
    };
    if !reader.rest.is_empty() {
        return false;
    }
    let background = Background {
        width,
        height,
        scale,
        corner_radius,
        fill,
        gradient,
        pattern: pattern.map(|(ellipse, clip, color, color_alpha, glyph_alpha, glyph_w, glyph_h, alpha)| Pattern {
            ellipse,
            clip,
            color,
            color_alpha,
            glyph: Glyph {
                width: glyph_w,
                height: glyph_h,
                alpha,
            },
            glyph_alpha,
            frames: &frames,
        }),
    };
    background.render_into(output).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gift_background_border_renders_and_validates() {
        let mut input = Vec::new();
        for w in [
            1u64,
            4.0f64.to_bits(),
            4.0f64.to_bits(),
            1.0f64.to_bits(),
            0.0f64.to_bits(),
            1.0f64.to_bits(),
            0.5f64.to_bits(),
            0.0f64.to_bits(),
        ] {
            input.extend_from_slice(&w.to_le_bytes());
        }
        let mut out = vec![0u8; 64 * 4];
        assert!(render(0, &input, &mut out));
        assert_eq!(&out[0..4], &[0, 128, 255, 255]);
        assert!(!render(0, &input[..16], &mut out));
        assert!(!render(0, &input, &mut out[..64]));
    }
}
