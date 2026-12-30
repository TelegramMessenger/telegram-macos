use loom_bridge::border;
use telegram_gift_background::{Backdrop, COLOR_STOPS, Glyph, Style};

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

    fn numbers<const N: usize>(&mut self) -> Option<[f64; N]> {
        let bytes = self.take(N * 8)?;
        Some(std::array::from_fn(|index| {
            f64::from_le_bytes(std::array::from_fn(|byte| bytes[index * 8 + byte]))
        }))
    }

    fn size(&mut self) -> Option<usize> {
        self.u64()?.try_into().ok()
    }

    fn style(&mut self) -> Option<Style> {
        Some(match u8::try_from(self.u64()?).ok()? {
            b'i' => {
                let [gift_center_y, corner_radius] = self.numbers()?;
                Style::Item {
                    gift_center_y,
                    corner_radius,
                }
            }
            b'm' => {
                let [pattern_center_y, corner_radius] = self.numbers()?;
                Style::Message {
                    pattern_center_y,
                    corner_radius,
                }
            }
            b'h' => {
                let [pattern_center_y] = self.numbers()?;
                Style::Header { pattern_center_y }
            }
            b'p' => {
                let [x, y, avatar_size, default_height, gradient_x, gradient_y] = self.numbers()?;
                Style::Profile {
                    avatar_center: [x, y],
                    avatar_size,
                    default_height,
                    gradient_center: [gradient_x, gradient_y],
                }
            }
            _ => return None,
        })
    }

    fn backdrop(mut self) -> Option<Backdrop<'a>> {
        let (flags, style) = (self.u64()?, self.style()?);
        let [width, height, scale] = self.numbers()?;
        let fill = if flags & 1 != 0 {
            Some(self.numbers()?)
        } else {
            None
        };
        let mut gradient = None;
        if flags & 2 != 0 {
            let mut colors = [[0.0; 3]; COLOR_STOPS];
            for color in &mut colors {
                *color = self.numbers()?;
            }
            gradient = Some(colors);
        }
        let mut pattern = None;
        if flags & 4 != 0 {
            let (color, width, height) = (self.numbers()?, self.size()?, self.size()?);
            pattern = Some((
                color,
                Glyph {
                    width,
                    height,
                    alpha: self.take(width.checked_mul(height)?)?,
                },
            ));
        }
        self.rest.is_empty().then_some(Backdrop {
            style,
            width,
            height,
            scale,
            fill,
            gradient,
            pattern,
        })
    }
}

pub fn render(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    Reader { rest: input }
        .backdrop()
        .and_then(|backdrop| backdrop.render_into(output))
        .is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(flags: u64, kind: u8, glyph: [u64; 2]) -> Vec<u8> {
        let numbers = |values: &[f64]| {
            values
                .iter()
                .map(|value| value.to_bits())
                .collect::<Vec<_>>()
        };
        let style = if kind == b'p' {
            vec![2.0, 2.0, 2.0, 4.0, 0.5, 0.5]
        } else {
            vec![2.0; if kind == b'h' { 1 } else { 2 }]
        };
        let mut words = [
            vec![flags, u64::from(kind)],
            numbers(&style),
            numbers(&[4.0, 4.0, 1.0]),
        ]
        .concat();
        if flags & 1 != 0 {
            words.extend(numbers(&[1.0, 0.5, 0.0]));
        }
        if flags & 2 != 0 {
            words.extend(numbers(&[0.0; 3 * COLOR_STOPS]));
        }
        if flags & 4 != 0 {
            words.extend(numbers(&[1.0; 3]));
            words.extend(glyph);
        }
        let mut bytes: Vec<u8> = words.iter().flat_map(|word| word.to_le_bytes()).collect();
        bytes.resize(bytes.len() + if flags & 4 != 0 { 4 } else { 0 }, 255);
        bytes
    }

    #[test]
    fn gift_background_border_renders_and_validates() {
        let mut pixels = vec![0; 64 * 4];
        assert!(render(0, &input(1, b'h', [0; 2]), &mut pixels));
        assert_eq!(pixels[..4], [0, 128, 255, 255]);
        assert!(!render(0, &input(1, b'h', [0; 2]), &mut pixels[..64]));
        for kind in *b"imhp" {
            let whole = input(7, kind, [2, 2]);
            assert!(render(0, &whole, &mut pixels));
            assert!((0..whole.len()).all(|end| !render(0, &whole[..end], &mut pixels)));
            assert!(!render(0, &[&whole[..], &[0]].concat(), &mut pixels));
        }
        assert!(!render(0, &input(1, b'x', [0; 2]), &mut pixels));
        for size in [[2, 3], [u64::MAX, 2], [1 << 63, 2]] {
            assert!(!render(0, &input(4, b'i', size), &mut pixels));
        }
    }
}
