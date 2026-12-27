#[derive(Clone, Copy)]
pub enum Kind {
    Bytes,
    Pairs,
    Words { is_little_endian: bool },
    Longs { is_little_endian: bool },
    Half { is_little_endian: bool },
    Float { is_little_endian: bool },
    ShortFloat,
}

impl Kind {
    pub fn new(bits: usize, is_float: bool, is_little_endian: bool) -> Self {
        match (bits, is_float) {
            (12, _) => Self::Pairs,
            (16, false) => Self::Words { is_little_endian },
            (16, true) => Self::Half { is_little_endian },
            (32, false) => Self::Longs { is_little_endian },
            (32, true) => Self::Float { is_little_endian },
            _ => Self::Bytes,
        }
    }
}

#[inline(always)]
fn put<Value>(output: &mut [Value], values: impl Iterator<Item = Value>) {
    for (output, value) in output.iter_mut().zip(values) {
        *output = value;
    }
}

pub fn unpack_bytes(line: &[u8], bits: usize, output: &mut [u8]) {
    if bits == 8 {
        return put(output, line.iter().copied());
    }
    let mask = 0xff >> (8 - bits);
    let shifts = (0..8).step_by(bits).rev();
    put(output, line.iter().flat_map(|byte| shifts.clone().map(move |shift| byte >> shift & mask)));
}

pub fn unpack_words(line: &[u8], kind: Kind, output: &mut [u16]) {
    let pairs = line.as_chunks::<2>().0.iter();
    let longs = line.as_chunks::<4>().0.iter();
    match kind {
        Kind::Bytes => put(output, line.iter().map(|byte| u16::from(*byte))),
        Kind::Pairs => {
            let values = line.chunks(3).flat_map(|group| {
                let [a, b, c] = [0, 1, 2].map(|index| u16::from(group.get(index).copied().unwrap_or(0)));
                [a << 4 | b >> 4, (b & 15) << 8 | c]
            });
            put(output, values);
        }
        Kind::Words { is_little_endian: true } => put(output, pairs.map(|pair| u16::from_le_bytes(*pair))),
        Kind::Words { .. } => put(output, pairs.map(|pair| u16::from_be_bytes(*pair))),
        Kind::Half { is_little_endian: true } => {
            put(output, pairs.map(|pair| level(half(u16::from_le_bytes(*pair)))));
        }
        Kind::Half { .. } => put(output, pairs.map(|pair| level(half(u16::from_be_bytes(*pair))))),
        Kind::Longs { is_little_endian: true } => {
            put(output, longs.map(|word| shortened(u32::from_le_bytes(*word))));
        }
        Kind::Longs { .. } => put(output, longs.map(|word| shortened(u32::from_be_bytes(*word)))),
        Kind::Float { is_little_endian: true } => {
            put(output, longs.map(|word| level(f32::from_le_bytes(*word))));
        }
        Kind::ShortFloat => put(output, longs.map(|word| short_level(f32::from_be_bytes(*word)))),
        Kind::Float { .. } => put(output, longs.map(|word| level(f32::from_be_bytes(*word)))),
    }
}

#[derive(Default)]
pub struct Values<Value> {
    planes: Vec<Value>,
    woven: Vec<Value>,
    lifted: Vec<Value>,
}

impl<Value: Copy + Default> Values<Value> {
    pub fn plane(&mut self, index: usize, planes: usize, count: usize) -> &mut [Value] {
        self.planes.resize(planes * count, Value::default());
        &mut self.planes[index * count..(index + 1) * count]
    }

    pub fn pixels(&mut self, planes: usize) -> (&[Value], &mut Vec<Value>) {
        if planes == 1 {
            return (&self.planes, &mut self.lifted);
        }
        self.woven.resize(self.planes.len(), Value::default());
        weave(&self.planes, planes, &mut self.woven);
        (&self.woven, &mut self.lifted)
    }
}

fn weave<Value: Copy>(planes: &[Value], samples: usize, output: &mut [Value]) {
    let width = planes.len() / samples;
    let (first, rest) = planes.split_at(width);
    match samples {
        3 => {
            let (second, third) = rest.split_at(width);
            for (((pixel, a), b), c) in output.as_chunks_mut().0.iter_mut().zip(first).zip(second).zip(third) {
                *pixel = [*a, *b, *c];
            }
        }
        4 => {
            let (second, rest) = rest.split_at(width);
            let (third, fourth) = rest.split_at(width);
            let pixels = output.as_chunks_mut().0.iter_mut();
            for ((((pixel, a), b), c), d) in pixels.zip(first).zip(second).zip(third).zip(fourth) {
                *pixel = [*a, *b, *c, *d];
            }
        }
        _ => {
            for (channel, plane) in planes.chunks_exact(width).enumerate() {
                for (output, value) in output[channel..].iter_mut().step_by(samples).zip(plane) {
                    *output = *value;
                }
            }
        }
    }
}

#[inline(always)]
fn shortened(value: u32) -> u16 {
    ((u64::from(value) * 65535 + 0x7fff_ffff) / 0xffff_ffff) as u16
}

#[inline(always)]
fn level(value: f32) -> u16 {
    (f64::from(value.clamp(0.0, 1.0)) * 65535.0 + 0.5) as u16
}

#[inline(always)]
fn short_level(value: f32) -> u16 {
    (value.clamp(0.0, 1.0) * 65535.0 + 0.5) as u16
}

fn half(value: u16) -> f32 {
    let sign = u32::from(value & 0x8000) << 16;
    let rest = u32::from(value & 0x7fff);
    let scale = f32::from_bits(0x7780_0000);
    let number = f32::from_bits(rest << 13) * scale;
    let infinity = if rest >= 0x7c00 { 0x7f80_0000 } else { 0 };
    f32::from_bits(number.to_bits() | infinity | sign)
}
