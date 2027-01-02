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
    match bits {
        1 => spread::<1, 8>(line, output),
        2 => spread::<2, 4>(line, output),
        4 => spread::<4, 2>(line, output),
        8 => put(output, line.iter().copied()),
        _ => unpack_bits(line, bits, output),
    }
}

fn unpack_bits(line: &[u8], bits: usize, output: &mut [u8]) {
    let mask = 0xff >> (8 - bits);
    let shifts = (0..8).step_by(bits).rev();
    put(output, line.iter().flat_map(|byte| shifts.clone().map(move |shift| byte >> shift & mask)));
}

/// Every whole byte of `line` that has room for all its `PER` values is split in a fixed-size loop,
/// the rest goes through the general path.
fn spread<const BITS: usize, const PER: usize>(line: &[u8], output: &mut [u8]) {
    let mask = 0xff >> (8 - BITS);
    let (chunks, _) = output.as_chunks_mut::<PER>();
    let count = chunks.len().min(line.len());
    for (chunk, byte) in chunks.iter_mut().zip(line) {
        *chunk = std::array::from_fn(|index| byte >> (8 - BITS * (index + 1)) & mask);
    }
    unpack_bits(&line[count..], BITS, &mut output[count * PER..]);
}

pub fn unpack_words(line: &[u8], kind: Kind, output: &mut [u16]) {
    let pairs = line.as_chunks::<2>().0.iter();
    let longs = line.as_chunks::<4>().0.iter();
    match kind {
        Kind::Bytes => put(output, line.iter().map(|byte| u16::from(*byte))),
        Kind::Pairs => {
            let (groups, _) = line.as_chunks::<3>();
            let (pairs, _) = output.as_chunks_mut::<2>();
            let count = groups.len().min(pairs.len());
            for (pair, &[a, b, c]) in pairs.iter_mut().zip(groups) {
                let [a, b, c] = [a, b, c].map(u16::from);
                *pair = [a << 4 | b >> 4, (b & 15) << 8 | c];
            }
            let values = line[count * 3..].chunks(3).flat_map(|group| {
                let [a, b, c] = [0, 1, 2].map(|index| u16::from(group.get(index).copied().unwrap_or(0)));
                [a << 4 | b >> 4, (b & 15) << 8 | c]
            });
            put(&mut output[count * 2..], values);
        }
        Kind::Words { is_little_endian: true } => put(output, pairs.map(|pair| u16::from_le_bytes(*pair))),
        Kind::Words { .. } => put(output, pairs.map(|pair| u16::from_be_bytes(*pair))),
        Kind::Half { is_little_endian: true } => {
            let levels = half_levels();
            put(output, pairs.map(|pair| levels[usize::from(u16::from_le_bytes(*pair))]));
        }
        Kind::Half { .. } => {
            let levels = half_levels();
            put(output, pairs.map(|pair| levels[usize::from(u16::from_be_bytes(*pair))]));
        }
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

/// `level(half(bits))` for every 16-bit pattern, built on first use.
fn half_levels() -> &'static [u16; 1 << 16] {
    static LEVELS: std::sync::OnceLock<Box<[u16; 1 << 16]>> = std::sync::OnceLock::new();
    LEVELS.get_or_init(|| {
        let levels: Box<[u16]> = (0..=u16::MAX).map(|bits| level(half(bits))).collect();
        levels.try_into().expect("one level for each of the 65536 patterns")
    })
}

fn half(value: u16) -> f32 {
    let sign = u32::from(value & 0x8000) << 16;
    let rest = u32::from(value & 0x7fff);
    let scale = f32::from_bits(0x7780_0000);
    let number = f32::from_bits(rest << 13) * scale;
    let infinity = if rest >= 0x7c00 { 0x7f80_0000 } else { 0 };
    f32::from_bits(number.to_bits() | infinity | sign)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn small_depths_match_the_general_path_for_every_length() {
        let line: Vec<u8> = (0..40u32).map(|index| (index * 37 + 11) as u8).collect();
        for bits in [1, 2, 4] {
            for length in 0..line.len() {
                for room in 0..(length * 8 / bits + 12) {
                    let (mut fast, mut general) = (vec![7; room], vec![7; room]);
                    unpack_bytes(&line[..length], bits, &mut fast);
                    unpack_bits(&line[..length], bits, &mut general);
                    assert_eq!(fast, general, "bits={bits} length={length} room={room}");
                }
            }
        }
    }

    #[test]
    fn twelve_bit_samples_follow_three_byte_groups_and_a_short_tail() {
        let line = [0x12, 0x34, 0x56, 0x9a, 0xbc, 0xde, 0xf1, 0x23];
        let mut output = [0u16; 7];
        unpack_words(&line, Kind::Pairs, &mut output);
        assert_eq!(output, [0x123, 0x456, 0x9ab, 0xcde, 0xf12, 0x300, 0]);
        let mut short = [0u16; 3];
        unpack_words(&line, Kind::Pairs, &mut short);
        assert_eq!(short, [0x123, 0x456, 0x9ab]);
    }
}
