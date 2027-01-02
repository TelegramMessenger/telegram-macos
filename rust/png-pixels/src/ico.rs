#![forbid(unsafe_code)]

pub use crate::Pixels;

pub const PNG_SIGNATURE: [u8; 8] = [137, 80, 78, 71, 13, 10, 26, 10];
pub const ICO_SIGNATURE: [u8; 4] = [0, 0, 1, 0];
const MAXIMUM_ENTRIES: usize = 4096;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Alpha {
    Automatic,
    Explicit,
    Mask,
}

#[derive(Clone, Copy)]
struct Frame {
    width: usize,
    height: usize,
    depth: usize,
    start: usize,
    end: usize,
    header: usize,
    alpha: Alpha,
}

impl Frame {
    fn rank(self, target: Option<(f64, f64)>) -> (u8, i32, i32) {
        let fits = target.is_some_and(|(w, h)| (self.width as f64) >= w && (self.height as f64) >= h);
        let area = (self.width * self.height) as i32;
        (u8::from(!fits), if fits { area } else { -area }, -(self.depth as i32))
    }
}

struct Layout {
    depth: usize,
    colors: usize,
    row: usize,
    mask_row: usize,
    palette: usize,
    pixels: usize,
    mask: usize,
    has_mask: bool,
}

fn u16_le(bytes: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([bytes[at], bytes[at + 1]])
}

fn u32_le(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]])
}

impl Layout {
    fn read(bytes: &[u8], header: usize, width: usize, height: usize) -> Option<Self> {
        if bytes.len() < 40
            || u32_le(bytes, 4) != width as u32
            || u32_le(bytes, 8) != (height * 2) as u32
            || (header == 40 && u32_le(bytes, 16) != 0)
            || u16_le(bytes, 12) != 1
        {
            return None;
        }
        let depth = usize::from(u16_le(bytes, 14));
        if !matches!(depth, 1 | 4 | 8 | 16 | 24 | 32) {
            return None;
        }
        let max_colors: u32 = if depth <= 8 { 1 << depth } else { 0 };
        let used = u32_le(bytes, 32);
        let colors = if used == 0 { max_colors } else { used };
        if depth <= 8 && colors > max_colors {
            return None;
        }
        let colors = colors as usize;
        let row = (width * depth).div_ceil(32) * 4;
        let padded_row = width.div_ceil(32) * 4;
        let palette = header;
        let pixels = palette.checked_add(colors * 4)?;
        let mask = pixels.checked_add(row * height)?;
        let mask_bytes = bytes.len().checked_sub(mask)?;
        let mask_row = if mask_bytes >= padded_row * height { padded_row } else { width.div_ceil(8) };
        let has_mask = mask_bytes >= mask_row * height;
        if !(has_mask || depth == 32 && mask_bytes == 0) {
            return None;
        }
        Some(Self { depth, colors, row, mask_row, palette, pixels, mask, has_mask })
    }
}

fn extended_bitmap(bytes: &[u8], header: usize, width: usize, height: usize) -> Option<Alpha> {
    if !(header == 108 || header == 124) || bytes.len() < header {
        return None;
    }
    if u32_le(bytes, 4) != width as u32
        || u32_le(bytes, 8) != (height * 2) as u32
        || u32_le(bytes, 12) != 0x0020_0001
        || u32_le(bytes, 32) != 0
    {
        return None;
    }
    if u32_le(bytes, 56) != 0x7352_4742 && bytes[56..108].iter().any(|&b| b != 0) {
        return None;
    }
    if header == 124 && (u32_le(bytes, 112) != 0 || u32_le(bytes, 116) != 0 || u32_le(bytes, 120) != 0) {
        return None;
    }
    let alpha = match u32_le(bytes, 16) {
        0 => {
            if u32_le(bytes, 52) == 0xff00_0000 {
                Alpha::Explicit
            } else {
                Alpha::Automatic
            }
        }
        3 => {
            if u32_le(bytes, 40) != 0x00ff_0000 || u32_le(bytes, 44) != 0x0000_ff00 || u32_le(bytes, 48) != 0x0000_00ff
            {
                return None;
            }
            match u32_le(bytes, 52) {
                0 => Alpha::Mask,
                0xff00_0000 => Alpha::Explicit,
                _ => return None,
            }
        }
        _ => return None,
    };
    let mask_bytes = width.div_ceil(32) * 4 * height;
    let remaining = bytes.len().checked_sub(header)?.checked_sub(width * height * 4)?;
    if remaining >= mask_bytes || (remaining == 0 && alpha == Alpha::Explicit) { Some(alpha) } else { None }
}

fn visit_frames(bytes: &[u8], mut f: impl FnMut(Frame)) {
    if !bytes.starts_with(&ICO_SIGNATURE) || bytes.len() < 6 {
        return;
    }
    let raw_count = usize::from(u16_le(bytes, 4));
    if raw_count == 0 || raw_count > MAXIMUM_ENTRIES {
        return;
    }
    let directory = 6 + raw_count * 16;
    if directory > bytes.len() {
        return;
    }
    for entry in bytes[6..directory].chunks_exact(16) {
        let Ok(length) = usize::try_from(u32_le(entry, 8)) else {
            continue;
        };
        let Ok(position) = usize::try_from(u32_le(entry, 12)) else {
            continue;
        };
        let Some(limit) = bytes.len().checked_sub(length) else {
            continue;
        };
        if position < directory || length < 40 || position > limit {
            continue;
        }
        let end = position + length;
        let payload = &bytes[position..end];
        let depth = usize::from(u16_le(entry, 6));
        let width = if entry[0] == 0 { 256 } else { usize::from(entry[0]) };
        let height = if entry[1] == 0 { 256 } else { usize::from(entry[1]) };
        let Ok(header) = usize::try_from(u32_le(payload, 0)) else {
            continue;
        };
        let alpha = if payload.starts_with(&PNG_SIGNATURE) {
            Alpha::Automatic
        } else if header == 40 {
            if Layout::read(payload, 40, width, height).is_none() {
                continue;
            }
            Alpha::Automatic
        } else {
            let Some(mode) = extended_bitmap(payload, header, width, height) else {
                continue;
            };
            mode
        };
        f(Frame { width, height, depth, start: position, end, header, alpha });
    }
}

pub fn frame_count(bytes: &[u8]) -> Option<usize> {
    if bytes.starts_with(&ICO_SIGNATURE) {
        let mut total = 0;
        visit_frames(bytes, |_| total += 1);
        Some(total)
    } else if bytes.starts_with(&PNG_SIGNATURE) {
        Some(1)
    } else {
        None
    }
}

#[inline]
fn premultiply(value: u8, alpha: u8) -> u8 {
    let x = u32::from(value) * u32::from(alpha) + 127;
    ((x + 1 + (x >> 8)) >> 8) as u8
}

#[inline]
fn mask_opaque(mask_row: &[u8], x: usize) -> u8 {
    ((mask_row[x >> 3] >> (7 - (x & 7))) & 1).wrapping_sub(1)
}

#[inline]
fn apply_mask(pixel: [u8; 4], mask: u8) -> [u8; 4] {
    [pixel[0] & mask, pixel[1] & mask, pixel[2] & mask, pixel[3] & mask]
}

fn decode_bitmap(bytes: &[u8], frame: Frame) -> Option<Pixels> {
    let width = frame.width;
    let height = frame.height;
    let layout = Layout::read(bytes, frame.header, width, height)?;
    let use_alpha = frame.alpha == Alpha::Explicit
        || (frame.alpha == Alpha::Automatic
            && layout.depth == 32
            && bytes[layout.pixels..layout.mask].chunks_exact(4).any(|p| p[3] != 0));
    if !use_alpha && !layout.has_mask {
        return None;
    }
    let mut rgba = vec![0u8; width * height * 4];
    let dst_rows = rgba.chunks_exact_mut(width * 4);
    let src_pixels = &bytes[layout.pixels..layout.mask];
    match layout.depth {
        32 if use_alpha => {
            for (dst_row, src_row) in dst_rows.rev().zip(src_pixels.chunks_exact(layout.row)) {
                for (dst, src) in dst_row.as_chunks_mut::<4>().0.iter_mut().zip(src_row.as_chunks::<4>().0) {
                    let [b, g, r, a] = *src;
                    *dst = [premultiply(r, a), premultiply(g, a), premultiply(b, a), a];
                }
            }
        }
        32 => {
            let src_masks = &bytes[layout.mask..layout.mask + layout.mask_row * height];
            for ((dst_row, src_row), mask_row) in
                dst_rows.rev().zip(src_pixels.chunks_exact(layout.row)).zip(src_masks.chunks_exact(layout.mask_row))
            {
                for (x, (dst, src)) in
                    dst_row.as_chunks_mut::<4>().0.iter_mut().zip(src_row.as_chunks::<4>().0).enumerate()
                {
                    let [b, g, r, _] = *src;
                    *dst = apply_mask([r, g, b, 255], mask_opaque(mask_row, x));
                }
            }
        }
        24 => {
            let src_masks = &bytes[layout.mask..layout.mask + layout.mask_row * height];
            for ((dst_row, src_row), mask_row) in
                dst_rows.rev().zip(src_pixels.chunks_exact(layout.row)).zip(src_masks.chunks_exact(layout.mask_row))
            {
                for (x, (dst, src)) in
                    dst_row.as_chunks_mut::<4>().0.iter_mut().zip(src_row[..width * 3].as_chunks::<3>().0).enumerate()
                {
                    let [b, g, r] = *src;
                    *dst = apply_mask([r, g, b, 255], mask_opaque(mask_row, x));
                }
            }
        }
        16 => {
            let src_masks = &bytes[layout.mask..layout.mask + layout.mask_row * height];
            let level = |word: u16| (((word & 31) * 255 + 15) / 31) as u8;
            for ((dst_row, src_row), mask_row) in
                dst_rows.rev().zip(src_pixels.chunks_exact(layout.row)).zip(src_masks.chunks_exact(layout.mask_row))
            {
                for (x, (dst, src)) in
                    dst_row.as_chunks_mut::<4>().0.iter_mut().zip(src_row.as_chunks::<2>().0).enumerate()
                {
                    let word = u16::from_le_bytes(*src);
                    let rgba = [level(word >> 10), level(word >> 5), level(word), 255];
                    *dst = apply_mask(rgba, mask_opaque(mask_row, x));
                }
            }
        }
        8 | 4 | 1 => {
            let mut table = [[0u8; 4]; 256];
            for (slot, entry) in
                table[..layout.colors].iter_mut().zip(bytes[layout.palette..layout.pixels].as_chunks::<4>().0)
            {
                let [b, g, r, _] = *entry;
                *slot = [r, g, b, 255];
            }
            let colors = layout.colors;
            let full = colors == (1 << layout.depth);
            let src_masks = &bytes[layout.mask..layout.mask + layout.mask_row * height];
            for ((dst_row, src_row), mask_row) in
                dst_rows.rev().zip(src_pixels.chunks_exact(layout.row)).zip(src_masks.chunks_exact(layout.mask_row))
            {
                let dst_pixels = dst_row.as_chunks_mut::<4>().0;
                match layout.depth {
                    8 if full => {
                        for (x, (dst, &byte)) in dst_pixels.iter_mut().zip(src_row).enumerate() {
                            *dst = apply_mask(table[usize::from(byte)], mask_opaque(mask_row, x));
                        }
                    }
                    8 => {
                        for (x, (dst, &byte)) in dst_pixels.iter_mut().zip(src_row).enumerate() {
                            let entry = usize::from(byte);
                            if entry >= colors {
                                return None;
                            }
                            *dst = apply_mask(table[entry], mask_opaque(mask_row, x));
                        }
                    }
                    4 if full => {
                        for (x, dst) in dst_pixels.iter_mut().enumerate() {
                            let byte = src_row[x >> 1];
                            let entry = usize::from(if x & 1 == 0 { byte >> 4 } else { byte & 0x0f });
                            *dst = apply_mask(table[entry], mask_opaque(mask_row, x));
                        }
                    }
                    4 => {
                        for (x, dst) in dst_pixels.iter_mut().enumerate() {
                            let byte = src_row[x >> 1];
                            let entry = usize::from(if x & 1 == 0 { byte >> 4 } else { byte & 0x0f });
                            if entry >= colors {
                                return None;
                            }
                            *dst = apply_mask(table[entry], mask_opaque(mask_row, x));
                        }
                    }
                    _ if full => {
                        for (x, dst) in dst_pixels.iter_mut().enumerate() {
                            let entry = usize::from((src_row[x >> 3] >> (7 - (x & 7))) & 1);
                            *dst = apply_mask(table[entry], mask_opaque(mask_row, x));
                        }
                    }
                    _ => {
                        for (x, dst) in dst_pixels.iter_mut().enumerate() {
                            let entry = usize::from((src_row[x >> 3] >> (7 - (x & 7))) & 1);
                            if entry >= colors {
                                return None;
                            }
                            *dst = apply_mask(table[entry], mask_opaque(mask_row, x));
                        }
                    }
                }
            }
        }
        _ => return None,
    }
    Some(Pixels { width, height, rgba })
}

pub fn decode(
    bytes: &[u8],
    target: Option<(f64, f64)>,
    pixel_limit: usize,
    frame_index: Option<usize>,
    inflate_zlib: impl FnOnce(&[u8], usize) -> Option<Vec<u8>>,
) -> Option<Pixels> {
    if pixel_limit == 0 {
        return None;
    }
    if bytes.starts_with(&PNG_SIGNATURE) {
        if frame_index.is_some_and(|index| index != 0) {
            return None;
        }
        return crate::decode(bytes, pixel_limit, None, |_| true, inflate_zlib);
    }
    if !bytes.starts_with(&ICO_SIGNATURE) {
        return None;
    }
    let entry = if let Some(index) = frame_index {
        let mut frames = Vec::new();
        visit_frames(bytes, |frame| frames.push(frame));
        frames.sort_by_key(|frame| frame.rank(None));
        *frames.get(index)?
    } else {
        let mut best: Option<((u8, i32, i32), Frame)> = None;
        visit_frames(bytes, |frame| {
            let rank = frame.rank(target);
            if best.is_none_or(|(current, _)| rank < current) {
                best = Some((rank, frame));
            }
        });
        best?.1
    };
    if entry.width * entry.height > pixel_limit {
        return None;
    }
    let payload = &bytes[entry.start..entry.end];
    if payload.starts_with(&PNG_SIGNATURE) {
        return crate::decode(
            payload,
            pixel_limit,
            Some((entry.width, entry.height)),
            |_| true,
            inflate_zlib,
        );
    }
    decode_bitmap(payload, entry)
}
