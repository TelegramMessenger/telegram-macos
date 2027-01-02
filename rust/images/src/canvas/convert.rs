use super::Planes;

const RUN: usize = 128;
const HALF: i32 = 1 << 15;

pub struct Conversion {
    level: [i32; 256],
    black: i16,
    luma: Factor,
    red_from_red: Factor,
    green_from_blue: Factor,
    green_from_red: Factor,
    blue_from_blue: Factor,
    is_identity: bool,
}

struct Factor {
    value: i32,
    whole: i16,
    parts: [i16; RUN],
}

impl Factor {
    fn new(value: i32) -> Self {
        let part = value as i16;
        Self { value, whole: ((value - i32::from(part)) >> 16) as i16, parts: [part; RUN] }
    }
}

#[derive(Default)]
pub struct Chroma {
    sums: Vec<u16>,
    blue: Vec<u8>,
    red: Vec<u8>,
}

fn byte(value: i32) -> u8 {
    (value >> 16).clamp(0, 255) as u8
}

impl Conversion {
    pub fn new(matrix: usize, is_full_range: bool) -> Self {
        let (red, blue): (f64, f64) = match matrix {
            1 => (0.2126, 0.0722),
            4 => (0.30, 0.11),
            7 => (0.212, 0.087),
            9 | 10 => (0.2627, 0.0593),
            _ => (0.299, 0.114),
        };
        let green = 1.0 - red - blue;
        let chroma = if is_full_range { 1.0 } else { 255.0 / 224.0 };
        let fixed = |value: f64| (value * 65536.0).round() as i32;
        let luma_scale = fixed(if is_full_range { 1.0 } else { 255.0 / 219.0 });
        let black: i16 = if is_full_range { 0 } else { 16 };
        Self {
            is_identity: matrix == 0,
            black,
            level: std::array::from_fn(|level| (level as i32 - i32::from(black)) * luma_scale + HALF),
            luma: Factor::new(luma_scale),
            red_from_red: Factor::new(fixed(2.0 * (1.0 - red) * chroma)),
            green_from_blue: Factor::new(-fixed(2.0 * blue * (1.0 - blue) / green * chroma)),
            green_from_red: Factor::new(-fixed(2.0 * red * (1.0 - red) / green * chroma)),
            blue_from_blue: Factor::new(fixed(2.0 * (1.0 - blue) * chroma)),
        }
    }

    pub fn grays(&self, luma: &[u8], output: &mut [u8]) {
        for (output, &luma) in output.iter_mut().zip(luma) {
            *output = byte(self.level[usize::from(luma)]);
        }
    }

    pub fn line(&self, tile: &Planes, y: usize, from: usize, output: &mut [u8], chroma: &mut Chroma) {
        let count = output.len() / 4;
        let luma = &tile.luma[y * tile.width + from..][..count];
        let output = output.as_chunks_mut::<4>().0;
        if tile.blue.is_empty() {
            for (pixel, &luma) in output.iter_mut().zip(luma) {
                let gray = byte(self.level[usize::from(luma)]);
                *pixel = [gray, gray, gray, 255];
            }
            return;
        }
        chroma.fill(tile, y);
        let blue = &chroma.blue[from..][..count];
        let red = &chroma.red[from..][..count];
        if self.is_identity {
            let pixels = output.iter_mut().zip(luma).zip(blue.iter().zip(red));
            if self.black == 0 {
                for ((pixel, &green), (&blue, &red)) in pixels {
                    *pixel = [blue, green, red, 255];
                }
            } else {
                let expand = |value: u8| byte(self.level[usize::from(value)]);
                for ((pixel, &green), (&blue, &red)) in pixels {
                    *pixel = [expand(blue), expand(green), expand(red), 255];
                }
            }
            return;
        }
        let (pixels, pixels_after) = output.as_chunks_mut::<RUN>();
        let (lumas, lumas_after) = luma.as_chunks::<RUN>();
        let (blues, blues_after) = blue.as_chunks::<RUN>();
        let (reds, reds_after) = red.as_chunks::<RUN>();
        for (((pixels, luma), blue), red) in pixels.iter_mut().zip(lumas).zip(blues).zip(reds) {
            self.run(luma, blue, red, pixels);
        }
        if !pixels_after.is_empty() {
            let count = pixels_after.len();
            let padded = |values: &[u8]| {
                let mut run = [0; RUN];
                run[..count].copy_from_slice(values);
                run
            };
            let mut pixels = [[0; 4]; RUN];
            self.run(&padded(lumas_after), &padded(blues_after), &padded(reds_after), &mut pixels);
            pixels_after.copy_from_slice(&pixels[..count]);
        }
    }

    fn run(&self, luma: &[u8; RUN], blue: &[u8; RUN], red: &[u8; RUN], pixels: &mut [[u8; 4]; RUN]) {
        let base = HALF - i32::from(self.black) * self.luma.value;
        let blue_base = base - 128 * self.blue_from_blue.value;
        let green_base = base - 128 * (self.green_from_blue.value + self.green_from_red.value);
        let red_base = base - 128 * self.red_from_red.value;
        let [mut lows, mut highs] = [[0; RUN]; 2];
        for at in 0..RUN {
            let part = |value: u8, factor: &Factor| i32::from(value) * i32::from(factor.parts[at]);
            let whole = |value: u8, factor: &Factor| i16::from(value).wrapping_mul(factor.whole);
            let sum = |part: i32, whole: i16| ((part >> 16) as i16 + whole).clamp(0, 255) as u16;
            let (luma, blue, red) = (luma[at], blue[at], red[at]);
            let (level, light) = (part(luma, &self.luma), whole(luma, &self.luma));
            let blues = level + part(blue, &self.blue_from_blue) + blue_base;
            let greens = level + part(blue, &self.green_from_blue) + part(red, &self.green_from_red) + green_base;
            let reds = level + part(red, &self.red_from_red) + red_base;
            let blues = sum(blues, light + whole(blue, &self.blue_from_blue));
            let greens = sum(greens, light + whole(blue, &self.green_from_blue) + whole(red, &self.green_from_red));
            let reds = sum(reds, light + whole(red, &self.red_from_red));
            (lows[at], highs[at]) = (blues | greens << 8, reds | 0xFF00);
        }
        for ((pixel, &low), &high) in pixels.iter_mut().zip(&lows).zip(&highs) {
            *pixel = (u32::from(low) | u32::from(high) << 16).to_le_bytes();
        }
    }
}

impl Chroma {
    fn fill(&mut self, tile: &Planes, y: usize) {
        let (mut top, mut bottom) = (y, y);
        if tile.chroma_height < tile.height {
            top = y / 2;
            bottom = (tile.chroma_height - 1).min(top + (y & 1));
        }
        let upper = top * tile.chroma_width;
        let lower = bottom * tile.chroma_width;
        for (plane, line) in [(tile.blue, &mut self.blue), (tile.red, &mut self.red)] {
            let rows = plane[upper..][..tile.chroma_width].iter().zip(&plane[lower..][..tile.chroma_width]);
            self.sums.clear();
            self.sums.extend(rows.map(|(&upper, &lower)| u16::from(upper) + u16::from(lower)));
            line.clear();
            line.resize(tile.width.next_multiple_of(2), 0);
            if tile.chroma_width < tile.width {
                self.sums.extend_from_within(tile.chroma_width - 1..);
                let pairs = line.as_chunks_mut::<2>().0.iter_mut();
                for ((pair, &here), &next) in pairs.zip(&self.sums).zip(&self.sums[1..]) {
                    *pair = [((2 * here + 2) >> 2) as u8, ((here + next + 2) >> 2) as u8];
                }
            } else {
                for (value, &sum) in line.iter_mut().zip(&self.sums) {
                    *value = ((2 * sum + 2) >> 2) as u8;
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Chroma, Conversion, RUN};
    use crate::canvas::Planes;

    #[test]
    fn a_line_has_the_colors_of_the_plain_sums() {
        let width = 2 * RUN + 1;
        let luma: Vec<u8> = (0..width).map(|at| at as u8).collect();
        let mut chroma = Chroma::default();
        for &(matrix, is_full_range) in [1, 4, 6, 7, 9].map(|matrix| [(matrix, false), (matrix, true)]).as_flattened() {
            let (red, blue) = match matrix {
                1 => (0.2126, 0.0722),
                4 => (0.30, 0.11),
                7 => (0.212, 0.087),
                9 => (0.2627, 0.0593),
                _ => (0.299, 0.114),
            };
            let (scale, wide) = if is_full_range { (1.0, 1.0) } else { (255.0 / 219.0, 255.0 / 224.0) };
            let fixed = |value: f64| (value * 65536.0).round() as i64;
            let green = 1.0 - red - blue;
            let blue_from_blue = fixed(2.0 * (1.0 - blue) * wide);
            let green_from_blue = fixed(2.0 * blue * (1.0 - blue) / green * wide);
            let green_from_red = fixed(2.0 * red * (1.0 - red) / green * wide);
            let red_from_red = fixed(2.0 * (1.0 - red) * wide);
            let conversion = Conversion::new(matrix, is_full_range);
            for (u, v) in (0..=255).step_by(15).flat_map(|u| (0..=255).step_by(17).map(move |v| (u, v))) {
                let (blues, reds) = (vec![u; width], vec![v; width]);
                let tile = Planes {
                    width,
                    height: 1,
                    chroma_width: width,
                    chroma_height: 1,
                    luma: &luma,
                    blue: &blues,
                    red: &reds,
                    matrix,
                    is_full_range,
                };
                let mut output = vec![0; width * 4];
                conversion.line(&tile, 0, 0, &mut output, &mut chroma);
                let (u, v) = (i64::from(u) - 128, i64::from(v) - 128);
                for (pixel, &luma) in output.as_chunks::<4>().0.iter().zip(&luma) {
                    let level = (i64::from(luma) - if is_full_range { 0 } else { 16 }) * fixed(scale) + 32768;
                    let byte = |value: i64| (value >> 16).clamp(0, 255) as u8;
                    let green = byte(level - green_from_blue * u - green_from_red * v);
                    let expected = [byte(level + blue_from_blue * u), green, byte(level + red_from_red * v), 255];
                    assert_eq!(*pixel, expected, "{matrix} {is_full_range} {luma} {u} {v}");
                }
            }
        }
    }
}
