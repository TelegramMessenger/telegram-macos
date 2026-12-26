use crate::coverage::{Part, Row};

const ALMOST_HALF: f32 = 0.499_999_97;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ink {
    color: [f32; 4],
    solid: Option<[u8; 4]>,
}

impl Ink {
    pub fn new(color: [f32; 4]) -> Self {
        let solid = (color[3] >= 1.0).then(|| color.map(|value| byte(value * 255.0)));
        Self { color, solid }
    }

    pub fn paint(&self, row: &Row<'_>, pixels: &mut [u8]) {
        let (pixels, _) = pixels.as_chunks_mut::<4>();
        if row.end > pixels.len() {
            return;
        }
        for part in row.parts() {
            match (part, self.solid) {
                (Part::Even { start, end, cover }, Some(solid)) if cover >= 1.0 => pixels[start..end].fill(solid),
                (Part::Even { start, end, cover }, _) => {
                    let (ink, rest) = self.covering(cover);
                    for pixel in &mut pixels[start..end] {
                        *pixel = over(ink, rest, *pixel);
                    }
                }
                (Part::Cells { start, covers }, _) => {
                    for (pixel, cover) in pixels[start..start + covers.len()].iter_mut().zip(covers) {
                        let (ink, rest) = self.covering(*cover);
                        *pixel = over(ink, rest, *pixel);
                    }
                }
            }
        }
    }

    #[inline]
    fn covering(&self, cover: f32) -> ([f32; 4], f32) {
        let cover = if cover < 1.0 { cover } else { 1.0 };
        let mut ink = self.color;
        for value in &mut ink {
            *value *= cover;
        }
        let rest = 1.0 - ink[3];
        for value in &mut ink {
            *value *= 255.0;
        }
        (ink, rest)
    }
}

#[inline]
fn over(ink: [f32; 4], rest: f32, pixel: [u8; 4]) -> [u8; 4] {
    let mut result = pixel;
    for (value, ink) in result.iter_mut().zip(ink) {
        *value = byte(ink + f32::from(*value) * rest);
    }
    result
}

#[inline]
fn byte(value: f32) -> u8 {
    let value = if value < 255.0 { value } else { 255.0 };
    let value = if value > 0.0 { value } else { 0.0 };
    (value + ALMOST_HALF) as i32 as u8
}

#[cfg(test)]
mod tests {
    use super::byte;

    #[test]
    fn halves_round_away_from_zero_and_nothing_below_them_does() {
        for whole in 0..255u8 {
            let half = f32::from(whole) + 0.5;
            assert_eq!([half.next_down(), half, half.next_up()].map(byte), [whole, whole + 1, whole + 1]);
        }
        assert_eq!([-1.0, -0.0, f32::NEG_INFINITY, 255.0, 300.0, f32::INFINITY].map(byte), [0, 0, 0, 255, 255, 255]);
    }
}
