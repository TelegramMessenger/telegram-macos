use telegram_png_writer::encode;

#[derive(Clone, Copy, Debug)]
pub struct Case {
    pub width: i64,
    pub height: i64,
    pub compressed: bool,
    pattern: u8,
    seed: u32,
    length: Option<usize>,
}

impl Case {
    pub fn new(width: i64, height: i64, compressed: bool, pattern: u8) -> Self {
        Self { width, height, compressed, pattern, seed: 1, length: None }
    }

    pub fn pixels(self) -> Vec<u8> {
        if let Some(length) = self.length {
            return vec![9; length];
        }
        let mut state = self.seed;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        let mut bytes = Vec::with_capacity((self.width * self.height * 4) as usize);
        for y in 0..self.height {
            for x in 0..self.width {
                let pixel = match self.pattern {
                    0 => [255; 4],
                    1 => [next(), next(), next(), 255],
                    2 => [x as u8, y as u8, 7, 255],
                    3 => [next(), next(), next(), next()],
                    4 => [9, 9, 9, 0],
                    5 => [64, 32, 200, 128],
                    6 => [(x / 3) as u8, (x / 3 + 3) as u8, (x / 3 + 7) as u8, 255],
                    7 => [(x % 37 * (y / 5) + 128) as u8; 4],
                    8 => [(x / 8 * 40 + y * 20) as u8, (x / 8 * 40 + y * 20) as u8, (x / 8 * 40 + y * 20) as u8, 255],
                    9 => [0, 0, 0, if (x + y) % 2 == 0 { 0 } else { 255 }],
                    10 => [x as u8, 0, x as u8, y as u8],
                    _ => {
                        let a = next();
                        let mut channel = || (u16::from(next()) * u16::from(a) / 255) as u8;
                        [channel(), channel(), channel(), a]
                    }
                };
                bytes.extend_from_slice(&pixel);
            }
        }
        bytes
    }

    pub fn write(self, pixels: &[u8]) -> Option<Vec<u8>> {
        encode(self.width, self.height, pixels, self.compressed)
    }
}

pub fn corpus() -> Vec<Case> {
    let mut cases = Vec::new();
    for (w, h, p) in
        [(1, 1, 5), (37, 15, 11), (257, 300, 2), (5461, 3, 7), (256, 256, 10), (512, 512, 0), (512, 512, 1)]
    {
        cases.push(Case::new(w, h, true, p));
    }
    for compressed in [true, false] {
        for w in 1..=16 {
            for h in 1..=16 {
                for pattern in 0..=11 {
                    cases.push(Case::new(w, h, compressed, pattern));
                }
            }
        }
        for (w, h) in [
            (1, 70),
            (70, 1),
            (97, 61),
            (128, 128),
            (256, 256),
            (257, 300),
            (301, 70),
            (640, 200),
            (5460, 3),
            (5461, 3),
            (5462, 3),
            (16383, 4),
            (16384, 3),
            (16385, 3),
            (32768, 2),
            (65535, 1),
            (1, 65535),
            (65536, 1),
            (1, 65536),
            (131073, 1),
        ] {
            for pattern in [0, 1, 2, 3, 7, 11] {
                cases.push(Case::new(w, h, compressed, pattern));
            }
        }
        let mut seed = 0x6bc4_52e1u32;
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            seed
        };
        for _ in 0..1536 {
            let w = i64::from(next() % 119 + 1);
            let h = i64::from(next() % 89 + 1);
            cases.push(Case { seed: next(), ..Case::new(w, h, compressed, (next() % 12) as u8) });
        }
        for (w, h, length) in [
            (0, 1, 0),
            (1, 0, 0),
            (-1, 1, 4),
            (1, -1, 4),
            (i64::MIN, 1, 0),
            (1, i64::MIN, 0),
            (i64::MAX, 2, 4),
            (1, i64::MAX, 4),
            (4096, 4097, 4),
            ((16 << 20) + 1, 1, 0),
            (1, (16 << 20) + 1, 0),
            (1, 1, 3),
            (1, 1, 5),
            (2, 1, 4),
            (128, 128, 65535),
            (128, 128, 65537),
        ] {
            cases.push(Case { length: Some(length), ..Case::new(w, h, compressed, 1) });
        }
    }
    cases
}
