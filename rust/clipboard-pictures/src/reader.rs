use crate::bands::paint_bands;
use crate::channel::Channel;
use crate::palette::Palette;
use crate::{HEADER_BYTES, MAXIMUM_PASTED_BITMAP_BYTES, MAXIMUM_SIDE};

const MOST_COLORS: u32 = 256;
const EVEN_BYTES: u32 = 0xff_00ff;
const RGB: [u32; 3] = [0xff_0000, 0xff00, 0xff];

enum Format<'a> {
    Indexed(Palette<'a>),
    Rgb,
    Bytes([u32; 3]),
    BytesAndAlpha([u32; 3], u32),
    Fields([Channel; 3], Option<Channel>),
}

pub struct Bitmap<'a> {
    pub width: usize,
    pub height: usize,
    halvings: u32,
    source_width: usize,
    row_bytes: usize,
    is_top_down: bool,
    format: Format<'a>,
    pixels: &'a [u8],
}

impl<'a> Bitmap<'a> {
    pub fn new(bytes: &'a [u8], maximum_pixels: usize) -> Option<Self> {
        if !(HEADER_BYTES..=MAXIMUM_PASTED_BITMAP_BYTES).contains(&bytes.len()) {
            return None;
        }
        let word = |place: usize| bytes.get(place..)?.first_chunk().map(|word| u32::from_le_bytes(*word));
        let header = word(0)? as usize;
        let (width, height) = (word(4)? as i32, word(8)? as i32);
        let (source_width, source_height) = (usize::try_from(width).ok()?, height.unsigned_abs() as usize);
        let sides = 1..=MAXIMUM_SIDE;
        if ![40, 52, 56, 108, 124].contains(&header)
            || header > bytes.len()
            || !sides.contains(&source_width)
            || !sides.contains(&source_height)
        {
            return None;
        }
        let bits = match word(12)? {
            0x01_0001 => 1,
            0x04_0001 => 4,
            0x08_0001 => 8,
            0x18_0001 => 24,
            0x20_0001 => 32,
            _ => return None,
        };
        let mut offset = header;
        let mut masks = RGB;
        let mut alpha = None;
        let compression = word(16)?;
        match (compression, header, bits) {
            (0, 56.., 32) => alpha = Channel::new(word(52)?).filter(|channel| channel.shift >= 24),
            (0, ..) => {}
            (3, _, 32) | (6, 40, 32) => {
                masks = [word(40)?, word(44)?, word(48)?];
                if header == 40 {
                    offset += if compression == 6 { 16 } else { 12 };
                }
                let alpha_mask = if offset >= 56 { word(52)? } else { 0 };
                let [red, green, blue] = masks;
                let is_separate = red & green | (red | green) & blue | (red | green | blue) & alpha_mask == 0;
                if !is_separate || compression == 6 && alpha_mask == 0 {
                    return None;
                }
                if alpha_mask != 0 {
                    alpha = Some(Channel::new(alpha_mask)?);
                }
            }
            _ => return None,
        }
        let declared = word(32)?;
        let indexed = bits <= 8;
        // Sparse 1-bit input must not make decoding more expensive than a full 32-bit DIB at the byte limit.
        if indexed
            && (!matches!(header, 40 | 108 | 124) || source_width * source_height > MAXIMUM_PASTED_BITMAP_BYTES / 4)
        {
            return None;
        }
        let palette = if indexed && declared == 0 { 1 << bits } else { declared };
        if palette > MOST_COLORS || indexed && palette > 1 << bits {
            return None;
        }
        let table = bytes.get(offset..)?.get(..palette as usize * 4)?.as_chunks::<4>().0;
        offset += palette as usize * 4;
        let row_bytes = (source_width * bits).div_ceil(32) * 4;
        let pixels = bytes.get(offset..)?.get(..row_bytes.checked_mul(source_height)?)?;
        let [red, green, blue] = masks.map(Channel::new);
        let colors = [red?, green?, blue?];
        let shifts = colors.each_ref().map(|channel| channel.shift);
        let are_bytes = colors.iter().chain(&alpha).all(Channel::is_byte);
        let format = match alpha {
            _ if indexed => Format::Indexed(Palette::new(bits, table, pixels, row_bytes, source_width)?),
            _ if bits == 24 => Format::Rgb,
            None if compression == 0 && has_alpha(pixels) => Format::BytesAndAlpha(shifts, 24),
            None if are_bytes => Format::Bytes(shifts),
            Some(alpha) if are_bytes => Format::BytesAndAlpha(shifts, alpha.shift),
            alpha => Format::Fields(colors, alpha),
        };
        let is_top_down = height < 0;
        let (mut width, mut height, mut halvings) = (source_width, source_height, 0);
        while width * height > maximum_pixels && width.min(height) > 1 {
            (width, height, halvings) = (width / 2, height / 2, halvings + 1);
        }
        Some(Self { width, height, halvings, source_width, row_bytes, is_top_down, format, pixels })
    }

    pub fn premultiplied_rgba(&self) -> Vec<u8> {
        let mut output = vec![0; self.width * self.height * 4];
        let _ = self.paint_into(&mut output);
        output
    }

    pub fn paint_into(&self, output: &mut [u8]) -> bool {
        let Some(expected) = self.width.checked_mul(self.height).and_then(|n| n.checked_mul(4)) else {
            return false;
        };
        if output.len() != expected {
            return false;
        }
        paint_bands(output, self.width * 4, self.pixels.len(), |row, band| self.paint(row, band));
        true
    }

    pub fn paint(&self, first_row: usize, output: &mut [u8]) {
        let row_bytes = self.width * 4;
        let mut spare = vec![0; if self.halvings > 0 { self.source_width * 16 } else { 0 }];
        for (row, output) in (first_row..self.height).zip(output.chunks_exact_mut(row_bytes)) {
            self.paint_halved(self.halvings, row, output, &mut spare);
        }
    }

    fn paint_halved(&self, halvings: u32, row: usize, output: &mut [u8], spare: &mut [u8]) {
        let Some(before) = halvings.checked_sub(1) else {
            return self.paint_row(row, output);
        };
        let row_bytes = (self.source_width >> before) * 4;
        let (upper, spare) = spare.split_at_mut(row_bytes);
        let (lower, spare) = spare.split_at_mut(row_bytes);
        self.paint_halved(before, row * 2, upper, spare);
        self.paint_halved(before, row * 2 + 1, lower, spare);
        let pairs = upper.as_chunks::<8>().0.iter().zip(lower.as_chunks::<8>().0);
        for (output, (upper, lower)) in output.as_chunks_mut::<4>().0.iter_mut().zip(pairs) {
            let ([first, second], [third, fourth]) = (pixels(*upper), pixels(*lower));
            let sum = |shift: u32| {
                [first, second, third, fourth].iter().map(|pixel| pixel >> shift & EVEN_BYTES).sum::<u32>() + 0x2_0002
            };
            *output = (sum(0) >> 2 & EVEN_BYTES | (sum(8) >> 2 & EVEN_BYTES) << 8).to_le_bytes();
        }
    }

    fn paint_row(&self, row: usize, output: &mut [u8]) {
        let rows = self.pixels.len() / self.row_bytes;
        let row = if self.is_top_down { row } else { rows - 1 - row };
        let input = &self.pixels[row * self.row_bytes..][..self.row_bytes];
        match &self.format {
            Format::Indexed(palette) => palette.paint(input, output),
            Format::Rgb => each(input, output, |[blue, green, red]| [red, green, blue, 255]),
            Format::Bytes(shifts) => opaque(input, output, *shifts),
            Format::BytesAndAlpha(shifts, alpha) if is_opaque(input, *alpha) => opaque(input, output, *shifts),
            Format::BytesAndAlpha(shifts, alpha) => each(input, output, |pixel| {
                let pixel = u32::from_le_bytes(pixel);
                premultiplied(shifts.map(|shift| pixel >> shift & 255), pixel >> alpha & 255)
            }),
            Format::Fields(colors, alpha) => {
                let (colors, alpha) = (*colors, *alpha);
                each(input, output, |pixel| {
                    let pixel = u32::from_le_bytes(pixel);
                    let alpha = alpha.map_or(255, |alpha| alpha.byte(pixel));
                    premultiplied(colors.map(|color| color.byte(pixel)), alpha)
                });
            }
        }
    }
}

#[inline(always)]
fn pixels([a, b, c, d, e, f, g, h]: [u8; 8]) -> [u32; 2] {
    [u32::from_le_bytes([a, b, c, d]), u32::from_le_bytes([e, f, g, h])]
}

fn has_alpha(pixels: &[u8]) -> bool {
    pixels
        .chunks(1 << 12)
        .any(|part| part.as_chunks().0.iter().fold(0, |all, pixel| all | u32::from_le_bytes(*pixel)) >> 24 != 0)
}

#[inline(always)]
fn each<const SIZE: usize>(input: &[u8], output: &mut [u8], color: impl Fn([u8; SIZE]) -> [u8; 4]) {
    for (pixel, output) in input.as_chunks().0.iter().zip(output.as_chunks_mut().0) {
        *output = color(*pixel);
    }
}

fn is_opaque(input: &[u8], alpha: u32) -> bool {
    let is_full = |pixels: u32| pixels >> alpha & 255 == 255;
    input.last_chunk().is_some_and(|last| is_full(u32::from_le_bytes(*last)))
        && input.chunks(1 << 8).all(|part| {
            is_full(part.as_chunks().0.iter().fold(u32::MAX, |all, pixel| all & u32::from_le_bytes(*pixel)))
        })
}

fn opaque(input: &[u8], output: &mut [u8], shifts: [u32; 3]) {
    each(input, output, |pixel| {
        let [red, green, blue] = shifts.map(|shift| u32::from_le_bytes(pixel) >> shift & 255);
        (red | green << 8 | blue << 16 | 255 << 24).to_le_bytes()
    });
}

#[inline(always)]
fn premultiplied([red, green, blue]: [u32; 3], alpha: u32) -> [u8; 4] {
    let times_alpha = |pair: u32| {
        let sums = pair * alpha + 0x7f_007f;
        (sums + 0x1_0001 + (sums >> 8 & EVEN_BYTES)) >> 8 & EVEN_BYTES
    };
    (times_alpha(red | blue << 16) | times_alpha(green) << 8 | alpha << 24).to_le_bytes()
}
