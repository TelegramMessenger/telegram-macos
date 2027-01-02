pub fn undo_bytes(line: &mut [u8], step: usize) {
    match step {
        1 => undo::<1>(line),
        2 => undo::<2>(line),
        3 => undo::<3>(line),
        4 => undo::<4>(line),
        _ => {
            for index in step..line.len() {
                line[index] = line[index].wrapping_add(line[index - step]);
            }
        }
    }
}

fn undo<const STEP: usize>(line: &mut [u8]) {
    let mut last = [0u8; STEP];
    let (pixels, rest) = line.as_chunks_mut::<STEP>();
    for pixel in pixels {
        for (value, last) in pixel.iter_mut().zip(&mut last) {
            *last = last.wrapping_add(*value);
            *value = *last;
        }
    }
    for (value, last) in rest.iter_mut().zip(&last) {
        *value = value.wrapping_add(*last);
    }
}

pub fn undo_integers(line: &mut [u8], bits: usize, step: usize, is_little_endian: bool) {
    match (bits, is_little_endian) {
        (8, _) => undo_bytes(line, step),
        (16, true) => undo_words(line, step, u16::from_le_bytes, u16::to_le_bytes, u16::wrapping_add),
        (16, false) => undo_words(line, step, u16::from_be_bytes, u16::to_be_bytes, u16::wrapping_add),
        (_, true) => undo_words(line, step, u32::from_le_bytes, u32::to_le_bytes, u32::wrapping_add),
        (_, false) => undo_words(line, step, u32::from_be_bytes, u32::to_be_bytes, u32::wrapping_add),
    }
}

#[inline(always)]
fn undo_words<Word: Copy + Default, const SIZE: usize>(
    line: &mut [u8],
    step: usize,
    from: impl Fn([u8; SIZE]) -> Word,
    to: impl Fn(Word) -> [u8; SIZE],
    add: impl Fn(Word, Word) -> Word,
) {
    let words = line.as_chunks_mut::<SIZE>().0;
    let mut last = [Word::default(); 8];
    let last = &mut last[..step];
    if let ([red, green, blue], pixels) = (&mut *last, words.as_chunks_mut::<3>().0) {
        for pixel in pixels {
            *red = add(*red, from(pixel[0]));
            *green = add(*green, from(pixel[1]));
            *blue = add(*blue, from(pixel[2]));
            *pixel = [to(*red), to(*green), to(*blue)];
        }
        return;
    }
    match step {
        1 => undo_pixels::<Word, SIZE, 1>(words, &from, &to, &add),
        2 => undo_pixels::<Word, SIZE, 2>(words, &from, &to, &add),
        4 => undo_pixels::<Word, SIZE, 4>(words, &from, &to, &add),
        _ => {
            for pixel in words.chunks_mut(step) {
                for (word, last) in pixel.iter_mut().zip(&mut *last) {
                    *last = add(*last, from(*word));
                    *word = to(*last);
                }
            }
        }
    }
}

#[inline(always)]
fn undo_pixels<Word: Copy + Default, const SIZE: usize, const STEP: usize>(
    words: &mut [[u8; SIZE]],
    from: &impl Fn([u8; SIZE]) -> Word,
    to: &impl Fn(Word) -> [u8; SIZE],
    add: &impl Fn(Word, Word) -> Word,
) {
    let mut last = [Word::default(); STEP];
    let (pixels, rest) = words.as_chunks_mut::<STEP>();
    for pixel in pixels {
        for (word, last) in pixel.iter_mut().zip(&mut last) {
            *last = add(*last, from(*word));
            *word = to(*last);
        }
    }
    for (word, last) in rest.iter_mut().zip(&mut last) {
        *last = add(*last, from(*word));
        *word = to(*last);
    }
}

pub fn undo_float(line: &mut Vec<u8>, scratch: &mut Vec<u8>, size: usize, step: usize, is_little_endian: bool) {
    undo_bytes(line, step);
    scratch.resize(line.len(), 0);
    if size == 4 && line.len() >= 4 && line.len() / (line.len() / 4) == 4 {
        unshuffle_four(line, scratch, is_little_endian);
    } else if size == 2 && (line.len() >= 4 || line.len() == 2) {
        unshuffle_two(line, scratch, is_little_endian);
    } else {
        let count = line.len() / size;
        for (plane, values) in line.chunks_exact(count).enumerate() {
            let offset = if is_little_endian { size - 1 - plane } else { plane };
            for (value, sample) in values.iter().zip(scratch.chunks_exact_mut(size)) {
                sample[offset] = *value;
            }
        }
    }
    std::mem::swap(line, scratch);
}

#[inline(always)]
fn unshuffle_four(line: &[u8], scratch: &mut [u8], is_little_endian: bool) {
    let count = line.len() / 4;
    let (p0, rest) = line[..count * 4].split_at(count);
    let (p1, rest) = rest.split_at(count);
    let (p2, p3) = rest.split_at(count);
    let (a, b, c, d) = if is_little_endian { (p3, p2, p1, p0) } else { (p0, p1, p2, p3) };
    let (out_blocks, out_tail) = scratch.as_chunks_mut::<4>().0.as_chunks_mut::<16>();
    let (ab, at) = a.as_chunks::<16>();
    let (bb, bt) = b.as_chunks::<16>();
    let (cb, ct) = c.as_chunks::<16>();
    let (db, dt) = d.as_chunks::<16>();
    for ((((dst, x), y), z), w) in out_blocks.iter_mut().zip(ab).zip(bb).zip(cb).zip(db) {
        *dst = std::array::from_fn(|i| [x[i], y[i], z[i], w[i]]);
    }
    for ((((dst, &x), &y), &z), &w) in out_tail.iter_mut().zip(at).zip(bt).zip(ct).zip(dt) {
        *dst = [x, y, z, w];
    }
}

#[inline(always)]
fn unshuffle_two(line: &[u8], scratch: &mut [u8], is_little_endian: bool) {
    let count = line.len() / 2;
    let (p0, p1) = line[..count * 2].split_at(count);
    let (a, b) = if is_little_endian { (p1, p0) } else { (p0, p1) };
    let (out_blocks, out_tail) = scratch.as_chunks_mut::<2>().0.as_chunks_mut::<16>();
    let (ab, at) = a.as_chunks::<16>();
    let (bb, bt) = b.as_chunks::<16>();
    for ((dst, x), y) in out_blocks.iter_mut().zip(ab).zip(bb) {
        *dst = std::array::from_fn(|i| [x[i], y[i]]);
    }
    for ((dst, &x), &y) in out_tail.iter_mut().zip(at).zip(bt) {
        *dst = [x, y];
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_undo_float(
        line: &mut Vec<u8>,
        scratch: &mut Vec<u8>,
        size: usize,
        step: usize,
        is_little_endian: bool,
    ) {
        undo_bytes(line, step);
        scratch.resize(line.len(), 0);
        let count = line.len() / size;
        for (plane, values) in line.chunks_exact(count).enumerate() {
            let offset = if is_little_endian { size - 1 - plane } else { plane };
            for (value, sample) in values.iter().zip(scratch.chunks_exact_mut(size)) {
                sample[offset] = *value;
            }
        }
        std::mem::swap(line, scratch);
    }

    fn seeded(len: usize, seed: u64) -> Vec<u8> {
        let mut state = seed;
        (0..len)
            .map(|_| {
                state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
                (state >> 40) as u8
            })
            .collect()
    }

    #[test]
    fn undo_float_four_matches_reference_across_lengths_and_orders() {
        for is_little_endian in [false, true] {
            for len in [4, 8, 9, 12, 13, 14, 16, 20, 60, 64, 65, 68, 124, 128, 132, 260, 4096, 4099] {
                for step in [1, 2, 3, 4, 5] {
                    let input = seeded(len, 0x9e37_79b9_7f4a_7c15 ^ len as u64 ^ (step as u64) << 16);
                    let mut fast = input.clone();
                    let mut expected = input;
                    let mut fast_scratch = vec![0xaa; len.saturating_sub(3)];
                    let mut ref_scratch = fast_scratch.clone();
                    undo_float(&mut fast, &mut fast_scratch, 4, step, is_little_endian);
                    reference_undo_float(&mut expected, &mut ref_scratch, 4, step, is_little_endian);
                    assert_eq!(fast, expected, "le={is_little_endian} len={len} step={step}");
                    assert_eq!(fast_scratch, ref_scratch, "scratch le={is_little_endian} len={len} step={step}");
                }
            }
        }
    }

    #[test]
    fn undo_float_two_matches_reference_across_lengths_and_orders() {
        for is_little_endian in [false, true] {
            for len in [2, 4, 5, 6, 7, 30, 32, 33, 34, 64, 65, 66, 256, 257] {
                for step in [1, 2, 3, 4] {
                    let input = seeded(len, 0x1234_5678_9abc_def0 ^ len as u64 ^ (step as u64) << 16);
                    let mut fast = input.clone();
                    let mut expected = input;
                    let mut fast_scratch = vec![0x55; len.saturating_sub(1)];
                    let mut ref_scratch = fast_scratch.clone();
                    undo_float(&mut fast, &mut fast_scratch, 2, step, is_little_endian);
                    reference_undo_float(&mut expected, &mut ref_scratch, 2, step, is_little_endian);
                    assert_eq!(fast, expected, "size=2 le={is_little_endian} len={len} step={step}");
                    assert_eq!(fast_scratch, ref_scratch, "size=2 scratch le={is_little_endian} len={len} step={step}");
                }
            }
        }
    }

    #[test]
    fn undo_float_four_length_fifteen_matches_reference_panic() {
        for is_little_endian in [false, true] {
            let fast = std::panic::catch_unwind(|| {
                let mut line = seeded(15, 0x55aa);
                let mut scratch = vec![0; 15];
                undo_float(&mut line, &mut scratch, 4, 1, is_little_endian);
            });
            let expected = std::panic::catch_unwind(|| {
                let mut line = seeded(15, 0x55aa);
                let mut scratch = vec![0; 15];
                reference_undo_float(&mut line, &mut scratch, 4, 1, is_little_endian);
            });
            assert_eq!(fast.is_err(), expected.is_err(), "le={is_little_endian}");
            assert!(fast.is_err(), "le={is_little_endian}");
        }
    }
}
