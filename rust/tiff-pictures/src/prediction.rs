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
    for pixel in words.chunks_mut(step) {
        for (word, last) in pixel.iter_mut().zip(&mut *last) {
            *last = add(*last, from(*word));
            *word = to(*last);
        }
    }
}

pub fn undo_float(line: &mut Vec<u8>, scratch: &mut Vec<u8>, size: usize, step: usize, is_little_endian: bool) {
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
