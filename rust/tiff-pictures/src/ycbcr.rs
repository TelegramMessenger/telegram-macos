use crate::directory::{Directory, FileBytes, Tag};

pub struct Ycbcr {
    pub sub_x: usize,
    pub sub_y: usize,
    luma: [f32; 256],
    luma_green: [f32; 256],
    red: [f32; 256],
    blue: [f32; 256],
    red_green: [f32; 256],
    blue_green: [f32; 256],
}

impl Ycbcr {
    pub fn new(directory: &Directory, file: &FileBytes) -> Option<Box<Self>> {
        let subsampling = match directory.has(Tag::YcbcrSubsampling) {
            true => directory.values(file, Tag::YcbcrSubsampling, 2)?,
            false => vec![2, 2],
        };
        let [sub_x, sub_y] = subsampling[..] else {
            return None;
        };
        if ![1, 2, 4].contains(&sub_x) || ![1, 2, 4].contains(&sub_y) || sub_y > sub_x {
            return None;
        }
        let [red, green, blue] = match directory.has(Tag::YcbcrCoefficients) {
            true => directory.ratios(file, Tag::YcbcrCoefficients)?,
            false => [0.299, 0.587, 0.114],
        };
        if red <= 0.0 || red >= 1.0 || blue <= 0.0 || blue >= 1.0 || green <= 1e-6 {
            return None;
        }
        let black_white = match directory.has(Tag::ReferenceBlackWhite) {
            true => directory.ratios(file, Tag::ReferenceBlackWhite)?,
            false => [0.0, 255.0, 128.0, 255.0, 128.0, 255.0],
        };
        let [luma_black, luma_white, blue_black, blue_white, red_black, red_white] = black_white;
        if luma_white <= luma_black || blue_white <= blue_black || red_white <= red_black {
            return None;
        }
        let luma_scale = 255.0 / (luma_white - luma_black);
        let blue_scale = 127.0 / (blue_white - blue_black);
        let red_scale = 127.0 / (red_white - red_black);
        let red_part = 2.0 - 2.0 * red;
        let blue_part = 2.0 - 2.0 * blue;
        let luma_green = (1.0 - red - blue) / green;
        let red_green = -red * red_part / green;
        let blue_green = -blue * blue_part / green;
        let mut tables = Box::new(Self {
            sub_x,
            sub_y,
            luma: [0.0; 256],
            luma_green: [0.0; 256],
            red: [0.0; 256],
            blue: [0.0; 256],
            red_green: [0.0; 256],
            blue_green: [0.0; 256],
        });
        for index in 0..256 {
            let luma = (index as f64 - luma_black) * luma_scale;
            let red = (index as f64 - red_black) * red_scale;
            let blue = (index as f64 - blue_black) * blue_scale;
            tables.luma[index] = luma as f32;
            tables.luma_green[index] = (luma * luma_green) as f32;
            tables.red[index] = (red * red_part) as f32;
            tables.blue[index] = (blue * blue_part) as f32;
            tables.red_green[index] = (red * red_green) as f32;
            tables.blue_green[index] = (blue * blue_green) as f32;
        }
        Some(tables)
    }

    pub fn block_bytes(&self) -> usize {
        self.sub_x * self.sub_y + 2
    }

    pub fn row_bytes(&self, width: usize, plane: usize, is_planar: bool) -> usize {
        match (is_planar, plane) {
            (true, 0) => width,
            (true, _) => width.div_ceil(self.sub_x),
            (false, _) => width.div_ceil(self.sub_x) * self.block_bytes(),
        }
    }

    pub fn cell_bytes(&self, width: usize, rows: usize, plane: usize, is_planar: bool) -> usize {
        let rows = if is_planar && plane == 0 { rows } else { rows.div_ceil(self.sub_y) };
        self.row_bytes(width, plane, is_planar) * rows
    }

    pub fn total_cell_bytes(&self, width: usize, rows: usize, is_planar: bool) -> usize {
        let planes = if is_planar { 3 } else { 1 };
        (0..planes).map(|plane| self.cell_bytes(width, rows, plane, is_planar)).sum()
    }

    pub fn paint(&self, luma: &[u8], blues: &[u8], reds: &[u8], output: &mut [u8]) {
        match self.sub_x {
            1 => self.paint_blocks::<1>(luma, blues, reds, output),
            2 => self.paint_blocks::<2>(luma, blues, reds, output),
            _ => self.paint_blocks::<4>(luma, blues, reds, output),
        }
    }

    fn paint_blocks<const SUB_X: usize>(&self, luma: &[u8], blues: &[u8], reds: &[u8], output: &mut [u8]) {
        let blocks = luma.chunks(SUB_X).zip(output.as_chunks_mut::<3>().0.chunks_mut(SUB_X));
        for ((luma, pixels), (blue, red)) in blocks.zip(blues.iter().zip(reds)) {
            let (blue, red) = (usize::from(*blue), usize::from(*red));
            for (luma, pixel) in luma.iter().zip(pixels) {
                let luma = usize::from(*luma);
                *pixel = [
                    rounded(self.luma[luma] + self.red[red]),
                    rounded(self.luma_green[luma] + self.red_green[red] + self.blue_green[blue]),
                    rounded(self.luma[luma] + self.blue[blue]),
                ];
            }
        }
    }
}

#[inline(always)]
fn rounded(level: f32) -> u8 {
    (f64::from(level) + 0.5) as u8
}
