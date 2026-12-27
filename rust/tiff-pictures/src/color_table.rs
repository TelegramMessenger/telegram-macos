use crate::lab::{CHUNK, Lab, LabEncoding, light};
use crate::profile::{Curve, Reader};
use crate::table::{Levels, Table};

const MOST_POINTS: usize = 3_557_763;
const SHORTEST: usize = 32;
const NO_PLACES: [Table<Place>; 4] = [const { Table::Full(Vec::new()) }; 4];

#[derive(Clone, Copy, Default)]
struct Place {
    offset: u32,
    fraction: f32,
}

struct Curves([Vec<f32>; 3]);

enum Output {
    LinearLab,
    Curves(Curves),
}

pub struct ColorTable {
    channels: usize,
    max_level: f32,
    places: [Table<Place>; 4],
    strides: [usize; 4],
    grid: Vec<u16>,
    middle: Option<(Curves, [f32; 12])>,
    output: Output,
    lab: Lab,
    is_xyz: bool,
}

pub fn selected_tag(reader: Reader, count: usize, intent: usize) -> Option<usize> {
    let preferred = [b"A2B0", b"A2B1", b"A2B2", b"A2B1"][intent];
    let mut tag = None;
    for entry in (132..132 + count * 12).step_by(12) {
        let name = reader.text(entry);
        if name == Some(preferred) {
            return Some(entry);
        }
        if name == Some(b"A2B0") {
            tag = Some(entry);
        }
    }
    tag
}

fn content(reader: Reader, tag: usize, size: usize, count: usize) -> Option<(usize, usize)> {
    let start = reader.integer(tag + 4, 4)?;
    let length = reader.integer(tag + 8, 4)?;
    let is_inside =
        start >= 132 + count * 12 && start.is_multiple_of(4) && length >= SHORTEST && start + length <= size;
    is_inside.then_some((start, length))
}

pub fn is_other_kind(reader: Reader, tag: usize, size: usize, count: usize) -> bool {
    content(reader, tag, size, count)
        .and_then(|(start, _)| reader.text(start))
        .is_some_and(|kind| ![b"mft1", b"mft2", b"mAB "].contains(&kind))
}

struct Shape {
    sides: Vec<usize>,
    points: usize,
}

impl Shape {
    fn new(sides: Vec<usize>) -> Option<Self> {
        let most = match sides.len() {
            1 => 255,
            3 => 65,
            _ => 33,
        };
        if !sides.iter().all(|side| (2..=most).contains(side)) {
            return None;
        }
        let points = sides.iter().product::<usize>() * 3;
        (points <= MOST_POINTS).then_some(Self { sides, points })
    }

    fn strides(&self) -> [usize; 4] {
        let mut strides = [0; 4];
        let mut stride = 3;
        for (index, side) in self.sides.iter().enumerate().rev() {
            strides[index] = stride;
            stride *= side;
        }
        strides
    }

    fn places<Value: Fn(usize) -> f32 + Send + Sync + 'static>(
        &self,
        values: impl Iterator<Item = Value>,
        levels: Levels,
    ) -> [Table<Place>; 4] {
        let mut places = NO_PLACES;
        for (((places, value), side), stride) in places.iter_mut().zip(values).zip(&self.sides).zip(self.strides()) {
            let most = side - 2;
            *places = Table::new(levels, move |level| {
                let value = value(level);
                let index = (value as usize).min(most);
                Place { offset: (index * stride) as u32, fraction: value - index as f32 }
            });
        }
        places
    }
}

fn samples(bytes: &[u8], count: usize, is_wide: bool) -> Vec<u16> {
    if is_wide {
        bytes.as_chunks().0[..count].iter().map(|bytes| u16::from_be_bytes(*bytes)).collect()
    } else {
        bytes[..count].iter().map(|byte| u16::from(*byte) * 257).collect()
    }
}

#[inline(always)]
fn lookup(curve: &[f32], value: f32) -> f32 {
    let value = if value < 1.0 { value } else { 1.0 };
    let place = if value > 0.0 { value } else { 0.0 } * (curve.len() - 1) as f32;
    let index = (place as usize).min(curve.len() - 2);
    curve[index] + (curve[index + 1] - curve[index]) * (place - index as f32)
}

impl Curves {
    #[inline(always)]
    fn values(&self, input: [f32; 3]) -> [f32; 3] {
        [lookup(&self.0[0], input[0]), lookup(&self.0[1], input[1]), lookup(&self.0[2], input[2])]
    }
}

impl ColorTable {
    pub fn new(
        reader: Reader,
        size: usize,
        count: usize,
        is_xyz: bool,
        channels: usize,
        levels: Levels,
        tag: usize,
    ) -> Option<Self> {
        let (start, length) = content(reader, tag, size, count)?;
        if reader.integer(start + 8, 2)? != (channels << 8 | 3) {
            return None;
        }
        let data = Reader { bytes: &reader.bytes[start..start + length] };
        match data.text(0)? {
            b"mft1" => Self::with_tables(data, is_xyz, channels, levels, false),
            b"mft2" => Self::with_tables(data, is_xyz, channels, levels, true),
            b"mAB " => Self::with_curves(data, is_xyz, channels, levels),
            _ => None,
        }
    }

    fn with_tables(data: Reader, is_xyz: bool, channels: usize, levels: Levels, is_wide: bool) -> Option<Self> {
        let header = if is_wide { 52 } else { 48 };
        let bytes = data.bytes.get(header..)?;
        let shape = Shape::new(vec![data.integer(10, 1)?; channels])?;
        let (inputs, outputs) = if is_wide { (data.integer(48, 2)?, data.integer(50, 2)?) } else { (256, 256) };
        if !(2..=4096).contains(&inputs) || !(2..=4096).contains(&outputs) {
            return None;
        }
        let step = if is_wide { 2 } else { 1 };
        let grid_start = channels * inputs;
        let output_start = grid_start + shape.points;
        if (output_start + 3 * outputs) * step > bytes.len() {
            return None;
        }
        let scale = (shape.sides[0] - 1) as f32;
        let curves: Vec<Vec<f32>> = samples(bytes, grid_start, is_wide)
            .chunks_exact(inputs)
            .map(|curve| curve.iter().map(|value| f32::from(*value) * scale / 65535.0).collect())
            .collect();
        let top = (levels.count - 1) as f32;
        let inputs = curves.into_iter().map(|curve| move |level| lookup(&curve, level as f32 / top));
        let places = shape.places(inputs, levels);
        let output_scale = if is_wide || is_xyz { 1.0 } else { 256.0 / 257.0 };
        let output = Curves([0, 1, 2].map(|channel| {
            samples(&bytes[(output_start + channel * outputs) * step..], outputs, is_wide)
                .iter()
                .map(|value| f32::from(*value) * output_scale)
                .collect()
        }));
        let output = if outputs == 256
            && output
                .0
                .iter()
                .all(|curve| curve.iter().enumerate().all(|(index, value)| *value == (index * 256) as f32))
        {
            Output::LinearLab
        } else {
            Output::Curves(output)
        };
        Some(Self {
            channels,
            max_level: (levels.count - 1) as f32,
            places,
            strides: shape.strides(),
            grid: samples(&bytes[grid_start * step..], shape.points, is_wide),
            middle: None,
            output,
            lab: Lab::new(65536, LabEncoding::Icc),
            is_xyz,
        })
    }

    fn with_curves(data: Reader, is_xyz: bool, channels: usize, levels: Levels) -> Option<Self> {
        let mut offsets = [0; 5];
        for (index, offset) in offsets.iter_mut().enumerate() {
            *offset = data.integer(12 + index * 4, 4)?;
            let is_inside = *offset >= SHORTEST && offset.is_multiple_of(4) && *offset < data.bytes.len();
            if *offset != 0 && !is_inside {
                return None;
            }
        }
        let [b_offset, matrix_offset, m_offset, grid_offset, a_offset] = offsets;
        let is_complete = b_offset != 0
            && (a_offset != 0) == (grid_offset != 0)
            && (m_offset != 0) == (matrix_offset != 0)
            && (channels == 3 || grid_offset != 0);
        if !is_complete {
            return None;
        }
        let curves = |mut offset: usize, count: usize| -> Option<Vec<Curve>> {
            (0..count)
                .map(|_| {
                    let (curve, next) = data.curve(offset, data.bytes.len())?;
                    offset = next;
                    Some(curve)
                })
                .collect()
        };
        let free_curves = |offset: usize, scale: f32| -> Option<Curves> {
            let curves: [Curve; 3] = curves(offset, 3)?.try_into().ok()?;
            Some(Curves(curves.map(|curve| curve.free_values().iter().map(|value| within(*value) * scale).collect())))
        };
        let mut places = NO_PLACES;
        let mut strides = [0; 4];
        let mut grid = Vec::new();
        if grid_offset != 0 {
            let precision = data.integer(grid_offset + 16, 4)? >> 24;
            let sides = &data.bytes[grid_offset..grid_offset + channels];
            let shape = Shape::new(sides.iter().map(|side| usize::from(*side)).collect())?;
            let bytes = &data.bytes[grid_offset + 20..];
            if !(1..=2).contains(&precision) || shape.points * precision > bytes.len() {
                return None;
            }
            let inputs = curves(a_offset, channels)?.into_iter().zip(&shape.sides).map(|(curve, side)| {
                let top = (side - 1) as f32;
                move |level| within(curve.value(level, levels.count)) * top
            });
            places = shape.places(inputs, levels);
            strides = shape.strides();
            grid = samples(bytes, shape.points, precision == 2);
        }
        let output = free_curves(b_offset, 65535.0)?;
        let middle = if m_offset != 0 {
            let mut matrix = [0.0; 12];
            for (index, value) in matrix.iter_mut().enumerate() {
                *value = data.fixed(matrix_offset + index * 4)? as f32;
            }
            Some((free_curves(m_offset, 1.0)?, matrix))
        } else {
            None
        };
        Some(Self {
            channels,
            max_level: (levels.count - 1) as f32,
            places,
            strides,
            grid,
            middle,
            output: Output::Curves(output),
            lab: Lab::new(65536, LabEncoding::IccV4),
            is_xyz,
        })
    }

    #[inline(always)]
    fn point(&self, index: usize) -> [f32; 4] {
        let point = &self.grid[index..index + 3];
        [f32::from(point[0]), f32::from(point[1]), f32::from(point[2]), 0.0]
    }

    #[inline(always)]
    fn tetrahedron(&self, start: usize, edges: [(f32, usize); 3]) -> [f32; 4] {
        let [mut first, mut second, mut third] = edges;
        if first.0 < second.0 {
            (first, second) = (second, first);
        }
        if second.0 < third.0 {
            (second, third) = (third, second);
        }
        if first.0 < second.0 {
            (first, second) = (second, first);
        }
        let p = self.point(start);
        let q = self.point(start + first.1);
        if second.0 == 0.0 {
            return [0, 1, 2, 3].map(|i| p[i] + (q[i] - p[i]) * first.0);
        }
        let r = self.point(start + first.1 + second.1);
        let s = self.point(start + first.1 + second.1 + third.1);
        let mut value = [0.0; 4];
        for index in 0..4 {
            value[index] = p[index]
                + (q[index] - p[index]) * first.0
                + (r[index] - q[index]) * second.0
                + (s[index] - r[index]) * third.0;
        }
        value
    }

    #[inline(always)]
    fn grid_value(&self, levels: [usize; 4]) -> [f32; 3] {
        let place = |channel: usize| self.places[channel].at(levels[channel]);
        let edge = |channel: usize, place: Place| (place.fraction, self.strides[channel]);
        let first = place(0);
        let start = first.offset as usize;
        let value = match self.channels {
            1 => {
                let (p, q) = (self.point(start), self.point(start + 3));
                [0, 1, 2].map(|index| p[index] + (q[index] - p[index]) * first.fraction)
            }
            3 => {
                let (second, third) = (place(1), place(2));
                let start = start + (second.offset + third.offset) as usize;
                let [x, y, z, _] = self.tetrahedron(start, [edge(0, first), edge(1, second), edge(2, third)]);
                [x, y, z]
            }
            _ => {
                let (second, third, fourth) = (place(1), place(2), place(3));
                let start = start + (second.offset + third.offset + fourth.offset) as usize;
                let edges = [edge(1, second), edge(2, third), edge(3, fourth)];
                let lower = self.tetrahedron(start, edges);
                if first.fraction == 0.0 {
                    [lower[0], lower[1], lower[2]]
                } else {
                    let upper = self.tetrahedron(start + self.strides[0], edges);
                    [0, 1, 2].map(|index| lower[index] + (upper[index] - lower[index]) * first.fraction)
                }
            }
        };
        value.map(|value| value / 65535.0)
    }

    #[inline(always)]
    fn connection(&self, levels: [usize; 4]) -> [f32; 3] {
        let mut value = if self.grid.is_empty() {
            [levels[0], levels[1], levels[2]].map(|level| level as f32 / self.max_level)
        } else {
            self.grid_value(levels)
        };
        if let Some((curves, matrix)) = &self.middle {
            let [x, y, z] = curves.values(value);
            value = [0, 1, 2].map(|row| {
                let part = &matrix[row * 3..row * 3 + 3];
                within(part[0] * x + part[1] * y + part[2] * z + matrix[9 + row])
            });
        }
        match &self.output {
            Output::Curves(output) => output.values(value),
            Output::LinearLab => value.map(|v| within(v) * 255.0 * 256.0),
        }
    }

    pub fn color(&self, levels: [usize; 4]) -> [u8; 3] {
        let [x, y, z] = self.connection(levels);
        if self.is_xyz {
            return self.lab.encoder.color(x / 32768.0, y / 32768.0, z / 32768.0);
        }
        self.lab.color((x + 0.5) as u16, (y + 0.5) as u16, (z + 0.5) as u16)
    }

    #[inline(always)]
    pub fn paint(&self, levels: impl Iterator<Item = [usize; 4]>, output: &mut [[u8; 4]]) {
        let [mut first, mut second, mut third] = [[0.0; CHUNK]; 3];
        for (index, levels) in levels.enumerate().take(CHUNK) {
            [first[index], second[index], third[index]] = self.connection(levels);
        }
        if !self.is_xyz {
            let levels = [first, second, third].map(|values| values.map(|value| (value + 0.5) as u16));
            return self.lab.paint(&levels, output);
        }
        let mut lights = [[0.0; CHUNK]; 3];
        for index in 0..CHUNK {
            let [x, y, z] = [first[index], second[index], third[index]];
            [lights[0][index], lights[1][index], lights[2][index]] = light(x / 32768.0, y / 32768.0, z / 32768.0);
        }
        self.lab.encoder.paint(&lights, output);
    }
}

fn within(value: f32) -> f32 {
    let value = if value > 0.0 { value } else { 0.0 };
    if value < 1.0 { value } else { 1.0 }
}

#[test]
fn black_ink_alone_follows_the_lab_grid_edge() {
    let mut bytes = vec![0; 48];
    bytes[10] = 2;
    bytes.extend((0..=255).cycle().take(4 * 256));
    bytes.extend([0, 128, 128, 255, 128, 128].repeat(8));
    bytes.extend((0..=255).cycle().take(3 * 256));
    let levels = Levels { count: 256, uses: 256 };
    let table = ColorTable::with_tables(Reader { bytes: &bytes }, false, 4, levels, false).unwrap();
    let mut pixels = [[0; 4]; 4];
    table.paint([0, 64, 128, 255].into_iter().map(|k| [0, 0, 0, k]), &mut pixels);
    assert_eq!(pixels, [[0, 0, 0, 255], [59, 60, 60, 255], [119, 119, 119, 255], [255; 4]]);
}
