mod huffman;
mod matches;

use crate::share::both;
use crate::tables::NEARBY_DISTANCES;
use huffman::Writer;

pub fn encode(alpha: &[u8], width: usize, workers: usize) -> Vec<u8> {
    let colors = palette(alpha);
    let filter = if colors.len() > 16 { best_filter(alpha, width) } else { 0 };
    let plain = || encode_plane(alpha, width, 0, &colors);
    if filter == 0 {
        return plain();
    }
    let predicted = || {
        let values = filtered(alpha, width, filter);
        encode_plane(&values, width, filter, &palette(&values))
    };
    let workers = if alpha.len() < 1 << 15 { 1 } else { workers };
    let (plain, predicted) = both(plain, predicted, workers);
    if predicted.len() < plain.len() { predicted } else { plain }
}

fn palette(values: &[u8]) -> Vec<u8> {
    let mut present = [false; 256];
    for &v in values {
        present[v as usize] = true
    }
    (0..=255).filter(|&i| present[i as usize]).collect()
}

fn gradient(left: u8, top: u8, corner: u8) -> u8 {
    (i32::from(left) + i32::from(top) - i32::from(corner)).clamp(0, 255) as u8
}

fn filtered(alpha: &[u8], width: usize, filter: usize) -> Vec<u8> {
    let mut result = alpha.to_vec();
    for i in 1..width {
        result[i] = alpha[i].wrapping_sub(alpha[i - 1])
    }
    for start in (width..alpha.len()).step_by(width) {
        result[start] = alpha[start].wrapping_sub(alpha[start - width]);
        for i in start + 1..start + width {
            let predicted = match filter {
                1 => alpha[i - 1],
                2 => alpha[i - width],
                _ => gradient(alpha[i - 1], alpha[i - width], alpha[i - width - 1]),
            };
            result[i] = alpha[i].wrapping_sub(predicted);
        }
    }
    result
}

fn best_filter(alpha: &[u8], width: usize) -> usize {
    let mut used = [0u16; 4];
    for y in (2..alpha.len() / width - 1).step_by(2) {
        let mut mean = alpha[y * width];
        for i in (y * width + 2..(y + 1) * width - 1).step_by(2) {
            let (v, left, top) = (alpha[i], alpha[i - 1], alpha[i - width]);
            let predicted = [mean, left, top, gradient(left, top, alpha[i - width - 1])];
            for (mask, p) in used.iter_mut().zip(predicted) {
                *mask |= 1 << (v.abs_diff(p) >> 4)
            }
            mean = ((3 * u16::from(mean) + u16::from(v) + 2) >> 2) as u8;
        }
    }
    let scores = used.map(|mask| (0..16).filter(|&i| mask >> i & 1 != 0).sum::<usize>());
    (0..4).min_by_key(|&i| scores[i]).unwrap_or(0)
}

fn encode_plane(values: &[u8], width: usize, filter: usize, palette: &[u8]) -> Vec<u8> {
    let mut writer = Writer::default();
    if palette.len() <= 16 {
        writer.put(7, 3);
        writer.put(palette.len() - 1, 8);
        let mut previous = 0;
        let steps: Vec<_> = palette
            .iter()
            .map(|&v| {
                let diff = v.wrapping_sub(previous);
                previous = v;
                Token::literal(diff)
            })
            .collect();
        writer.stream(&steps, palette.len(), false);
        let bits = if palette.len() > 4 {
            4
        } else if palette.len() > 2 {
            2
        } else {
            1
        };
        let per_byte = 8 / bits;
        let packed_width = width.div_ceil(per_byte);
        let mut places = [0u8; 256];
        for (i, &v) in palette.iter().enumerate() {
            places[v as usize] = i as u8
        }
        let mut packed = Vec::with_capacity(packed_width * (values.len() / width));
        for row in values.chunks_exact(width) {
            for group in row.chunks(per_byte) {
                let mut byte = 0;
                for (i, &v) in group.iter().enumerate() {
                    byte |= places[v as usize] << (i * bits)
                }
                packed.push(byte);
            }
        }
        writer.put(0, 1);
        writer.stream(&matches::tokens(&packed, packed_width), packed_width, true);
    } else {
        writer.put(0, 1);
        writer.stream(&matches::tokens(values, width), width, true);
    }
    let stream = writer.finish();
    let mut result = Vec::with_capacity(1 + stream.len().min(values.len()));
    result.push((filter as u8) << 2 | u8::from(stream.len() < values.len()));
    result.extend_from_slice(if stream.len() < values.len() { &stream } else { values });
    result
}

const NEARBY: [u8; 128] = {
    let mut codes = [0; 128];
    let mut i = 0;
    while i < NEARBY_DISTANCES.len() {
        codes[NEARBY_DISTANCES[i] as usize] = (i + 1) as u8;
        i += 1;
    }
    codes
};

fn distance_code(distance: usize, width: usize) -> usize {
    if distance > 7usize.saturating_mul(width).saturating_add(8) {
        return distance + 120;
    }
    let (rows, rest) = (distance / width, distance % width);
    if rest <= 8 && rows < 8 {
        let code = NEARBY[rows * 16 + 8 - rest];
        if code > 0 {
            return code.into();
        }
    }
    if width - rest < 8 && rows < 7 {
        let code = NEARBY[(rows + 1) * 16 + 8 + width - rest];
        if code > 0 {
            return code.into();
        }
    }
    distance + 120
}

fn prefix(value: usize) -> (usize, usize, usize) {
    let value = value - 1;
    if value < 4 {
        return (value, 0, 0);
    }
    let bits = (usize::BITS - 2 - value.leading_zeros()) as usize;
    (2 * bits + 2 + ((value >> bits) & 1), bits, value & ((1 << bits) - 1))
}

#[derive(Clone, Copy, Default)]
struct Token(u32);

impl Token {
    fn literal(byte: u8) -> Self {
        Self(byte.into())
    }
    fn copy(length: usize, distance: usize) -> Self {
        Self((((length - 1) as u32) << 20) | distance as u32)
    }
    fn len(self) -> usize {
        (self.0 >> 20) as usize + 1
    }
    fn distance(self) -> usize {
        (self.0 & 0xfffff) as usize
    }
}

struct Frequencies {
    literals: [u32; 280],
    distances: [u32; 40],
}

impl Frequencies {
    fn new() -> Self {
        Self { literals: [0; 280], distances: [0; 40] }
    }
    fn add(&mut self, token: Token, width: usize) {
        if token.len() == 1 {
            self.literals[token.0 as usize] += 1
        } else {
            self.literals[256 + prefix(token.len()).0] += 1;
            self.distances[prefix(distance_code(token.distance(), width)).0] += 1;
        }
    }
}
