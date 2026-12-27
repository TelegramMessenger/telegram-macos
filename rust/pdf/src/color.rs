use crate::{
    Dict, File, Object,
    budget::{Budget, nearest},
    function::{Function, bounded},
};
use std::array;

pub type Color = [f32; 4];

pub enum ColorSpace<'a> {
    Gray,
    Rgb,
    Cmyk,
    Lab([f64; 4]),
    CalGray(f64),
    CalRgb { gamma: [f64; 3], matrix: Option<Box<[f64; 9]>> },
    Indexed(Box<Palette<'a>>),
    Tint(Box<Tint<'a>>),
    Pattern(Option<Box<Self>>),
}

pub struct Palette<'a> {
    base: ColorSpace<'a>,
    table: Vec<u8>,
    highest: i64,
}

pub struct Tint<'a> {
    base: ColorSpace<'a>,
    function: Function<'a>,
    count: usize,
    none: bool,
}

fn rgb(red: f64, green: f64, blue: f64) -> Color {
    fn channel(value: f64) -> f32 {
        if value < 1.0 { value as f32 } else { 1.0 }
    }
    [channel(red), channel(green), channel(blue), 1.0]
}

fn transfer(value: f64) -> f64 {
    if value <= 0.0031308 {
        12.92 * if value >= 0.0 { value } else { 0.0 }
    } else {
        1.055 * value.powf(1.0 / 2.4) - 0.055
    }
}

fn xyz(x: f64, y: f64, z: f64) -> Color {
    let red = 3.2406 * x - 1.5372 * y - 0.4986 * z;
    let green = -0.9689 * x + 1.8758 * y + 0.0415 * z;
    let blue = 0.0557 * x - 0.204 * y + 1.057 * z;
    rgb(transfer(red), transfer(green), transfer(blue))
}

fn calibrated_gray(value: f64, gamma: f64) -> Color {
    let light = transfer(value.powf(gamma));
    rgb(light, light, light)
}

const INKS: [[f64; 3]; 16] = {
    let levels = [
        [255, 255, 255],
        [0, 174, 239],
        [236, 0, 140],
        [46, 49, 146],
        [255, 242, 0],
        [0, 166, 81],
        [237, 28, 36],
        [54, 54, 57],
    ];
    let black = [35.0 / 255.0, 31.0 / 255.0, 32.0 / 255.0];
    let mut inks = [[0.0; 3]; 16];
    let mut i = 0;
    while i < 8 {
        let mut j = 0;
        while j < 3 {
            inks[i][j] = levels[i][j] as f64 / 255.0;
            inks[i + 8][j] = inks[i][j] * black[j];
            j += 1;
        }
        i += 1;
    }
    inks
};

impl<'a> ColorSpace<'a> {
    pub fn read(object: Option<&Object<'a>>, resources: &Dict<'a>, file: &mut File<'a>) -> Option<Self> {
        Self::parse(object, resources, file, 0)
    }

    fn parse(object: Option<&Object<'a>>, resources: &Dict<'a>, file: &mut File<'a>, depth: usize) -> Option<Self> {
        if depth >= 8 || !file.budget.spend(256) {
            return None;
        }
        let values = match file.resolve(object) {
            Object::Name(name) => {
                return Some(match name.text() {
                    "DeviceGray" | "G" | "CalGray" => Self::Gray,
                    "DeviceRGB" | "RGB" | "CalRGB" => Self::Rgb,
                    "DeviceCMYK" | "CMYK" => Self::Cmyk,
                    "Pattern" => Self::Pattern(None),
                    name => {
                        let spaces = file.dictionary(resources.get("ColorSpace"))?;
                        return Self::parse(Some(spaces.get(name)?), &Dict::default(), file, depth + 1);
                    }
                });
            }
            Object::Array(values) => values,
            _ => return None,
        };
        let family = file.name(values.first())?;
        let inner = |i: usize, file: &mut File<'a>| Self::parse(Some(values.get(i)?), resources, file, depth + 1);
        Some(match family.text() {
            "ICCBased" => {
                let profile = file.stream(values.get(1))?;
                let dict = &profile.dictionary;
                if let Some(lab @ Self::Lab(_)) = Self::parse(dict.get("Alternate"), resources, file, depth + 1) {
                    return Some(lab);
                }
                match file.integer(dict.get("N"))? {
                    1 => Self::Gray,
                    3 => Self::Rgb,
                    4 => Self::Cmyk,
                    _ => return None,
                }
            }
            "CalRGB" | "CalGray" => {
                let settings = file.dictionary(values.get(1)).unwrap_or_default();
                let gray = family.text() == "CalGray";
                let Some(white) =
                    file.numbers(settings.get("WhitePoint")).filter(|w| w.len() >= 3 && w.iter().all(|&x| x > 0.0))
                else {
                    return Some(if gray { Self::Gray } else { Self::Rgb });
                };
                if gray {
                    return Some(Self::CalGray(file.number(settings.get("Gamma")).unwrap_or(1.0)));
                }
                let gamma =
                    file.numbers(settings.get("Gamma")).and_then(|v| v.first_chunk().copied()).unwrap_or([1.0; 3]);
                let mut matrix = file
                    .numbers(settings.get("Matrix"))
                    .filter(|m| m.len() >= 9)
                    .unwrap_or_else(|| vec![1., 0., 0., 0., 1., 0., 0., 0., 1.]);
                for (i, x) in matrix.iter_mut().enumerate() {
                    *x /= white[i % 3];
                }
                Self::CalRgb { gamma, matrix: matrix.into_boxed_slice().try_into().ok() }
            }
            "Lab" => {
                let settings = file.dictionary(values.get(1)).unwrap_or_default();
                let range = file.numbers(settings.get("Range")).and_then(|v| v.first_chunk().copied());
                Self::Lab(range.unwrap_or([-100., 100., -100., 100.]))
            }
            "Indexed" | "I" => {
                let base = inner(1, file)?;
                if base.components() == 0 || values.len() < 4 {
                    return None;
                }
                let highest = file.integer(values.get(2))?.clamp(0, 255);
                let limit = 256 * base.components();
                let table = if let Some(bytes) = file.stream(values.get(3)).and_then(|s| file.data(&s)) {
                    bytes[..limit.min(bytes.len())].to_vec()
                } else {
                    let value = file.resolve(values.get(3));
                    let bytes = value.string().unwrap_or_default();
                    bytes[..limit.min(bytes.len())].to_vec()
                };
                Self::Indexed(Box::new(Palette { base, table, highest }))
            }
            "Separation" | "DeviceN" => {
                let base = inner(2, file)?;
                if base.components() == 0 || values.len() < 4 {
                    return None;
                }
                let function = Function::read(values.get(3), file)?;
                let (count, none) = if let Some(names) = file.array(values.get(1)) {
                    names
                        .iter()
                        .filter_map(|name| file.name(Some(name)))
                        .fold((0, true), |(count, none), name| (count + 1, none && name.text() == "None"))
                } else {
                    (1, file.name(values.get(1)).as_deref() == Some(b"None"))
                };
                if !(1..=32).contains(&count) || function.outputs() < base.components() {
                    return None;
                }
                Self::Tint(Box::new(Tint { base, function, count, none }))
            }
            "Pattern" => Self::Pattern(inner(1, file).map(Box::new)),
            _ => return Self::parse(Some(&Object::Name(family)), resources, file, depth + 1),
        })
    }

    pub fn components(&self) -> usize {
        match self {
            Self::Gray | Self::CalGray(_) | Self::Indexed(_) => 1,
            Self::Rgb | Self::Lab(_) | Self::CalRgb { .. } => 3,
            Self::Cmyk => 4,
            Self::Tint(tint) => tint.count,
            Self::Pattern(_) => 0,
        }
    }

    pub fn cost(&self) -> usize {
        match self {
            Self::Gray | Self::Rgb | Self::Pattern(_) => 8,
            Self::Cmyk | Self::Lab(_) | Self::CalGray(_) | Self::CalRgb { .. } => 48,
            Self::Indexed(palette) => 16 + palette.base.cost(),
            Self::Tint(tint) => 16 + tint.base.cost(),
        }
    }

    pub fn start(&self) -> Vec<f64> {
        match self {
            Self::Cmyk => vec![0., 0., 0., 1.],
            Self::Tint(tint) => vec![1.; tint.count],
            _ => vec![0.; self.components()],
        }
    }

    fn range(&self, channel: usize, bits: usize) -> [f64; 2] {
        match self {
            Self::Lab(_) if channel == 0 => [0.0, 100.0],
            Self::Lab(range) => [range[2 * channel - 2], range[2 * channel - 1]],
            Self::Indexed(_) => [0.0, ((1_u64 << bits.min(32)) - 1) as f64],
            _ => [0.0, 1.0],
        }
    }

    pub fn ranges(&self, bits: usize) -> Vec<f64> {
        (0..self.components()).flat_map(|i| self.range(i, bits)).collect()
    }

    pub fn color(&self, values: &[f64], budget: &mut Budget<'_>) -> Color {
        let value = |i: usize| values.get(i).map_or(0.0, |&x| bounded(x, 0.0, 1.0));
        match self {
            Self::Gray => {
                let gray = value(0);
                rgb(gray, gray, gray)
            }
            Self::Rgb => rgb(value(0), value(1), value(2)),
            Self::Cmyk => Self::mixed([value(0), value(1), value(2), value(3)]),
            Self::Lab(range) => {
                let Some(&[l, a, b]) = values.first_chunk() else {
                    return rgb(0., 0., 0.);
                };
                let light = (l + 16.0) / 116.0;
                let a = bounded(a, range[0], range[1]);
                let b = bounded(b, range[2], range[3]);
                fn inverse(t: f64) -> f64 {
                    if t >= 6.0 / 29.0 { t * t * t } else { 108.0 / 841.0 * (t - 4.0 / 29.0) }
                }
                xyz(inverse(light + a / 500.0) * 0.9505, inverse(light), inverse(light - b / 200.0) * 1.089)
            }
            Self::CalGray(gamma) => calibrated_gray(value(0), *gamma),
            Self::CalRgb { gamma, matrix: None } => calibrated_gray(value(0), gamma[0]),
            Self::CalRgb { gamma, matrix: Some(matrix) } => {
                let red = value(0).powf(gamma[0]);
                let green = value(1).powf(gamma[1]);
                let blue = value(2).powf(gamma[2]);
                let sum = |i| red * matrix[i] + green * matrix[i + 3] + blue * matrix[i + 6];
                xyz(sum(0) * 0.9505, sum(1), sum(2) * 1.089)
            }
            Self::Indexed(palette) => {
                let index = nearest(values.first().copied().unwrap_or(0.0), 0, palette.highest) as usize;
                let count = palette.base.components();
                let Some(bytes) = palette.table.get(index * count..(index + 1) * count) else {
                    return rgb(0., 0., 0.);
                };
                let mut input = [0.0; 32];
                for (i, &byte) in bytes.iter().enumerate() {
                    let [low, high] = palette.base.range(i, 8);
                    input[i] = low + f64::from(byte) / 255.0 * (high - low);
                }
                palette.base.color(&input[..count], budget)
            }
            Self::Tint(tint) => {
                if tint.none {
                    return [0.0; 4];
                }
                let mut output = [0.0; 32];
                let converted = tint.function.evaluate(values, &mut output, budget);
                tint.base.color(converted, budget)
            }
            Self::Pattern(_) => rgb(0., 0., 0.),
        }
    }

    pub fn mixed([cyan, magenta, yellow, black]: [f64; 4]) -> Color {
        let share = |ink: f64, on: usize| if on != 0 { ink } else { 1.0 - ink };
        let pairs: [f64; 4] = array::from_fn(|i| share(cyan, i & 1) * share(magenta, i & 2));
        let light: [f64; 8] = array::from_fn(|i| pairs[i & 3] * share(yellow, i & 4));
        let mut sum = [0.0; 3];
        for (i, ink) in INKS.iter().enumerate() {
            let weight = light[i & 7] * share(black, i & 8);
            for (value, channel) in sum.iter_mut().zip(ink) {
                *value += channel * weight;
            }
        }
        rgb(sum[0], sum[1], sum[2])
    }
}
