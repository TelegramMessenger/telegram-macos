use crate::color::{Color, from_hsb, max, min};
use std::ops::Deref;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shade {
    pub color: Color,
    pub is_generic: bool,
}

impl Deref for Shade {
    type Target = Color;

    fn deref(&self) -> &Color {
        &self.color
    }
}

impl From<Color> for Shade {
    fn from(color: Color) -> Shade {
        Shade { color, is_generic: false }
    }
}

impl Shade {
    pub const BLACK: Shade = Shade::gray(0.0);
    pub const WHITE: Shade = Shade::gray(1.0);

    const fn gray(level: f64) -> Shade {
        Shade { color: Color { red: level, green: level, blue: level, alpha: 1.0 }, is_generic: false }
    }

    pub fn hsb_color(hue: f64, saturation: f64, brightness: f64, alpha: f64) -> Shade {
        from_hsb(hue, saturation, brightness, alpha).into()
    }

    pub fn with_alpha(self, alpha: f64) -> Shade {
        Shade { color: Color { alpha, ..self.color }, ..self }
    }

    pub fn multiplied(&self, hue: f64, saturation: f64, brightness: f64) -> Shade {
        let own = self.hsb();
        Shade::hsb_color(min(1.0, own.0 * hue), min(1.0, own.1 * saturation), min(1.0, own.2 * brightness), self.alpha)
    }

    pub fn darker(&self, amount: f64) -> Shade {
        self.color.darker(amount).into()
    }

    pub(crate) fn is_close_to(&self, other: &Shade) -> bool {
        let (own, other) = (self.hsb(), other.hsb());
        (own.0 + own.1 + own.2 - other.0 - other.1 - other.2).abs() < 0.005
    }

    pub(crate) fn readable(&self) -> Shade {
        if self.lightness() > 0.7 { Shade::BLACK } else { Shade::WHITE }
    }

    pub fn blended(&self, fraction: f64, other: &Shade) -> Shade {
        if self == other {
            return *self;
        }
        let (from, to) = (self.generic(), other.generic());
        let mix = |from: f64, to: f64| from + (to - from) * fraction;
        let color = Color {
            red: mix(from[0], to[0]),
            green: mix(from[1], to[1]),
            blue: mix(from[2], to[2]),
            alpha: mix(self.alpha, other.alpha),
        };
        Shade { color, is_generic: true }
    }

    fn generic(&self) -> [f64; 3] {
        if self.is_generic { self.channels() } else { encode(self.channels()) }
    }

    pub fn standard(&self) -> [f64; 3] {
        if self.is_generic { decode(self.channels()) } else { self.channels() }
    }

    pub fn hex(&self) -> String {
        let [red, green, blue] = self.standard().map(|level| (max(0.0, min(1.0, level)) * 255.0).round() as u8);
        let alpha = if self.alpha < 1.0 { format!(":{:.2}", max(self.alpha, 0.0)) } else { String::new() };
        format!("#{red:02x}{green:02x}{blue:02x}{alpha}")
    }
}

type Matrix = [[f64; 3]; 3];

const FROM_STANDARD: Matrix =
    [[0.9748597, 0.0272937, -0.0021534], [-0.0200081, 1.0542304, -0.0342223], [0.0016837, 0.0015554, 0.9967609]];
const TO_STANDARD: Matrix = inverse(FROM_STANDARD);

fn encode(rgb: [f64; 3]) -> [f64; 3] {
    let linear = |value: f64| if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) };
    apply(FROM_STANDARD, rgb.map(linear)).map(|value| min(value * 16.0, value.powf(1.0 / 1.8)))
}

fn decode(rgb: [f64; 3]) -> [f64; 3] {
    apply(TO_STANDARD, rgb.map(|value| max(value / 16.0, value.powf(1.8))))
        .map(|value| if value <= 0.0031308 { value * 12.92 } else { 1.055 * value.powf(1.0 / 2.4) - 0.055 })
}

fn apply(matrix: Matrix, by: [f64; 3]) -> [f64; 3] {
    matrix.map(|row| min(1.0, max(0.0, row[0] * by[0] + row[1] * by[1] + row[2] * by[2])))
}

const fn inverse(of: Matrix) -> Matrix {
    let determinant = of[0][0] * minor(of, 0, 0) + of[0][1] * minor(of, 0, 1) + of[0][2] * minor(of, 0, 2);
    let mut result = [[0.0; 3]; 3];
    let mut at = 0;
    while at < 9 {
        result[at / 3][at % 3] = minor(of, at % 3, at / 3) / determinant;
        at += 1;
    }
    result
}

const fn minor(of: Matrix, row: usize, column: usize) -> f64 {
    let (a, b, c, d) = ((row + 1) % 3, (row + 2) % 3, (column + 1) % 3, (column + 2) % 3);
    of[a][c] * of[b][d] - of[a][d] * of[b][c]
}
