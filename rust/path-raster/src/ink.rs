use crate::coverage::{Part, Row};

const ALMOST_HALF: f32 = 0.499_999_97;
const WHOLE: f32 = 8_388_608.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Ink {
    color: [f32; 4],
    solid: Option<[u8; 4]>,
}

impl Ink {
    pub fn new(color: [f32; 4]) -> Self {
        let solid = (color[3] >= 1.0).then(|| bytes(color.map(|value| value * 255.0)));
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
                (Part::Cells { start, covers }, Some(solid)) => {
                    for (pixel, &cover) in pixels[start..start + covers.len()].iter_mut().zip(covers) {
                        if cover == 0.0 {
                            continue;
                        }
                        if cover >= 1.0 {
                            *pixel = solid;
                            continue;
                        }
                        let (ink, rest) = self.covering(cover);
                        *pixel = over(ink, rest, *pixel);
                    }
                }
                (Part::Cells { start, covers }, None) => {
                    for (pixel, &cover) in pixels[start..start + covers.len()].iter_mut().zip(covers) {
                        if cover == 0.0 {
                            continue;
                        }
                        let (ink, rest) = self.covering(cover);
                        *pixel = over(ink, rest, *pixel);
                    }
                }
            }
        }
    }

    #[inline(always)]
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

#[inline(always)]
fn over(ink: [f32; 4], rest: f32, pixel: [u8; 4]) -> [u8; 4] {
    let mut result = pixel.map(f32::from);
    for (value, ink) in result.iter_mut().zip(ink) {
        *value = ink + *value * rest;
    }
    bytes(result)
}

#[inline(always)]
fn bytes(mut values: [f32; 4]) -> [u8; 4] {
    let mut bytes = [0; 4];
    for value in &mut values {
        let inside = if *value < 255.0 { *value } else { 255.0 };
        let inside = if inside > 0.0 { inside } else { 0.0 };
        *value = inside + ALMOST_HALF;
    }
    for value in &mut values {
        let near = *value + WHOLE - WHOLE;
        *value = near - if near > *value { 1.0 } else { 0.0 };
    }
    for (byte, value) in bytes.iter_mut().zip(values) {
        *byte = (value + WHOLE).to_bits() as u8;
    }
    bytes
}

#[cfg(test)]
mod tests {
    use super::bytes;

    #[test]
    fn halves_round_away_from_zero_and_nothing_below_them_does() {
        for whole in 0..255u8 {
            let half = f32::from(whole) + 0.5;
            assert_eq!(
                bytes([half.next_down(), half, half.next_up(), whole.into()]),
                [whole, whole + 1, whole + 1, whole]
            );
        }
        assert_eq!(bytes([-1.0, -0.0, f32::NEG_INFINITY, f32::NAN]), [0, 0, 0, 255]);
        assert_eq!(bytes([255.0, 300.0, f32::INFINITY, 254.6]), [255; 4]);
    }
}
