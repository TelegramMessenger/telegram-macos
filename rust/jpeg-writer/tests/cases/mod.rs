use telegram_jpeg_writer::{
    encode,
    photo::{self, Layout},
};

#[derive(Clone, Copy, Debug)]
pub enum Mode {
    Bgrx,
    Rgba,
    Baseline,
    Srgb,
    P3,
    Custom,
}

#[derive(Clone, Copy, Debug)]
pub struct Case {
    pub width: i64,
    pub height: i64,
    pub quality: f64,
    pub mode: Mode,
    pub pattern: u8,
    pub seed: u32,
    pub length: Option<usize>,
    pub profile_len: usize,
}

pub fn noise(index: usize) -> u8 {
    let mixed = (index as u32 + 1).wrapping_mul(2_654_435_761);
    (mixed ^ (mixed >> 15)).wrapping_mul(2_246_822_519 >> 21) as u8
}

impl Case {
    pub fn new(width: i64, height: i64, quality: f64, mode: Mode, pattern: u8) -> Self {
        Self { width, height, quality, mode, pattern, seed: 0, length: None, profile_len: 0 }
    }

    pub fn pixels(&self) -> Vec<u8> {
        if let Some(len) = self.length {
            return vec![77; len];
        }
        let w = self.width as usize;
        let h = self.height as usize;
        let mut out = Vec::with_capacity(w * h * 4);
        for y in 0..h {
            for x in 0..w {
                let index = y * w + x;
                let alpha = match self.pattern {
                    0..=8 => x as u8,
                    9 => noise(index + self.seed as usize),
                    10 => ((x / 3 + y / 5) % 2 * 255) as u8,
                    11 => ((x * 31 + y * 7) % 256) as u8,
                    _ => 255,
                };
                for c in 0..3 {
                    let n = noise(index + c * 7919 + self.seed as usize);
                    let value = match self.pattern {
                        0 => n,
                        1 => [200, 30, 90][c],
                        2 => {
                            let v = (x * (c + 2) + y * 3) % 256;
                            if v < 128 { (v * 2) as u8 } else { (511 - v * 2) as u8 }
                        }
                        3 => ((x / 3 + y / 5 + c) % 2 * 255) as u8,
                        4 => {
                            if (x * 7 + y * 31) % 211 == c {
                                255
                            } else {
                                40
                            }
                        }
                        5 => ((x + y) / 4 % 128) as u8 + n % 32,
                        6 => {
                            if (x + y) % 2 == (x / 8 + y / 8 * c) % 2 {
                                0
                            } else {
                                255
                            }
                        }
                        7 => (x % 8 * 3 + y % 8 * 3) as u8,
                        8 => [[0, 52, 184], [0, 62, 229], [20, 193, 2], [0, 183, 27]][x / 16 % 4][2 - c],
                        9..=11 => (u16::from(n) * u16::from(alpha) / 255) as u8,
                        12 => noise(index * 4 + c),
                        13 => noise(index),
                        14 | 15 if index == 0 => {
                            if self.pattern == 14 {
                                132
                            } else {
                                124
                            }
                        }
                        14 | 15 => 128,
                        _ => n,
                    };
                    out.push(value)
                }
                out.push(alpha)
            }
        }
        out
    }

    pub fn profile(&self) -> Vec<u8> {
        match self.mode {
            Mode::Srgb => include_bytes!("../srgb.icc").to_vec(),
            Mode::P3 => include_bytes!("../p3.icc").to_vec(),
            Mode::Custom => {
                let mut data = vec![0x32; self.profile_len];
                if data.len() >= 3 {
                    data[self.profile_len - 3..].copy_from_slice(&[0x10, 0x20, 0x30])
                }
                data
            }
            _ => Vec::new(),
        }
    }

    pub fn write(&self, pixels: &[u8], profile: &[u8]) -> Option<Vec<u8>> {
        let (w, h, q) = (self.width, self.height, self.quality);
        match self.mode {
            Mode::Bgrx => photo::encode(w, h, pixels, q as f32, Layout::Bgrx),
            Mode::Rgba => photo::encode(w, h, pixels, q as f32, Layout::PremultipliedRgba),
            Mode::Baseline => encode(w, h, pixels, q, None),
            _ => encode(w, h, pixels, q, Some(profile)),
        }
    }
}

pub fn corpus() -> Vec<Case> {
    use Mode::*;
    let mut cases = vec![];
    for (w, h, q, mode, pattern) in [
        (1, 1, 0.83, Bgrx, 0),
        (1, 1, 1.0, Bgrx, 1),
        (8, 8, 1.0, Bgrx, 0),
        (9, 17, 0.5, Bgrx, 0),
        (16, 16, 0.83, Bgrx, 2),
        (17, 33, 0.29, Bgrx, 3),
        (40, 1, 0.92, Bgrx, 2),
        (1, 40, 0.6, Bgrx, 3),
        (67, 45, 0.83, Bgrx, 0),
        (48, 32, 1.0, Bgrx, 0),
        (101, 77, 0.83, Bgrx, 2),
        (99, 50, 0.0, Bgrx, 2),
        (64, 64, 1.0, Bgrx, 3),
        (200, 120, 0.2, Bgrx, 1),
        (130, 95, 0.99, Bgrx, 2),
        (240, 135, 0.83, Bgrx, 5),
        (175, 90, 1.0, Bgrx, 5),
        (300, 200, 0.83, Bgrx, 4),
        (129, 131, 1.0, Bgrx, 4),
        (160, 96, 0.83, Bgrx, 6),
        (90, 58, 1.0, Bgrx, 6),
        (160, 90, 0.95, Bgrx, 0),
        (131, 119, 0.7, Bgrx, 0),
        (176, 176, 0.83, Bgrx, 7),
        (64, 16, 1.0, Bgrx, 8),
        (240, 135, 0.83, Rgba, 5),
        (129, 131, 1.0, Rgba, 4),
        (160, 90, 0.95, Rgba, 0),
        (640, 40, 1.0, Rgba, 1),
        (17, 9, 0.1, Baseline, 12),
        (9, 10, 0.83, Baseline, 13),
        (8, 8, 1., Baseline, 14),
        (8, 8, 1., Baseline, 15),
        (1, 1, 1., Srgb, 14),
        (2, 1, 0.7, P3, 9),
    ] {
        cases.push(Case::new(w, h, q, mode, pattern))
    }
    let mut seed = 271828u32;
    for w in 1..=16 {
        for h in 1..=16 {
            for mode in [Bgrx, Rgba, Baseline, Srgb] {
                for pattern in [1, 2, 3, 9, 10] {
                    for q in [0., 0.29, 0.83, 1.] {
                        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                        cases.push(Case { seed: seed >> 2, ..Case::new(w, h, q, mode, pattern) });
                    }
                }
            }
        }
    }
    for q in 0..=100 {
        for mode in [Bgrx, Rgba, Baseline, P3] {
            for pattern in [0, 9, 11, 16] {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                let (w, h) = (17 + i64::from(seed % 67), 17 + i64::from((seed >> 10) % 85));
                cases.push(Case { seed: seed >> 2, ..Case::new(w, h, f64::from(q) / 100., mode, pattern) });
            }
        }
    }
    for (w, h) in [(65500, 1), (1, 65500), (257, 255), (640, 480)] {
        for mode in [Bgrx, Rgba, Baseline] {
            cases.push(Case::new(w, h, 0.9, mode, 5))
        }
    }
    for profile_len in [0, 127, 128, 65519, 65522, 65519 * 2, 65519 * 255, 65519 * 255 + 1] {
        cases.push(Case { profile_len, ..Case::new(2, 1, 0.7, Custom, 9) });
    }
    for mode in [Bgrx, Rgba, Baseline] {
        for q in [-5., 0.005, 0.839, 0.84, 0.9999, 40., f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            cases.push(Case::new(24, 24, q, mode, 2));
        }
        for (w, h) in [
            (0, 1),
            (1, 0),
            (-1, 4),
            (65501, 1),
            (1, 65501),
            (65500, 8197),
            (i64::MAX, 1),
            (1, i64::MAX),
            (8, 8),
            (8, 20),
        ] {
            cases.push(Case { length: Some(if h == 20 { 639 } else { 0 }), ..Case::new(w, h, 0.8, mode, 0) });
        }
    }
    cases
}
