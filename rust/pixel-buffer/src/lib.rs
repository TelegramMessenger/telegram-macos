#![forbid(unsafe_code)]

use std::borrow::Cow;

const OVERLAY_BYTE_LIMIT: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Format {
    Rgba8,
    Bgra8,
    Rgba16,
    Rgba16Float,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Layout {
    pub width: usize,
    pub height: usize,
    pub bytes_per_row: usize,
    pub offset: usize,
    pub format: Format,
    pub opaque: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub enum Overlay {
    Original,
    Rgba(Vec<u8>),
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum OverlayInto {
    Original,
    Written(usize),
}

impl Layout {
    fn step(self) -> Option<usize> {
        match self.format {
            Format::Rgba8 | Format::Bgra8 => Some(4),
            Format::Rgba16 => Some(8),
            Format::Rgba16Float => None,
        }
    }

    fn checked_input_len(self) -> Option<usize> {
        let step = self.step()?;
        if self.width == 0 || self.height == 0 || self.width.checked_mul(step)? > self.bytes_per_row {
            return None;
        }
        self.bytes_per_row.checked_mul(self.height)
    }

    fn rows(self, data: &[u8]) -> Option<&[u8]> {
        data.get(self.offset..)?.get(..self.checked_input_len()?)
    }

    pub fn pixels_output_len(self) -> Option<usize> {
        self.checked_input_len()?;
        self.width.checked_mul(self.height)?.checked_mul(4)
    }

    pub fn black_overlay_output_len(self, opacity: f64, as_mask: bool) -> Option<usize> {
        let needed = self.pixels_output_len()?;
        if !opacity.is_finite() || self.width * 4 > OVERLAY_BYTE_LIMIT / self.height {
            return None;
        }
        let alpha = (opacity.clamp(0.0, 1.0) as f32 * 255.0).round() as u8;
        Some(if alpha == 0 && !as_mask { 0 } else { needed })
    }

    pub fn pixels(self, data: &[u8]) -> Option<Cow<'_, [u8]>> {
        let rows = self.rows(data)?;
        if self.format == Format::Rgba8 && !self.opaque && self.bytes_per_row == self.width * 4 {
            return Some(Cow::Borrowed(rows));
        }
        Some(Cow::Owned(self.render(rows, |pixel| pixel)))
    }

    pub fn pixels_into(self, data: &[u8], output: &mut [u8]) -> Option<usize> {
        let rows = self.rows(data)?;
        let needed = self.width.checked_mul(self.height)?.checked_mul(4)?;
        if output.len() != needed {
            return None;
        }
        self.render_into(rows, output, |pixel| pixel);
        Some(needed)
    }

    pub fn wallpaper_rgb_sums(self, data: &[u8]) -> Option<[u64; 3]> {
        if self.format != Format::Bgra8 || self.width.checked_mul(self.height)? > isize::MAX as usize / 255 {
            return None;
        }
        // Two pixels per u64: the even bytes (blue, red) and the odd bytes (green, alpha) each fill
        // four 16-bit lanes. A lane takes 257 additions of 255, so a block of 256 words never carries.
        const LOW: u64 = 0x00ff_00ff_00ff_00ff;
        let rows = self.rows(data)?;
        let (mut red, mut green, mut blue) = (0u64, 0u64, 0u64);
        for row in rows.chunks_exact(self.bytes_per_row) {
            let (pairs, rest) = row[..self.width * 4].as_chunks::<8>();
            for block in pairs.chunks(256) {
                let (mut even, mut odd) = (0u64, 0u64);
                for word in block {
                    let word = u64::from_le_bytes(*word);
                    even += word & LOW;
                    odd += (word >> 8) & LOW;
                }
                blue += (even & 0xffff) + ((even >> 32) & 0xffff);
                red += ((even >> 16) & 0xffff) + (even >> 48);
                green += (odd & 0xffff) + ((odd >> 32) & 0xffff);
            }
            if let &[b, g, r, _] = rest {
                red += u64::from(r);
                green += u64::from(g);
                blue += u64::from(b);
            }
        }
        let sums = [red, green, blue];
        Some(sums)
    }

    pub fn black_overlay(self, data: &[u8], opacity: f64, as_mask: bool) -> Option<Overlay> {
        let needed = self.black_overlay_output_len(opacity, as_mask)?;
        let rows = self.rows(data)?;
        if needed == 0 {
            return Some(Overlay::Original);
        }
        let mut output = vec![0; needed];
        self.render_overlay(rows, opacity, as_mask, &mut output);
        Some(Overlay::Rgba(output))
    }

    pub fn black_overlay_into(self, data: &[u8], opacity: f64, as_mask: bool, output: &mut [u8]) -> Option<OverlayInto> {
        let needed = self.black_overlay_output_len(opacity, as_mask)?;
        let rows = self.rows(data)?;
        if needed == 0 {
            return Some(OverlayInto::Original);
        }
        if output.len() != needed {
            return None;
        }
        self.render_overlay(rows, opacity, as_mask, output);
        Some(OverlayInto::Written(needed))
    }

    fn render_overlay(self, rows: &[u8], opacity: f64, as_mask: bool, output: &mut [u8]) {
        let alpha = (opacity.clamp(0.0, 1.0) as f32 * 255.0).round() as u8;
        if as_mask {
            let covered: [u8; 256] = std::array::from_fn(|a| {
                let a = a as u8;
                let fill = if alpha == 255 {
                    (u16::from(a) * u16::from(a) / 255) as u8
                } else {
                    product(a, product(a, alpha))
                };
                255 - a + fill
            });
            self.render_into(rows, output, |[_, _, _, a]| [0, 0, 0, covered[usize::from(a)]]);
        } else {
            let keep = 255 - alpha;
            match self.format {
                Format::Rgba8 => self.overlay_8bit::<false>(rows, alpha, keep, output),
                Format::Bgra8 => self.overlay_8bit::<true>(rows, alpha, keep, output),
                Format::Rgba16 => {
                    let kept: [u8; 256] = std::array::from_fn(|value| product(value as u8, keep));
                    self.render_into(rows, output, |[r, g, b, a]| {
                        [kept[usize::from(r)], kept[usize::from(g)], kept[usize::from(b)], alpha + kept[usize::from(a)]]
                    });
                }
                Format::Rgba16Float => unreachable!(),
            }
        }
    }

    fn overlay_8bit<const SWAP_RB: bool>(self, rows: &[u8], alpha: u8, keep: u8, output: &mut [u8]) {
        let row_bytes = self.width * 4;
        if self.bytes_per_row == row_bytes {
            overlay_slice_8bit::<SWAP_RB>(rows, output, alpha, keep, self.opaque);
            return;
        }
        for (source, target) in rows.chunks_exact(self.bytes_per_row).zip(output.chunks_exact_mut(row_bytes)) {
            overlay_slice_8bit::<SWAP_RB>(&source[..row_bytes], target, alpha, keep, self.opaque);
        }
    }

    fn render(self, rows: &[u8], apply: impl Fn([u8; 4]) -> [u8; 4]) -> Vec<u8> {
        let mut output = vec![0; self.width * self.height * 4];
        self.render_into(rows, &mut output, apply);
        output
    }

    fn render_into(self, rows: &[u8], output: &mut [u8], apply: impl Fn([u8; 4]) -> [u8; 4]) {
        let alpha = if self.opaque { 255 } else { 0 };
        match self.format {
            Format::Rgba8 => self.map(rows, output, |[r, g, b, a]| apply([r, g, b, a | alpha])),
            Format::Bgra8 => self.map(rows, output, |[b, g, r, a]| apply([r, g, b, a | alpha])),
            Format::Rgba16 => {
                let opaque = u32::from_le_bytes([0, 0, 0, alpha]);
                for (source, target) in
                    rows.chunks_exact(self.bytes_per_row).zip(output.chunks_exact_mut(self.width * 4))
                {
                    // Gather the high bytes 1, 3, 5 and 7 of four 16-bit channels into one word.
                    let narrow = |pixel: &[u8; 8]| {
                        let mut x = (u64::from_le_bytes(*pixel) >> 8) & 0x00ff_00ff_00ff_00ff;
                        x = (x | (x >> 8)) & 0x0000_ffff_0000_ffff;
                        x = (x | (x >> 16)) & 0xffff_ffff;
                        (x as u32 | opaque).to_le_bytes()
                    };
                    let (quads, rest) = source[..self.width * 8].as_chunks::<32>();
                    let (into_quads, into_rest) = target.as_chunks_mut::<16>();
                    for (quad, into) in quads.iter().zip(into_quads) {
                        for (pixel, into) in quad.as_chunks::<8>().0.iter().zip(into.as_chunks_mut::<4>().0) {
                            *into = apply(narrow(pixel));
                        }
                    }
                    for (pixel, into) in rest.as_chunks::<8>().0.iter().zip(into_rest.as_chunks_mut::<4>().0) {
                        *into = apply(narrow(pixel));
                    }
                }
            }
            Format::Rgba16Float => unreachable!(),
        }
    }

    fn map<const N: usize>(self, rows: &[u8], output: &mut [u8], convert: impl Fn([u8; N]) -> [u8; 4]) {
        for (source, target) in rows.chunks_exact(self.bytes_per_row).zip(output.chunks_exact_mut(self.width * 4)) {
            for (&input, pixel) in source.as_chunks::<N>().0.iter().zip(target.as_chunks_mut::<4>().0) {
                *pixel = convert(input);
            }
        }
    }
}

pub fn mirror_frame_rows(source: &[u8], output: &mut [u8], width: usize, stride: usize) -> bool {
    if width == 0
        || width > stride / 4
        || source.is_empty()
        || source.len() != output.len()
        || !source.len().is_multiple_of(stride)
    {
        return false;
    }
    for (row, result) in source.chunks_exact(stride).zip(output.chunks_exact_mut(stride)) {
        let (pixels, padding) = row.split_at(width * 4);
        let (target, spare) = result.split_at_mut(width * 4);
        for (to, from) in target.as_chunks_mut::<4>().0.iter_mut().zip(pixels.as_chunks::<4>().0.iter().rev()) {
            *to = *from;
        }
        spare.copy_from_slice(padding);
    }
    true
}

fn overlay_slice_8bit<const SWAP_RB: bool>(src: &[u8], dst: &mut [u8], alpha: u8, keep: u8, opaque: bool) {
    if opaque {
        overlay_opaque_8bit::<SWAP_RB>(src, dst, keep);
    } else {
        overlay_alpha_8bit::<SWAP_RB>(src, dst, alpha, keep);
    }
}

fn overlay_alpha_8bit<const SWAP_RB: bool>(src: &[u8], dst: &mut [u8], alpha: u8, keep: u8) {
    let keep_wide = u16::from(keep);
    let (blocks, rest) = src.as_chunks::<16>();
    let (out_blocks, out_rest) = dst.as_chunks_mut::<16>();
    for (block, out_block) in blocks.iter().zip(out_blocks) {
        let mut out = [0u8; 16];
        for i in 0..16 {
            let t = u16::from(block[i]) * keep_wide + 128;
            out[i] = ((t + (t >> 8)) >> 8) as u8;
        }
        out[3] += alpha;
        out[7] += alpha;
        out[11] += alpha;
        out[15] += alpha;
        if SWAP_RB {
            out.swap(0, 2);
            out.swap(4, 6);
            out.swap(8, 10);
            out.swap(12, 14);
        }
        *out_block = out;
    }
    for (&[c0, c1, c2, a], out) in rest.as_chunks::<4>().0.iter().zip(out_rest.as_chunks_mut::<4>().0) {
        let (r, b) = if SWAP_RB { (c2, c0) } else { (c0, c2) };
        *out = [product(r, keep), product(c1, keep), product(b, keep), alpha + product(a, keep)];
    }
}

fn overlay_opaque_8bit<const SWAP_RB: bool>(src: &[u8], dst: &mut [u8], keep: u8) {
    const TILE_BYTES: usize = 4096;
    for (src_tile, dst_tile) in src.chunks(TILE_BYTES).zip(dst.chunks_mut(TILE_BYTES)) {
        overlay_alpha_8bit::<SWAP_RB>(src_tile, dst_tile, 0, keep);
        let (words, tail) = dst_tile.as_chunks_mut::<8>();
        for word in words {
            *word = (u64::from_le_bytes(*word) | 0xff00_0000_ff00_0000).to_le_bytes();
        }
        if tail.len() == 4 {
            tail[3] = 255;
        }
    }
}

fn product(x: u8, y: u8) -> u8 {
    let total = u32::from(x) * u32::from(y) + 128;
    ((total + (total >> 8)) >> 8) as u8
}
