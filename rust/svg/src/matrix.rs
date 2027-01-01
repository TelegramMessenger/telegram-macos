use crate::number::{Reach, in_pixels, next_number, number, starts_number};
use crate::scan::{find_byte, skip, starts};
use std::f32::consts::PI;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Matrix {
    pub a: f32,
    pub b: f32,
    pub c: f32,
    pub d: f32,
    pub x: f32,
    pub y: f32,
}

impl Matrix {
    pub const IDENTITY: Self = Self::new(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

    pub const fn new(a: f32, b: f32, c: f32, d: f32, x: f32, y: f32) -> Self {
        Self { a, b, c, d, x, y }
    }

    pub fn moved(x: f32, y: f32) -> Self {
        Self::new(1.0, 0.0, 0.0, 1.0, x, y)
    }

    pub(crate) fn rotation(degrees: f32) -> Self {
        let (sine, cosine) = sine_and_cosine(degrees / 180.0 * PI);
        Self::new(cosine, sine, -sine, cosine, 0.0, 0.0)
    }

    pub fn followed_by(&self, s: &Self) -> Self {
        Self {
            a: self.a * s.a + self.b * s.c,
            b: self.a * s.b + self.b * s.d,
            c: self.c * s.a + self.d * s.c,
            d: self.c * s.b + self.d * s.d,
            x: self.x * s.a + self.y * s.c + s.x,
            y: self.x * s.b + self.y * s.d + s.y,
        }
    }

    pub fn around(&self, [x, y]: [f32; 2]) -> Self {
        Self::moved(-x, -y).followed_by(self).followed_by(&Self::moved(x, y))
    }

    pub fn point(&self, x: f32, y: f32) -> (f32, f32) {
        (x * self.a + y * self.c + self.x, x * self.b + y * self.d + self.y)
    }

    pub fn vector(&self, x: f32, y: f32) -> (f32, f32) {
        (x * self.a + y * self.c, x * self.b + y * self.d)
    }

    pub fn average_scale(&self) -> f32 {
        ((self.a * self.a + self.c * self.c).sqrt() + (self.b * self.b + self.d * self.d).sqrt()) * 0.5
    }

    pub fn parse(text: &[u8], font_size: f32, view: [f32; 2]) -> Self {
        Self::read::<false>(text, font_size, view).unwrap_or(Self::IDENTITY)
    }

    pub fn of_a_paint(text: &[u8], font_size: f32, view: [f32; 2]) -> Self {
        Self::read::<true>(text, font_size, view).unwrap_or(Self::IDENTITY)
    }

    fn read<const IS_EXACT: bool>(text: &[u8], font_size: f32, view: [f32; 2]) -> Option<Self> {
        let mut result = Self::IDENTITY;
        let mut index = 0;
        while index < text.len() {
            let Some(kind) = Kind::at(text, index) else {
                index += 1;
                continue;
            };
            let Some(open) = find_byte(text, index, b'(') else {
                break;
            };
            let Some(end) = find_byte(text, open, b')') else {
                break;
            };
            let mut values = [0.0; 6];
            let convert = |index, value, unit: &[u8]| kind.convert(index, value, unit, font_size, view);
            let count = arguments(&text[..end], open, &mut values[..kind.limit()], convert);
            if IS_EXACT && count > kind.limit() {
                return None;
            }
            if let Some(step) = kind.step(&values[..count.min(kind.limit())]) {
                result = step.followed_by(&result);
            }
            index = end;
        }
        Some(result)
    }
}

pub fn sine_and_cosine(angle: f32) -> (f32, f32) {
    (angle.sin(), angle.cos())
}

fn arguments(text: &[u8], mut place: usize, values: &mut [f32], convert: impl Fn(usize, f32, &[u8]) -> f32) -> usize {
    let mut count = 0;
    while let Some(&byte) = text.get(place) {
        if !starts_number(byte) {
            place += 1;
            continue;
        }
        let value = number(next_number(text, &mut place)) as f32;
        if let Some(free) = values.get_mut(count) {
            let end = skip(text, place, |b| b.is_ascii_alphabetic() || b == b'%');
            *free = convert(count, value, &text[place..end]);
            place = end;
        }
        count += 1;
    }
    count
}

#[derive(Clone, Copy)]
enum Kind {
    Matrix,
    Translate,
    TranslateY,
    Scale,
    ScaleX,
    ScaleY,
    Rotate,
    SkewX,
    SkewY,
}

impl Kind {
    fn at(text: &[u8], index: usize) -> Option<Self> {
        let (word, kind): (&[u8], _) = match text.get(index..index + 5)? {
            b"matri" => (b"matrix", Self::Matrix),
            b"trans" if text.get(index + 9) == Some(&b'Y') => (b"translateY", Self::TranslateY),
            b"trans" => (b"translate", Self::Translate),
            b"scale" if text.get(index + 5) == Some(&b'X') => (b"scaleX", Self::ScaleX),
            b"scale" if text.get(index + 5) == Some(&b'Y') => (b"scaleY", Self::ScaleY),
            b"scale" => (b"scale", Self::Scale),
            b"rotat" => (b"rotate", Self::Rotate),
            b"skewX" => (b"skewX", Self::SkewX),
            b"skewY" => (b"skewY", Self::SkewY),
            _ => return None,
        };
        starts(text, index, word).then_some(kind)
    }

    fn convert(self, index: usize, value: f32, unit: &[u8], font_size: f32, view: [f32; 2]) -> f32 {
        match self {
            Self::Rotate | Self::SkewX | Self::SkewY if index == 0 => {
                crate::color::degrees(f64::from(value), unit) as f32
            }
            Self::Scale | Self::ScaleX | Self::ScaleY if unit == b"%" => value / 100.0,
            Self::Translate => in_pixels(value, unit, font_size, Reach::of(view[index])),
            Self::TranslateY => in_pixels(value, unit, font_size, Reach::of(view[1])),
            _ => value,
        }
    }

    fn limit(self) -> usize {
        match self {
            Self::Matrix => 6,
            Self::Rotate => 3,
            Self::Translate | Self::Scale => 2,
            Self::SkewX | Self::SkewY | Self::TranslateY | Self::ScaleX | Self::ScaleY => 1,
        }
    }

    fn step(self, values: &[f32]) -> Option<Matrix> {
        match (self, values) {
            (Self::Matrix, &[a, b, c, d, x, y]) => Some(Matrix::new(a, b, c, d, x, y)),
            (Self::Translate, &[x]) => Some(Matrix::moved(x, 0.0)),
            (Self::Translate, &[x, y]) => Some(Matrix::moved(x, y)),
            (Self::Scale, &[x]) => Some(Matrix::new(x, 0.0, 0.0, x, 0.0, 0.0)),
            (Self::Scale, &[x, y]) => Some(Matrix::new(x, 0.0, 0.0, y, 0.0, 0.0)),
            (Self::TranslateY, &[y]) => Some(Matrix::moved(0.0, y)),
            (Self::ScaleX, &[x]) => Some(Matrix::new(x, 0.0, 0.0, 1.0, 0.0, 0.0)),
            (Self::ScaleY, &[y]) => Some(Matrix::new(1.0, 0.0, 0.0, y, 0.0, 0.0)),
            (Self::Rotate, &[angle]) => Some(Matrix::IDENTITY.followed_by(&Matrix::rotation(angle))),
            (Self::Rotate, &[angle, x, ref rest @ ..]) => {
                let y = rest.first().copied().unwrap_or(0.0);
                Some(
                    Matrix::IDENTITY
                        .followed_by(&Matrix::moved(-x, -y))
                        .followed_by(&Matrix::rotation(angle))
                        .followed_by(&Matrix::moved(x, y)),
                )
            }
            (Self::SkewX, &[angle]) => {
                let slant = (angle / 180.0 * PI).tan();
                Some(Matrix::new(1.0, 0.0, slant, 1.0, 0.0, 0.0))
            }
            (Self::SkewY, &[angle]) => {
                let slant = (angle / 180.0 * PI).tan();
                Some(Matrix::new(1.0, slant, 0.0, 1.0, 0.0, 0.0))
            }
            _ => None,
        }
    }
}
