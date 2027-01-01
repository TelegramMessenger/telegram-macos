use crate::canvas::Preview;
use crate::color_table::ColorTable;
use crate::lab::{CHUNK, Encoder, Lab, light};
use crate::profile::{self, Profile};
use crate::table::{Levels, Table};
use crate::unpack::Kind;

pub trait Sample: Copy + PartialEq {
    fn index(self) -> usize;
    fn at(index: usize) -> Self;
}

impl Sample for u8 {
    fn index(self) -> usize {
        usize::from(self)
    }

    fn at(index: usize) -> Self {
        index as Self
    }
}

impl Sample for u16 {
    fn index(self) -> usize {
        usize::from(self)
    }

    fn at(index: usize) -> Self {
        index as Self
    }
}

pub struct Matrix {
    curves: [Table<f32>; 3],
    lights: [[f32; 3]; 3],
    encoder: Encoder,
}

pub enum Colors {
    Gray { is_inverted: bool },
    Rgb,
    Tones(Table<[u8; 4]>),
    Linear(Table<u8>),
    Ink,
    Matrix(Matrix),
    Table(Box<ColorTable>),
    Lab(Lab),
}

#[derive(Clone, Copy, PartialEq)]
pub enum Blend {
    Opaque,
    Associated,
    Unassociated,
    OverWhite,
}

pub struct Painter {
    pub colors: Colors,
    pub blend: Blend,
    pub samples: usize,
    pub channels: usize,
    pub alpha_channel: usize,
    pub levels: usize,
    pub is_managed: bool,
}

impl Colors {
    pub fn linear(levels: Levels) -> Self {
        let encoder = Encoder::new();
        Self::Linear(Table::new(levels, move |level| encoder.linear(level, levels.count - 1)))
    }

    pub fn profile(profile: Profile, levels: Levels, is_inverted: bool) -> Self {
        let count = levels.count;
        if profile.channels == 1 {
            let tone = move |level| opaque(profile.color(if is_inverted { count - 1 - level } else { level }, 0, 0));
            return Self::Tones(Table::new(levels, tone));
        }
        match profile.colors {
            profile::Colors::Matrix { curves, lights } => {
                let curves = curves.map(|curve| Table::new(levels, move |level| curve.value(level, count)));
                Self::Matrix(Matrix { curves, lights, encoder: Encoder::new() })
            }
            profile::Colors::Table(table) => Self::Table(table),
        }
    }
}

pub fn opaque([red, green, blue]: [u8; 3]) -> [u8; 4] {
    [blue, green, red, 255]
}

fn scaled(value: usize, levels: usize) -> u8 {
    let highest = levels - 1;
    ((value * 510 + highest) / (2 * highest)) as u8
}

#[inline(always)]
fn each<S: Copy>(values: &[S], samples: usize, output: &mut [u8], draw: impl Fn(&[S], &mut [u8; 4])) {
    #[inline(always)]
    fn run<S: Copy, const SAMPLES: usize>(values: &[S], output: &mut [[u8; 4]], draw: impl Fn(&[S], &mut [u8; 4])) {
        for (pixel, values) in output.iter_mut().zip(values.as_chunks::<SAMPLES>().0) {
            draw(values, pixel);
        }
    }
    let output = output.as_chunks_mut::<4>().0;
    match samples {
        1 => run::<S, 1>(values, output, draw),
        3 => run::<S, 3>(values, output, draw),
        4 => run::<S, 4>(values, output, draw),
        _ => {
            for (pixel, values) in output.iter_mut().zip(values.chunks_exact(samples)) {
                draw(values, pixel);
            }
        }
    }
}

#[inline(always)]
fn product(value: u8, scale: u8) -> u8 {
    ((u16::from(value) * u16::from(scale) + 127) / 255) as u8
}

impl Painter {
    pub(crate) fn preview(&self, mut preview: Preview<'_>, row: &[u8], kind: Kind) {
        if let Colors::Gray { is_inverted } = self.colors {
            let mask = if is_inverted { 255 } else { 0 };
            preview.add(row.iter().map(|value| value ^ mask));
            return preview.finish::<1>(|[gray]| [gray, gray, gray, 255]);
        }
        if self.samples == 4 {
            for (sum, &[r, g, b, a]) in preview.sums.as_chunks_mut::<4>().0.iter_mut().zip(row.as_chunks::<4>().0) {
                let channel = |v| u16::from(product(v, a));
                sum[0] += channel(b);
                sum[1] += channel(g);
                sum[2] += channel(r);
                sum[3] += u16::from(a);
            }
            return preview.finish::<4>(|pixel| pixel);
        }
        if let Kind::Words { is_little_endian } = kind {
            let words = row.as_chunks::<2>().0;
            let level = |v: u16| ((u32::from(v) + 128) / 257) as u8;
            if is_little_endian {
                preview.add(words.iter().map(|word| level(u16::from_le_bytes(*word))));
            } else {
                preview.add(words.iter().map(|word| level(u16::from_be_bytes(*word))));
            }
        } else {
            preview.add(row.iter().copied());
        }
        preview.finish(opaque);
    }

    pub fn tones(&self) -> Vec<[u8; 4]> {
        match &self.colors {
            Colors::Tones(tones) => (0..self.levels).map(|level| tones.at(level)).collect(),
            Colors::Gray { is_inverted } => (0..self.levels)
                .map(|level| {
                    let gray = scaled(level, self.levels);
                    opaque([if *is_inverted { 255 - gray } else { gray }; 3])
                })
                .collect(),
            _ => Vec::new(),
        }
    }

    pub fn paint<S: Sample>(&self, values: &[S], lifted: &mut Vec<S>, output: &mut [u8]) {
        let top = self.levels - 1;
        let factor = 255 / top.min(255);
        match self.levels {
            256 => self.paint_scaled(values, lifted, output, |value| value.index() as u8),
            65536 => {
                self.paint_scaled(values, lifted, output, |value| ((value.index() as u32 * 255 + 32767) / 65535) as u8)
            }
            4096 => {
                self.paint_scaled(values, lifted, output, |value| ((value.index() as u32 * 510 + 4095) / 8190) as u8)
            }
            _ => self.paint_scaled(values, lifted, output, |value| (value.index() * factor) as u8),
        }
    }

    #[inline(always)]
    fn paint_scaled<S: Sample>(
        &self,
        values: &[S],
        lifted: &mut Vec<S>,
        output: &mut [u8],
        scale: impl Fn(S) -> u8 + Copy,
    ) {
        let samples = self.samples;
        if samples == 2
            && matches!(self.colors, Colors::Gray { is_inverted: false })
            && matches!(self.blend, Blend::Associated | Blend::Unassociated)
        {
            let pairs = values.as_chunks::<2>().0;
            let pixels = output.as_chunks_mut::<4>().0;
            for (pixel, &[gray, alpha]) in pixels.iter_mut().zip(pairs) {
                let (gray, alpha) = (scale(gray), scale(alpha));
                let gray = if self.blend == Blend::Associated { gray.min(alpha) } else { product(gray, alpha) };
                *pixel = [gray, gray, gray, alpha];
            }
            return;
        }
        let blend = if self.is_managed && self.blend == Blend::Associated {
            self.lift(values, lifted);
            self.paint_colors(lifted, output, scale);
            Blend::Unassociated
        } else {
            self.paint_colors(values, output, scale);
            self.blend
        };
        let alpha_channel = self.alpha_channel;
        match blend {
            Blend::Opaque => {}
            Blend::Unassociated => each(values, samples, output, |values, pixel| {
                let alpha = scale(values[alpha_channel]);
                let [blue, green, red, _] = *pixel;
                *pixel = [product(blue, alpha), product(green, alpha), product(red, alpha), alpha];
            }),
            Blend::Associated => each(values, samples, output, |values, pixel| {
                let alpha = scale(values[alpha_channel]);
                *pixel = pixel.map(|value| value.min(alpha));
            }),
            Blend::OverWhite => each(values, samples, output, |values, pixel| {
                let alpha = scale(values[alpha_channel]);
                let [blue, green, red, _] = pixel.map(|value| value.saturating_sub(255 - alpha));
                *pixel = [blue, green, red, alpha];
            }),
        }
    }

    fn lift<S: Sample>(&self, values: &[S], lifted: &mut Vec<S>) {
        let top = self.levels - 1;
        lifted.clear();
        lifted.extend_from_slice(values);
        for pixel in lifted.chunks_exact_mut(self.samples) {
            let alpha = pixel[self.alpha_channel].index();
            for value in &mut pixel[..self.channels] {
                let lifted = (value.index() * top + alpha / 2).checked_div(alpha).unwrap_or(0);
                *value = S::at(lifted.min(top));
            }
        }
    }

    #[inline(always)]
    fn paint_colors<S: Sample>(&self, values: &[S], output: &mut [u8], scale: impl Fn(S) -> u8 + Copy) {
        let samples = self.samples;
        match &self.colors {
            Colors::Gray { is_inverted } => {
                let mask = if *is_inverted { 255 } else { 0 };
                each(values, samples, output, |values, pixel| {
                    let gray = scale(values[0]) ^ mask;
                    *pixel = [gray, gray, gray, 255];
                });
            }
            Colors::Rgb => each(values, samples, output, |values, pixel| {
                *pixel = [scale(values[2]), scale(values[1]), scale(values[0]), 255];
            }),
            Colors::Tones(tones) => each(values, samples, output, |values, pixel| *pixel = tones.at(values[0].index())),
            Colors::Linear(levels) => each(values, samples, output, |values, pixel| {
                *pixel = opaque([0, 1, 2].map(|channel| levels.at(values[channel].index())));
            }),
            Colors::Ink => each(values, samples, output, |values, pixel| {
                let light = !scale(values[3]);
                let part = |value| product(!scale(value), light);
                *pixel = [part(values[2]), part(values[1]), part(values[0]), 255];
            }),
            Colors::Matrix(matrix) => {
                for (output, values) in output.as_chunks_mut().0.chunks_mut(CHUNK).zip(values.chunks(CHUNK * samples)) {
                    let mut levels = [[0.0; CHUNK]; 3];
                    for (channel, (curve, levels)) in matrix.curves.iter().zip(&mut levels).enumerate() {
                        curve.read(values.chunks_exact(samples).map(|values| values[channel].index()), levels);
                    }
                    matrix.paint(&levels, output);
                }
            }
            Colors::Table(table) => {
                let channels = self.channels;
                for (output, values) in output.as_chunks_mut().0.chunks_mut(CHUNK).zip(values.chunks(CHUNK * samples)) {
                    if samples == 4 && channels == 4 {
                        let pixels = values.as_chunks::<4>().0;
                        if let Some((first, rest)) = pixels.split_first()
                            && rest.iter().all(|pixel| pixel == first)
                        {
                            output.fill(opaque(table.color(first.map(S::index))));
                            continue;
                        }
                        table.paint(pixels.iter().map(|pixel| pixel.map(S::index)), output);
                        continue;
                    }
                    let levels = values.chunks_exact(samples).map(|values| {
                        let mut levels = [0; 4];
                        for (level, value) in levels.iter_mut().zip(&values[..channels]) {
                            *level = value.index();
                        }
                        levels
                    });
                    table.paint(levels, output);
                }
            }
            Colors::Lab(lab) => {
                for (output, values) in output.as_chunks_mut().0.chunks_mut(CHUNK).zip(values.chunks(CHUNK * samples)) {
                    let mut levels = [[0; CHUNK]; 3];
                    for (index, values) in values.chunks_exact(samples).enumerate() {
                        for channel in 0..3 {
                            levels[channel][index] = values[channel].index() as u16;
                        }
                    }
                    lab.paint(&levels, output);
                }
            }
        }
    }
}

impl Matrix {
    #[inline(always)]
    fn paint(&self, levels: &[[f32; CHUNK]; 3], output: &mut [[u8; 4]]) {
        let mut lights = [[0.0; CHUNK]; 3];
        let [red, green, blue] = self.lights;
        for (channel, lights) in lights.iter_mut().enumerate() {
            for index in 0..CHUNK {
                lights[index] = red[channel] * levels[0][index]
                    + green[channel] * levels[1][index]
                    + blue[channel] * levels[2][index];
            }
        }
        self.encoder.paint(&lights, output);
    }
}

impl Lab {
    #[inline(always)]
    pub fn paint(&self, levels: &[[u16; CHUNK]; 3], output: &mut [[u8; 4]]) {
        let mut lights = [[0.0; CHUNK]; 3];
        for index in 0..CHUNK {
            let [x, y, z] = self.light(levels[0][index], levels[1][index], levels[2][index]);
            let [red, green, blue] = light(x, y, z);
            (lights[0][index], lights[1][index], lights[2][index]) = (red, green, blue);
        }
        self.encoder.paint(&lights, output);
    }
}

pub struct PackedTones {
    pixels: Vec<[[u8; 4]; 8]>,
    group: usize,
}

impl PackedTones {
    pub fn new(tones: &[[u8; 4]], bits: usize) -> Self {
        let group = 8 / bits;
        let pixels = (0..256usize)
            .map(|byte| {
                let mut pixels = [[0; 4]; 8];
                for (index, pixel) in pixels[..group].iter_mut().enumerate() {
                    *pixel = tones[byte >> (8 - bits * (index + 1)) & ((1 << bits) - 1)];
                }
                pixels
            })
            .collect();
        Self { pixels, group }
    }

    pub fn paint(&self, line: &[u8], output: &mut [u8]) {
        match self.group {
            8 => self.paint_groups::<8>(line, output),
            4 => self.paint_groups::<4>(line, output),
            _ => self.paint_groups::<2>(line, output),
        }
    }

    fn paint_groups<const GROUP: usize>(&self, line: &[u8], output: &mut [u8]) {
        let (groups, rest) = output.as_chunks_mut::<4>().0.as_chunks_mut::<GROUP>();
        for (group, byte) in groups.iter_mut().zip(line) {
            group.copy_from_slice(&self.pixels[usize::from(*byte)][..GROUP]);
        }
        if let Some(byte) = line.get(groups.len()) {
            rest.copy_from_slice(&self.pixels[usize::from(*byte)][..rest.len()]);
        }
    }
}
