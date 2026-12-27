use super::Planes;

const RUN: usize = 16;

pub struct Conversion {
    level: [i32; 256],
    luma_scale: i32,
    black: i32,
    red_from_red: i32,
    green_from_blue: i32,
    green_from_red: i32,
    blue_from_blue: i32,
    is_identity: bool,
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
        let black = if is_full_range { 0 } else { 16 };
        Self {
            is_identity: matrix == 0,
            luma_scale,
            black,
            level: std::array::from_fn(|level| (level as i32 - black) * luma_scale + 32768),
            red_from_red: fixed(2.0 * (1.0 - red) * chroma),
            green_from_blue: fixed(2.0 * blue * (1.0 - blue) / green * chroma),
            green_from_red: fixed(2.0 * red * (1.0 - red) / green * chroma),
            blue_from_blue: fixed(2.0 * (1.0 - blue) * chroma),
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
            for ((pixel, &luma), (&blue, &red)) in output.iter_mut().zip(luma).zip(blue.iter().zip(red)) {
                *pixel = [blue, luma, red, 255];
            }
            return;
        }
        let (pixels, pixels_after) = output.as_chunks_mut::<RUN>();
        let (lumas, lumas_after) = luma.as_chunks::<RUN>();
        let (blues, blues_after) = blue.as_chunks::<RUN>();
        let (reds, reds_after) = red.as_chunks::<RUN>();
        for (((pixels, luma), blue), red) in pixels.iter_mut().zip(lumas).zip(blues).zip(reds) {
            for index in 0..RUN {
                pixels[index] = self.pixel(luma[index], blue[index], red[index]);
            }
        }
        for (((pixel, &luma), &blue), &red) in pixels_after.iter_mut().zip(lumas_after).zip(blues_after).zip(reds_after)
        {
            *pixel = self.pixel(luma, blue, red);
        }
    }

    #[inline(always)]
    fn pixel(&self, luma: u8, blue: u8, red: u8) -> [u8; 4] {
        let level = (i32::from(luma) - self.black) * self.luma_scale + 32768;
        let (blue, red) = (i32::from(blue) - 128, i32::from(red) - 128);
        [
            byte(level + self.blue_from_blue * blue),
            byte(level - self.green_from_blue * blue - self.green_from_red * red),
            byte(level + self.red_from_red * red),
            255,
        ]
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
                let after = self.sums[1..].iter().chain(self.sums.last());
                for ((pair, &here), &next) in line.as_chunks_mut::<2>().0.iter_mut().zip(&self.sums).zip(after) {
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
