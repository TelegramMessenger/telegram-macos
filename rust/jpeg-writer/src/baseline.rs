use crate::parts::{share, threads_for};
use crate::stream::{Writer, codes, frame, header, ordered, quantization, segment};
use crate::tables::{AC_C, AC_Y, DC_C, DC_Y, ZIGZAG, ZIGZAG_INDEX};
use std::array;
use std::ops::Range;
use std::sync::LazyLock;

const PART: usize = 65533 - 14;
const THREAD_PIXELS: usize = 1 << 19;
const THREAD_PARTS: usize = 4;
const DC_AC: [&[u8]; 4] = [&DC_Y, &AC_Y, &DC_C, &AC_C];
static CODES: LazyLock<[[u32; 256]; 4]> = LazyLock::new(|| DC_AC.map(codes));

pub fn encode(width: i64, height: i64, rgba: &[u8], quality: f64, profile: Option<&[u8]>) -> Option<Vec<u8>> {
    encode_on(width, height, rgba, quality, profile, 0)
}

pub fn encode_on(
    width: i64,
    height: i64,
    rgba: &[u8],
    quality: f64,
    profile: Option<&[u8]>,
    threads: usize,
) -> Option<Vec<u8>> {
    if !(1..=65500).contains(&width)
        || !(1..=65500).contains(&height)
        || width * height > 16 << 20
        || rgba.len() != (width * height * 4) as usize
        || !(0.0..=1.0).contains(&quality)
    {
        return None;
    }
    let (w, h) = (width as usize, height as usize);
    let mut file = header();
    if let Some(icc) = profile {
        if !(128..=PART * 255).contains(&icc.len()) {
            return None;
        }
        let count = icc.len().div_ceil(PART);
        file.reserve(icc.len() + 18 * count);
        for (i, part) in icc.chunks(PART).enumerate() {
            file.extend_from_slice(&[255, 0xe2]);
            file.extend_from_slice(&((part.len() + 16) as u16).to_be_bytes());
            file.extend_from_slice(b"ICC_PROFILE\0");
            file.extend_from_slice(&[(i + 1) as u8, count as u8]);
            file.extend_from_slice(part);
        }
    }
    let tables = quantization(((quality * 100.).round() as u32).max(1));
    let mut quant = Vec::with_capacity(130);
    for (i, table) in tables.iter().enumerate() {
        quant.push(i as u8);
        quant.extend_from_slice(&ordered(table))
    }
    segment(&mut file, 0xdb, &quant);
    frame(&mut file, w, h, false);
    segment(&mut file, 0xc4, &DC_AC.concat());
    segment(&mut file, 0xda, &[3, 1, 0, 2, 0x11, 3, 0x11, 0, 63, 0]);
    let scales = tables.map(scales);
    let mut writer = Writer::default();
    let pixels = rgba.as_chunks::<4>().0;
    let threads = threads_for(w * h / THREAD_PIXELS, threads);
    if threads > 1 {
        let lines = h.div_ceil(8 * threads * THREAD_PARTS) * 8;
        let mut parts: Vec<_> = (0..h.div_ceil(lines)).map(|_| None).collect();
        share(threads, parts.iter_mut().enumerate(), |(i, part)| {
            let (mut writer, mut bytes) = (Writer::unstuffed(), Vec::new());
            strips(pixels, w, h, i * lines..h.min((i + 1) * lines), &scales, &mut writer, &mut bytes);
            *part = Some((writer, bytes));
        });
        let size: usize = parts.iter().flatten().map(|(_, bytes)| bytes.len()).sum();
        file.reserve(size + size / 64);
        for part in parts {
            let (rest, bytes) = part?;
            writer.join(&mut file, &bytes, &rest);
        }
    } else {
        strips(pixels, w, h, 0..h, &scales, &mut writer, &mut file);
    }
    writer.finish(&mut file);
    file.extend_from_slice(&[255, 217]);
    Some(file)
}

fn strips(
    pixels: &[[u8; 4]],
    w: usize,
    h: usize,
    lines: Range<usize>,
    scales: &[[f32; 64]; 2],
    writer: &mut Writer,
    file: &mut Vec<u8>,
) {
    let mut previous = [0; 3];
    let mut strip = array::from_fn::<_, 3, _>(|_| vec![0f32; w * 8]);
    for top in (lines.start.saturating_sub(8)..lines.end).step_by(8) {
        let above = top < lines.start;
        for y in 0..8 {
            let start = (top + y).min(h - 1) * w;
            let [yr, cb, cr] = strip.each_mut().map(|row| &mut row[y * w..(y + 1) * w]);
            for (i, &pixel) in pixels[start..start + w].iter().enumerate() {
                let word = u32::from_le_bytes(pixel);
                let a = word >> 24;
                let get = |shift: u32| (255 - a.saturating_sub((word >> shift) & 255)) as f32;
                let (r, g, b) = (get(0), get(8), get(16));
                let luma = 0.299 * r + 0.587 * g + 0.114 * b;
                yr[i] = luma - 128.;
                cb[i] = (b - luma) / 1.772;
                cr[i] = (r - luma) / 1.402;
            }
        }
        let first = if above { (w - 1) / 8 * 8 } else { 0 };
        for left in (first..w).step_by(8) {
            let flat = left + 8 <= w
                && (0..8).all(|y| {
                    let pos = (top + y).min(h - 1) * w + left;
                    pixels[pos..pos + 8].iter().all(|p| *p == pixels[top * w + left])
                });
            for channel in 0..3 {
                let kind = channel.min(1);
                let mut levels = [0i32; 64];
                let mut mask = 0u64;
                if flat {
                    let pair = strip[channel][left] * 2.;
                    let row = pair + pair + pair + pair;
                    let twice = row + row;
                    levels[0] = ((twice + twice + twice + twice) * scales[kind][0]).round() as i32;
                } else {
                    let plane = &strip[channel];
                    let input = if left + 8 <= w {
                        array::from_fn(|y| {
                            let start = y * w + left;
                            let mut row = [0.; 8];
                            row.copy_from_slice(&plane[start..start + 8]);
                            row
                        })
                    } else {
                        array::from_fn(|y| array::from_fn(|x| plane[y * w + (x + left).min(w - 1)]))
                    };
                    let values = transform(transform(input));
                    let mut found = [0u16; 8];
                    for (y, row) in values.iter().enumerate() {
                        for (x, &value) in row.iter().enumerate() {
                            let index = y * 8 + x;
                            let level = round_coefficient(value * scales[kind][index]);
                            levels[index] = level;
                            found[x] |= u16::from(level != 0) << y;
                        }
                    }
                    let mut pending = u64::from_le_bytes(found.map(|v| v as u8)) & !1;
                    while pending != 0 {
                        mask |= 1u64 << ZIGZAG_INDEX[pending.trailing_zeros() as usize];
                        pending &= pending - 1;
                    }
                }
                let difference = levels[0] - previous[channel];
                previous[channel] = levels[0];
                if above {
                    continue;
                }
                put(writer, file, &CODES[2 * kind], 0, difference);
                let codes = &CODES[2 * kind + 1];
                let mut last = 0;
                while mask != 0 {
                    let i = mask.trailing_zeros() as usize;
                    mask &= mask - 1;
                    let mut zeros = i - last - 1;
                    while zeros >= 16 {
                        writer.put(file, codes[0xf0], 0, 0);
                        zeros -= 16
                    }
                    put(writer, file, codes, zeros, levels[ZIGZAG[i]]);
                    last = i;
                }
                if last < 63 {
                    writer.put(file, codes[0], 0, 0)
                }
            }
        }
    }
}

#[inline(always)]
fn round_coefficient(value: f32) -> i32 {
    (value + 0.5f32.next_down().copysign(value)) as i32
}

fn scales(table: [u8; 64]) -> [f32; 64] {
    let aan = [1f32, 1.387_039_9, 1.306_562_9, 1.175_875_5, 1., 0.78569496, 0.541_196_1, 0.27589938];
    array::from_fn(|i| 1. / (8. * aan[i / 8] * aan[i % 8]) / f32::from(table[i]))
}

#[inline(always)]
fn transform(input: [[f32; 8]; 8]) -> [[f32; 8]; 8] {
    let mut output = [[0.; 8]; 8];
    for (i, [a, b, c, d, e, f, g, h]) in input.into_iter().enumerate() {
        let (p0, p1, p2, p3) = (a + h, b + g, c + f, d + e);
        let (m0, m1, m2, m3) = (a - h, b - g, c - f, d - e);
        let even = (p0 - p3 + p1 - p2) * std::f32::consts::FRAC_1_SQRT_2;
        let p = m3 + c - f;
        let q = (m2 + b - g) * std::f32::consts::FRAC_1_SQRT_2;
        let r = m1 + a - h;
        let shared = (p - r) * 0.38268343;
        let low = r * 1.306_562_9 + shared;
        let high = p * 0.541_196_1 + shared;
        output[0][i] = p0 + p3 + p1 + p2;
        output[4][i] = p0 + p3 - p1 - p2;
        output[2][i] = p0 - p3 + even;
        output[6][i] = p0 - p3 - even;
        output[1][i] = m0 + q + low;
        output[7][i] = m0 + q - low;
        output[3][i] = m0 - q - high;
        output[5][i] = m0 - q + high;
    }
    output
}

#[inline]
fn put(writer: &mut Writer, file: &mut Vec<u8>, codes: &[u32; 256], zeros: usize, value: i32) {
    let size = 32 - value.unsigned_abs().leading_zeros();
    let bits = (value + (value >> 31)) as u32 & ((1 << size) - 1);
    writer.put(file, codes[zeros * 16 + size as usize], bits, size);
}

#[cfg(test)]
mod tests {
    use super::round_coefficient;

    #[test]
    fn jpeg_rounding_at_half_steps() {
        for i in -2048..=2048 {
            let half = i as f32 + 0.5;
            for value in [half.next_down(), half, half.next_up()] {
                assert_eq!(round_coefficient(value), value.round() as i32);
            }
        }
    }
}
