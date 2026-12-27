use crate::bands::paint_bands;
use crate::{HEADER_BYTES, MAXIMUM_BYTES, MAXIMUM_PIXELS, MAXIMUM_SIDE};

const SLIGHTLY_MORE_THAN_255: f32 = 255.0 + 1024.0 * f32::EPSILON;
const ROUNDS_TO_WHOLE: f32 = (1 << 23) as f32;

pub fn bitmap_bytes(width: usize, height: usize) -> Option<usize> {
    let sides = 1..=MAXIMUM_SIDE;
    if !sides.contains(&width) || !sides.contains(&height) || width * height > MAXIMUM_PIXELS {
        return None;
    }
    Some(HEADER_BYTES + width * height * 4).filter(|size| *size <= MAXIMUM_BYTES)
}

pub fn write_bitmap(width: usize, height: usize, premultiplied_rgba: &[u8]) -> Option<Vec<u8>> {
    let size = bitmap_bytes(width, height)?;
    let pixel_bytes = size - HEADER_BYTES;
    if premultiplied_rgba.len() != pixel_bytes {
        return None;
    }
    let mut bitmap = vec![0; size];
    let (header, pixels) = bitmap.split_at_mut(HEADER_BYTES);
    let fields = [HEADER_BYTES as u32, width as u32, height as u32, 0x20_0001, 0, pixel_bytes as u32];
    for (output, field) in header.as_chunks_mut().0.iter_mut().zip(fields) {
        *output = field.to_le_bytes();
    }
    let row_bytes = width * 4;
    paint_bands(pixels, row_bytes, pixel_bytes, |first_row, band| {
        let rows = premultiplied_rgba.chunks_exact(row_bytes).rev().skip(first_row);
        for (input, output) in rows.zip(band.chunks_exact_mut(row_bytes)) {
            write_row(input, output);
        }
    });
    Some(bitmap)
}

fn write_row(input: &[u8], output: &mut [u8]) {
    let input = input.as_chunks::<4>().0;
    let words = input.iter().map(|pixel| u32::from_le_bytes(*pixel));
    let pixels = words.clone().zip(output.as_chunks_mut().0);
    if words.fold(u32::MAX, |all, pixel| all & pixel) >> 24 == 255 {
        for (pixel, output) in pixels {
            *output = (pixel & 0xff00_ff00 | pixel >> 16 & 255 | (pixel & 255) << 16).to_le_bytes();
        }
    } else {
        for (pixel, output) in pixels {
            let alpha = pixel >> 24;
            let factor = if alpha == 0 { 0.0 } else { SLIGHTLY_MORE_THAN_255 / alpha as i32 as f32 };
            let [red, green, blue] = [0, 8, 16].map(|shift| {
                let value = (pixel >> shift & 255) as i32 as f32 * factor;
                (if value < 255.0 { value } else { 255.0 } + ROUNDS_TO_WHOLE).to_bits() & 255
            });
            *output = (blue | green << 8 | red << 16 | alpha << 24).to_le_bytes();
        }
    }
}
