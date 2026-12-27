mod blends;
mod compact;
mod crowds;
mod letters;
mod shapes;

use path_raster::Contours;
use std::path::PathBuf;

pub use shapes::Case;

pub type Answer = fn(u64) -> String;

pub const KINDS: [(&str, Answer); 6] = [
    ("shapes", |seed| Case::new(seed).answer()),
    ("crowds", crowds::answer),
    ("letters", letters::real),
    ("damaged", letters::damaged),
    ("compact", compact::answer),
    ("blends", blends::answer),
];

pub fn repository(path: &str) -> PathBuf {
    [env!("CARGO_MANIFEST_DIR"), "..", "..", path].iter().collect()
}

pub fn angles() -> String {
    let mut digest = Digest::default();
    for step in 0..40000 {
        let angle = (f64::from(step) - 20000.0) / 3183.0;
        digest.add_double(angle.sin());
        digest.add_double(angle.cos());
        digest.add_double(((f64::from(step) - 20000.0) / 20000.0).acos());
    }
    digest.text()
}

pub fn words(values: impl IntoIterator<Item = usize>) -> Vec<u8> {
    values.into_iter().flat_map(|value| (value as u16).to_be_bytes()).collect()
}

pub fn longs(values: impl IntoIterator<Item = usize>) -> Vec<u8> {
    values.into_iter().flat_map(|value| (value as u32).to_be_bytes()).collect()
}

pub struct Random(pub u64);

impl Random {
    pub fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    pub fn below(&mut self, limit: usize) -> usize {
        (self.next() % limit as u64) as usize
    }

    pub fn byte(&mut self) -> u8 {
        self.below(256) as u8
    }

    pub fn unit(&mut self) -> f64 {
        (self.next() >> 11) as f64 / 9_007_199_254_740_992.0
    }

    pub fn damage(&mut self, bytes: &mut Vec<u8>, limit: usize) {
        for _ in 0..1 + self.below(3) {
            if bytes.is_empty() {
                continue;
            }
            let index = self.below(bytes.len().min(limit));
            bytes[index] = self.byte();
        }
        if self.below(6) == 0 {
            bytes.truncate(self.below(bytes.len() + 1));
        }
    }
}

pub struct Digest(u64);

impl Default for Digest {
    fn default() -> Self {
        Self(0x6A09_E667_F3BC_C908)
    }
}

impl Digest {
    pub fn add(&mut self, word: u64) {
        self.0 = (self.0 ^ word).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        self.0 ^= self.0 >> 32;
    }

    pub fn add_int(&mut self, value: Option<usize>) {
        self.add(value.map_or(u64::MAX, |value| value as u64));
    }

    pub fn add_double(&mut self, value: f64) {
        self.add(if value.is_nan() { 0x7FF8_0000_0000_0000 } else { value.to_bits() });
    }

    pub fn add_float(&mut self, value: f32) {
        self.add(u64::from(if value.is_nan() { 0x7FC0_0000 } else { value.to_bits() }));
    }

    pub fn add_contours(&mut self, contours: &Contours) {
        self.add(contours.len() as u64);
        for contour in contours.iter() {
            self.add(contour.len() as u64);
            for point in contour {
                self.add_double(point[0]);
                self.add_double(point[1]);
            }
        }
    }

    pub fn text(&self) -> String {
        format!("{:08x}", (self.0 ^ (self.0 >> 29)) as u32)
    }
}
