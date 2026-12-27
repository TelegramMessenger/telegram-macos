use crate::color_table::{ColorTable, is_other_kind, selected_tag};
use crate::lab::{Encoder, light};
use crate::table::Levels;

const HEADER: usize = 132;
const ENTRY: usize = 12;
const MOST_TAGS: usize = 256;
const MOST_POINTS: usize = 65536;
const FREE_STEPS: usize = 4096;

#[derive(Clone, Copy)]
pub struct Reader<'a> {
    pub bytes: &'a [u8],
}

impl<'a> Reader<'a> {
    pub fn integer(self, offset: usize, size: usize) -> Option<usize> {
        let bytes = self.bytes.get(offset..offset + size)?;
        Some(bytes.iter().fold(0, |value, byte| value << 8 | usize::from(*byte)))
    }

    pub fn text(self, offset: usize) -> Option<&'a [u8; 4]> {
        self.bytes.get(offset..)?.first_chunk()
    }

    pub fn fixed(self, offset: usize) -> Option<f64> {
        self.integer(offset, 4).map(|value| f64::from(value as u32 as i32) / 65536.0)
    }

    fn color(self, offset: usize) -> Option<[f32; 3]> {
        if self.text(offset)? != b"XYZ " {
            return None;
        }
        Some([self.fixed(offset + 8)? as f32, self.fixed(offset + 12)? as f32, self.fixed(offset + 16)? as f32])
    }

    pub fn curve(self, offset: usize, end: usize) -> Option<(Curve, usize)> {
        if end > self.bytes.len() || offset + 12 > end {
            return None;
        }
        let kind = self.text(offset)?;
        let (curve, size) = if kind == b"para" {
            let form = self.integer(offset + 8, 2)?;
            let count = *[1, 3, 4, 5, 7].get(form)?;
            let size = 12 + count * 4;
            if size > end - offset {
                return None;
            }
            let mut values = [0.0; 7];
            for (index, value) in values[..count].iter_mut().enumerate() {
                *value = self.fixed(offset + 12 + index * 4)?;
            }
            (Curve::Formula(Formula::new(form, values)?), size)
        } else {
            let count = self.integer(offset + 8, 4)?;
            if kind != b"curv" || count > MOST_POINTS {
                return None;
            }
            let size = 12 + count * 2;
            if size > end - offset {
                return None;
            }
            let curve = match count {
                0 => Curve::Straight,
                1 => Curve::Gamma(self.integer(offset + 12, 2)? as f64 / 256.0),
                _ => {
                    let words = self.bytes[offset + 12..offset + size].as_chunks::<2>().0;
                    Curve::Points(words.iter().map(|word| f64::from(u16::from_be_bytes(*word)) / 65535.0).collect())
                }
            };
            (curve, size)
        };
        Some((curve, offset + size.next_multiple_of(4)))
    }
}

pub struct Formula {
    gamma: f64,
    a: f64,
    b: f64,
    limit: f64,
    slope: f64,
    raised: f64,
    flat: f64,
}

impl Formula {
    fn new(form: usize, values: [f64; 7]) -> Option<Self> {
        let [gamma, a, b, c, d, e, f] = values;
        let (a, b) = if form > 0 { (a, b) } else { (1.0, 0.0) };
        if (form == 1 || form == 2) && a == 0.0 {
            return None;
        }
        let (limit, slope, raised, flat) = match form {
            0 => (0.0, 0.0, 0.0, 0.0),
            1 => (-b / a, 0.0, 0.0, 0.0),
            2 => (-b / a, 0.0, c, c),
            3 => (d, c, 0.0, 0.0),
            _ => (d, c, e, f),
        };
        Some(Self { gamma, a, b, limit, slope, raised, flat })
    }

    fn value(&self, input: f64) -> f32 {
        let value = if input >= self.limit {
            let base = self.a * input + self.b;
            (if base >= 0.0 { base } else { 0.0 }).powf(self.gamma) + self.raised
        } else {
            self.slope * input + self.flat
        };
        Some(value as f32).filter(|value| value.is_finite()).unwrap_or(0.0)
    }
}

pub enum Curve {
    Straight,
    Gamma(f64),
    Levels(Vec<f32>),
    Points(Vec<f64>),
    Formula(Formula),
}

impl Curve {
    pub fn value(&self, index: usize, count: usize) -> f32 {
        let input = index as f64 / (count - 1) as f64;
        match self {
            Self::Straight => input as f32,
            Self::Gamma(gamma) => input.powf(*gamma) as f32,
            Self::Levels(levels) => levels[index],
            Self::Points(points) => {
                let place = input * (points.len() - 1) as f64;
                let index = (place as usize).min(points.len() - 2);
                (points[index] + (points[index + 1] - points[index]) * (place - index as f64)) as f32
            }
            Self::Formula(formula) => formula.value(input),
        }
    }

    pub fn values(&self, count: usize) -> Vec<f32> {
        (0..count).map(|index| self.value(index, count)).collect()
    }

    pub fn free_values(&self) -> Vec<f32> {
        match self {
            Self::Straight => self.values(2),
            Self::Points(points) => points.iter().map(|point| *point as f32).collect(),
            _ => self.values(FREE_STEPS),
        }
    }
}

pub enum Colors {
    Matrix { curves: Box<[Curve; 3]>, lights: [[f32; 3]; 3] },
    Table(Box<ColorTable>),
}

pub struct Profile {
    pub channels: usize,
    pub levels: usize,
    pub colors: Colors,
}

struct Header<'a> {
    reader: Reader<'a>,
    size: usize,
    count: usize,
    intent: usize,
    is_xyz: bool,
}

impl<'a> Header<'a> {
    fn new(bytes: &'a [u8]) -> Option<Self> {
        let reader = Reader { bytes };
        let pcs = reader.text(20)?;
        let size = reader.integer(0, 4)?;
        let count = reader.integer(128, 4)?;
        let intent = reader.integer(64, 4)?;
        let is_valid = reader.text(36)? == b"acsp"
            && (pcs == b"XYZ " || pcs == b"Lab ")
            && (HEADER..=bytes.len()).contains(&size)
            && count <= MOST_TAGS
            && HEADER + count * ENTRY <= size
            && intent <= 3;
        is_valid.then_some(Self { reader, size, count, intent, is_xyz: pcs == b"XYZ " })
    }

    fn tag(&self, name: &[u8; 4], shortest: usize) -> Option<(usize, usize)> {
        let entry = (0..self.count).rev().map(|index| HEADER + index * ENTRY);
        let entry = entry.into_iter().find(|entry| self.reader.text(*entry) == Some(name))?;
        let start = self.reader.integer(entry + 4, 4)?;
        let length = self.reader.integer(entry + 8, 4)?;
        let is_inside = start >= HEADER + self.count * ENTRY && length >= shortest && start + length <= self.size;
        is_inside.then_some((start, start + length))
    }

    fn curve(&self, name: &[u8; 4]) -> Option<Curve> {
        let (start, end) = self.tag(name, 12)?;
        self.reader.curve(start, end).map(|(curve, _)| curve)
    }

    fn table(&self, channels: usize, levels: Levels) -> Option<ColorTable> {
        let tag = selected_tag(self.reader, self.count, self.intent)?;
        ColorTable::new(self.reader, self.size, self.count, self.is_xyz, channels, levels, tag)
    }
}

pub fn ink_table(bytes: &[u8], levels: Levels) -> Option<ColorTable> {
    let header = Header::new(bytes)?;
    (header.reader.text(16)? == b"CMYK").then(|| header.table(4, levels))?
}

impl Profile {
    pub fn new(bytes: &[u8], levels: usize) -> Option<Self> {
        Self::read(bytes, Levels { count: levels, uses: levels }, false)
    }

    pub(crate) fn read(bytes: &[u8], levels: Levels, keeps_standard: bool) -> Option<Self> {
        let header = Header::new(bytes)?;
        let channels = match header.reader.text(16)? {
            b"GRAY" => 1,
            b"RGB " => 3,
            _ => return None,
        };
        if !(2..=65536).contains(&levels.count) {
            return None;
        }
        let profile = Self { channels, levels: levels.count, colors: Self::colors(&header, channels, levels)? };
        (channels == 1 || keeps_standard || !profile.is_standard()).then_some(profile)
    }

    fn colors(header: &Header, channels: usize, levels: Levels) -> Option<Colors> {
        if let Some(tag) = selected_tag(header.reader, header.count, header.intent) {
            if let Some(table) = header.table(channels, levels) {
                return Some(Colors::Table(Box::new(table)));
            }
            if !is_other_kind(header.reader, tag, header.size, header.count) {
                return None;
            }
        }
        if !header.is_xyz {
            return None;
        }
        if channels == 1 {
            let curves = Box::new([header.curve(b"kTRC")?, Curve::Straight, Curve::Straight]);
            return Some(Colors::Matrix { curves, lights: [[1.0; 3], [0.0; 3], [0.0; 3]] });
        }
        let light = |name| {
            let [x, y, z] = header.reader.color(header.tag(name, 20)?.0)?;
            Some(light(x, y, z))
        };
        let curves = Box::new([header.curve(b"rTRC")?, header.curve(b"gTRC")?, header.curve(b"bTRC")?]);
        Some(Colors::Matrix { curves, lights: [light(b"rXYZ")?, light(b"gXYZ")?, light(b"bXYZ")?] })
    }

    pub fn display_p3() -> Self {
        let curve: Vec<f32> = (0..=255)
            .map(|level| {
                let value = level as f32 / 255.0;
                if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) }
            })
            .collect();
        let lights = [
            light(0.515121, 0.241196, -0.001053),
            light(0.291977, 0.692245, 0.041885),
            light(0.157104, 0.066574, 0.784073),
        ];
        let curves = Box::new([curve.clone(), curve.clone(), curve].map(Curve::Levels));
        Self { channels: 3, levels: 256, colors: Colors::Matrix { curves, lights } }
    }

    fn is_standard(&self) -> bool {
        let highest = self.levels - 1;
        let steps = [0, 1, 2, 3, 4, 5].map(|step| step * highest / 5);
        steps.iter().all(|red| {
            steps.iter().all(|green| {
                steps.iter().all(|blue| {
                    let wanted = [*red, *green, *blue].map(|level| level * 255 / highest);
                    let color = self.color(*red, *green, *blue);
                    color.iter().zip(wanted).all(|(found, wanted)| usize::from(*found).abs_diff(wanted) <= 1)
                })
            })
        })
    }

    pub fn color(&self, red: usize, green: usize, blue: usize) -> [u8; 3] {
        match &self.colors {
            Colors::Matrix { curves, lights } => {
                let levels =
                    [(0, red), (1, green), (2, blue)].map(|(channel, level)| curves[channel].value(level, self.levels));
                let encoder = Encoder::new();
                [0, 1, 2].map(|channel| {
                    encoder.level(
                        lights[0][channel] * levels[0]
                            + lights[1][channel] * levels[1]
                            + lights[2][channel] * levels[2],
                    )
                })
            }
            Colors::Table(table) => table.color([red, green, blue, 0]),
        }
    }
}
