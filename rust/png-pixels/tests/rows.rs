use telegram_png_pixels::decode;
use telegram_zip_archive::crc32;

const LAYOUTS: [&[[usize; 4]]; 2] = [
    &[[0, 0, 1, 1]],
    &[[0, 0, 8, 8], [4, 0, 8, 8], [0, 4, 4, 8], [2, 0, 4, 4], [0, 2, 2, 4], [1, 0, 2, 2], [0, 1, 1, 2]],
];
const KINDS: [(u8, usize, usize); 15] = [
    (0, 1, 1),
    (0, 1, 2),
    (0, 1, 4),
    (0, 1, 8),
    (0, 1, 16),
    (2, 3, 8),
    (2, 3, 16),
    (3, 1, 1),
    (3, 1, 2),
    (3, 1, 4),
    (3, 1, 8),
    (4, 2, 8),
    (4, 2, 16),
    (6, 4, 8),
    (6, 4, 16),
];

struct Case {
    color: u8,
    channels: usize,
    depth: usize,
    width: usize,
    height: usize,
    interlaced: bool,
    palette: Vec<u8>,
    transparency: Vec<u8>,
    raw: Vec<u8>,
}

impl Case {
    fn file(&self) -> Vec<u8> {
        let sizes = [self.width as u32, self.height as u32].map(u32::to_be_bytes);
        let kind = [self.depth as u8, self.color, 0, 0, u8::from(self.interlaced)];
        let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
        for (name, data) in [
            (b"IHDR", &[sizes.as_flattened(), &kind].concat()),
            (b"PLTE", &self.palette),
            (b"tRNS", &self.transparency),
            (b"IDAT", &self.raw),
            (b"IEND", &Vec::new()),
        ] {
            if !data.is_empty() || name == b"IEND" {
                file.extend((data.len() as u32).to_be_bytes());
                file.extend([&name[..], data].concat());
                file.extend(crc32(crc32(0, name), data).to_be_bytes());
            }
        }
        file
    }

    fn plain(&self) -> Option<Vec<u8>> {
        let (mut raw, mut line) = (self.raw.clone(), 0);
        let mut pixels = vec![0; self.width * self.height * 4];
        let bits = self.channels * self.depth;
        let distance = bits.div_ceil(8);
        for &[left, top, dx, dy] in LAYOUTS[usize::from(self.interlaced)] {
            let columns = self.width.saturating_sub(left).div_ceil(dx);
            let size = 1 + (columns * bits).div_ceil(8);
            for y in (top..self.height).step_by(dy).take_while(|_| columns > 0) {
                for index in line + 1..line + size {
                    let is_first = index <= line + distance;
                    let a = if is_first { 0 } else { i32::from(raw[index - distance]) };
                    let b = if y == top { 0 } else { i32::from(raw[index - size]) };
                    let c = if is_first || y == top { 0 } else { i32::from(raw[index - size - distance]) };
                    let [near, far, corner] = [a, b, c].map(|value| (a + b - c - value).abs());
                    let guess = match raw[line] {
                        0 => 0,
                        1 => a,
                        2 => b,
                        3 => (a + b) / 2,
                        4 if near <= far && near <= corner => a,
                        4 if far <= corner => b,
                        4 => c,
                        _ => return None,
                    };
                    raw[index] = raw[index].wrapping_add(guess as u8);
                }
                for x in 0..columns {
                    let place = ((y * self.width) + left + x * dx) * 4;
                    pixels[place..place + 4].copy_from_slice(&self.color(&raw[line + 1..], x)?);
                }
                line += size;
            }
        }
        Some(pixels)
    }

    fn color(&self, row: &[u8], x: usize) -> Option<[u8; 4]> {
        let max = (1usize << self.depth) - 1;
        let samples: Vec<usize> = (0..self.channels)
            .map(|channel| {
                let bit = (x * self.channels + channel) * self.depth;
                let word = usize::from(row[bit / 8]) << 8 | usize::from(*row.get(bit / 8 + 1).unwrap_or(&0));
                word >> (16 - self.depth - bit % 8) & max
            })
            .collect();
        if self.color == 3 {
            let color = self.palette.chunks(3).nth(samples[0])?;
            let alpha = *self.transparency.get(samples[0]).unwrap_or(&255);
            return Some(premultiplied([color[0], color[1], color[2]], alpha));
        }
        let level = |channel: usize| ((samples[channel] * 255 + max / 2) / max) as u8;
        let key = self.transparency.chunks(2).map(|key| usize::from(key[0]) << 8 | usize::from(key[1]));
        let is_clear = !self.transparency.is_empty() && key.eq(samples.iter().copied());
        let color = if self.channels < 3 { [level(0); 3] } else { [level(0), level(1), level(2)] };
        let alpha = if self.color >= 4 { level(self.channels - 1) } else { u8::from(!is_clear) * 255 };
        Some(premultiplied(color, alpha))
    }
}

fn premultiplied(color: [u8; 3], alpha: u8) -> [u8; 4] {
    let [r, g, b] = color.map(|value| ((u32::from(value) * u32::from(alpha) + 127) / 255) as u8);
    [r, g, b, alpha]
}

#[test]
fn quick_rows_have_the_pixels_of_plain_ones() {
    let mut seed = 1u64;
    let mut below = |limit: usize| {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (seed >> 33) as usize % limit
    };
    let mut refused = 0;
    for number in 0..6000 {
        let (color, channels, depth) = KINDS[number % KINDS.len()];
        let (width, height, interlaced) = (1 + below(40), 1 + below(12), below(3) == 0);
        let (filter, calm) = (below(8), below(4));
        let mut raw = Vec::new();
        for &[left, top, dx, dy] in LAYOUTS[usize::from(interlaced)] {
            let columns = width.saturating_sub(left).div_ceil(dx);
            for _ in (top..height).step_by(dy).take_while(|_| columns > 0) {
                raw.push(if filter < 5 { filter } else { below(5) } as u8);
                raw.extend((0..(columns * channels * depth).div_ceil(8)).map(|_| match calm {
                    0 => below(256) as u8,
                    1 => below(4) as u8,
                    2 => [0, 127, 128, 255][below(4)],
                    _ => 0,
                }));
            }
        }
        if below(100) == 0 {
            raw[0] = 5 + below(250) as u8;
        }
        let colors = if below(2) == 0 { 1 << depth } else { 1 + below(1 << depth) };
        let palette: Vec<u8> = (0..if color == 3 { colors * 3 } else { 0 }).map(|_| below(256) as u8).collect();
        let transparency = match color {
            3 => (0..below(colors + 1)).map(|_| below(256) as u8).collect(),
            0 | 2 if below(2) == 0 => {
                let mut part = || [0, 127, 128, 255][below(4)];
                let keys = (0..channels).map(|_| [part(), part()]);
                keys.flat_map(|[a, b]| if depth == 16 { [a, b] } else { [0, b & ((1u16 << depth) - 1) as u8] })
                    .collect()
            }
            _ => Vec::new(),
        };
        let case = Case { color, channels, depth, width, height, interlaced, palette, transparency, raw };
        let quick = decode(&case.file(), 1 << 24, None, |_| true, |bytes, _| Some(bytes.to_vec()));
        let plain = case.plain();
        refused += usize::from(plain.is_none());
        assert!(quick.map(|picture| picture.rgba) == plain, "case {number}");
    }
    assert!((100..2000).contains(&refused), "{refused}");
}
