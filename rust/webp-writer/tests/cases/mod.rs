use std::array;

#[derive(Debug, Clone, Copy)]
pub struct Case {
    pub width: i64,
    pub height: i64,
    pub quality: f64,
    pub p3: bool,
    pub pattern: u8,
    pub seed: u32,
    pub length: Option<usize>,
}

pub fn noise(state: &mut u32) -> u32 {
    *state ^= *state << 13;
    *state ^= *state >> 17;
    *state ^= *state << 5;
    *state
}

impl Case {
    pub fn new(width: i64, height: i64, quality: f64, pattern: u8) -> Self {
        Self { width, height, quality, pattern, p3: false, seed: 2_463_534_242, length: None }
    }

    pub fn pixels(self) -> Vec<u8> {
        if let Some(len) = self.length {
            return vec![255; len];
        }
        let (w, h) = (self.width, self.height);
        let mut seed = self.seed;
        let r = w.min(h) * 3 / 8 + 1;
        let mut pixels = Vec::with_capacity((w * h * 4) as usize);
        for y in 0..h {
            for x in 0..w {
                let n = i64::from(noise(&mut seed));
                let inside = 4 * r * r - (x * 2 - w).pow(2) - (y * 2 - h).pow(2);
                let tile = (x / 8 + y / 8) % 2;
                let a = match self.pattern {
                    1 | 9 => {
                        if inside > 0 {
                            255
                        } else {
                            0
                        }
                    }
                    2 | 8 => (inside * 255 / (r * r * 2)).clamp(0, 255),
                    3 | 11 => n >> 24,
                    4 => 0,
                    5 | 10 => (x / 5 + y / 7) % 6 * 51,
                    12 => (x * 3 + y * 5) % 256,
                    13 => (x + y) % 2 * 255,
                    17 => (x + y / 2) % 256,
                    _ => 255,
                };
                let rgb = match self.pattern {
                    0..=5 => [x * 255 / w, y * 255 / h, (n & 31) + tile * 200],
                    6 => [37, 115, 173],
                    7 | 11 => [n & 255, n >> 8 & 255, n >> 16 & 255],
                    8 | 12 => [x * 255 / w, y * 255 / h, (x + y) * 255 / (w + h)],
                    9 => [if (x % 7 < 2 || y % 11 == 1) && x % 31 < 23 { 20 } else { 241 }; 3],
                    10 | 13 => [tile * 255, (x / 3 % 2) * 255, (y / 5 % 2) * 255],
                    14 => array::from_fn(|i| ((x * (i as i64 + 1) + y) / 5 + (n & 15)) % 256),
                    16 | 17 => [x * 200 / w, y * 200 / h, (x + y) * 200 / (w + h)]
                        .map(|c| c + (x / 73 + y / 29) % 3 * 17 + (n & 15)),
                    _ => {
                        pixels.extend_from_slice(&(n as u32).to_le_bytes());
                        continue;
                    }
                };
                pixels.extend_from_slice(&rgb.map(|c| (c * a / 255) as u8));
                pixels.push(a as u8);
            }
        }
        pixels
    }
}

pub fn corpus() -> Vec<Case> {
    let mut cases = Vec::new();
    for (w, h, p, q) in [
        (1, 1, 0, 90),
        (1, 1, 4, 90),
        (16, 16, 2, 90),
        (17, 33, 1, 90),
        (33, 17, 3, 90),
        (48, 40, 5, 90),
        (96, 80, 0, 90),
        (96, 80, 2, 90),
        (70, 50, 4, 90),
        (64, 64, 3, 100),
        (64, 64, 0, 100),
        (90, 60, 1, 50),
        (90, 60, 0, 0),
        (300, 2, 1, 90),
        (40, 30, 2, 90),
    ] {
        cases.push(Case::new(w, h, q.into(), p));
    }
    for p in 1..=5 {
        cases.push(Case::new(128, 96, 90., p))
    }
    let mut seed = 2_463_534_242;
    for h in 1..=16 {
        for w in 1..=16 {
            for pattern in 6..=13 {
                for q in [0., 1., 25., 50., 74.99, 75., 90., 98., 98.01, 100.] {
                    cases.push(Case { seed: noise(&mut seed), ..Case::new(w, h, q, pattern) });
                }
            }
        }
    }
    for q in 0..=100 {
        for pattern in [0, 3, 7, 12, 14, 15] {
            let w = i64::from(noise(&mut seed) % 93 + 17);
            let h = i64::from(noise(&mut seed) % 79 + 17);
            cases.push(Case { seed: noise(&mut seed), ..Case::new(w, h, q.into(), pattern) });
        }
    }
    for (w, h) in [(1, 16383), (16383, 1), (16383, 17), (5, 8193), (257, 259), (509, 503), (512, 512), (2048, 2048)] {
        for pattern in [6, 12, 14] {
            cases.push(Case::new(w, h, 90., pattern))
        }
    }
    for (w, h) in [(0, 4), (4, 0), (-4, -4), (4, 5), (i64::MAX, i64::MAX), (i64::MAX, 4), (16383, 16383)] {
        cases.push(Case { length: Some(64), ..Case::new(w, h, 90., 6) });
    }
    for (w, h) in [(16384, 1), (1, 16384), (2049, 2048), (397, 10565)] {
        cases.push(Case { length: Some((w * h * 4) as usize), ..Case::new(w, h, 90., 6) });
    }
    let valid = Case::new(4, 4, 90., 6);
    for quality in [-1., 100.5, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        cases.push(Case { quality, ..valid });
    }
    for length in [0, 63, 65] {
        cases.push(Case { length: Some(length), ..valid })
    }
    cases.push(Case { p3: true, ..valid });
    cases
}
