use std::f64::consts::PI;
use std::sync::OnceLock;

/// Swift's `min`, `max`: which of two equal or unordered numbers comes back matters.
pub fn min(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

pub fn max(first: f64, second: f64) -> f64 {
    if second >= first { second } else { first }
}

pub fn clamped(value: f64) -> f64 {
    min(max(value, 0.0), 1.0)
}

/// The sRGB decoding of every byte value, computed once with the same expression as the direct evaluation.
static LINEAR: OnceLock<[f64; 256]> = OnceLock::new();

#[derive(Clone, Copy)]
pub struct Oklch {
    pub l: f64,
    pub c: f64,
    pub h: f64,
}

impl Oklch {
    pub fn from_rgb(rgb: u32) -> Self {
        let table = LINEAR.get_or_init(|| {
            std::array::from_fn(|byte| {
                let c = byte as f64 / 255.0;
                if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
            })
        });
        let linear = |value: u32| table[(value & 0xff) as usize];
        let (r, g, b) = (linear(rgb >> 16), linear(rgb >> 8), linear(rgb));
        let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
        let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
        let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
        let mut h = bb.atan2(a) * 180.0 / PI;
        if h < 0.0 {
            h += 360.0;
        }
        Self { l: lightness, c: (a * a + bb * bb).sqrt(), h }
    }

    fn linear_rgb(self) -> [f64; 3] {
        let (a, b) = (self.c * (self.h * PI / 180.0).cos(), self.c * (self.h * PI / 180.0).sin());
        let l = (self.l + 0.3963377774 * a + 0.2158037573 * b).powf(3.0);
        let m = (self.l - 0.1055613458 * a - 0.0638541728 * b).powf(3.0);
        let s = (self.l - 0.0894841775 * a - 1.2914855480 * b).powf(3.0);
        [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
    }

    fn in_gamut(self) -> bool {
        self.linear_rgb().iter().all(|channel| (-0.0005..=1.0005).contains(channel))
    }

    pub fn rgb(self) -> u32 {
        let mut value = self;
        value.l = min(max(value.l, 0.0), 1.0);
        let (mut low, mut high) = (0.0, value.c);
        if !value.in_gamut() {
            for _ in 0..24 {
                value.c = (low + high) / 2.0;
                if value.in_gamut() {
                    low = value.c;
                } else {
                    high = value.c;
                }
            }
            value.c = low;
        }
        let encode = |channel: f64| {
            let c = clamped(channel);
            let gamma = if c <= 0.0031308 { 12.92 * c } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 };
            (gamma * 255.0).round() as u32
        };
        let [r, g, b] = value.linear_rgb();
        encode(r) << 16 | encode(g) << 8 | encode(b)
    }

    pub fn rotated(self, degrees: f64) -> Self {
        let mut h = (self.h + degrees) % 360.0;
        if h < 0.0 {
            h += 360.0;
        }
        Self { h, ..self }
    }
}
