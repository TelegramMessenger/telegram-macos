#![forbid(unsafe_code)]

use path_raster::{Contours, Coverage, Part, Rule};

pub struct Mask<'a> {
    pub x: i64,
    pub y: i64,
    pub width: usize,
    pub height: usize,
    pub rgba: bool,
    pub bytes: &'a [u8],
}

fn checked_length(width: usize, height: usize) -> Option<usize> {
    let count = width.checked_mul(height)?;
    (width > 0 && height > 0 && width <= 16384 && height <= 16384 && count <= 16 * 1024 * 1024).then_some(count * 4)
}

pub fn raster(width: usize, height: usize, geometry: &Contours, masks: &[Mask], color: [f32; 4], remaining_work: usize) -> Option<Vec<u8>> {
    let mut bytes = vec![0; checked_length(width, height)?];
    raster_into(width, height, geometry, masks, color, remaining_work, &mut bytes)?;
    Some(bytes)
}

const COVERS: [f32; 256] = {
    let mut table = [0.0f32; 256];
    let mut i = 1;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

fn blend_alpha_pixel(dst: &mut [u8; 4], value: u8, alpha: f32, ink: [f32; 4], solid: [u8; 4]) {
    if value == 0 {
        return;
    }
    if value == 255 && alpha == 1.0 {
        *dst = solid;
        return;
    }
    let cover = COVERS[usize::from(value)];
    let remaining = 1.0 - alpha * cover;
    for channel in 0..4 {
        dst[channel] = (ink[channel] * cover + f32::from(dst[channel]) * remaining + 0.5).min(255.0) as u8;
    }
}

fn blend_rgba_pixel(dst: &mut [u8; 4], src: [u8; 4]) {
    let a = src[3];
    if a == 0 {
        return;
    }
    if a == 255 {
        *dst = src;
        return;
    }
    let remaining = 1.0 - COVERS[usize::from(a)];
    for channel in 0..4 {
        dst[channel] = (f32::from(src[channel]) + f32::from(dst[channel]) * remaining + 0.5).min(255.0) as u8;
    }
}

fn composite_mask(mask: &Mask, width: usize, height: usize, bytes: &mut [u8], alpha: f32, ink: [f32; 4], solid: [u8; 4]) -> Option<()> {
    let channels = if mask.rgba { 4 } else { 1 };
    if mask.bytes.len() != mask.width.checked_mul(mask.height)?.checked_mul(channels)? {
        return None;
    }
    let (x, y) = (mask.x, mask.y);
    let start_x = x.max(0);
    let start_y = y.max(0);
    let end_x = x.checked_add(i64::try_from(mask.width).ok()?)?.min(width as i64).max(start_x);
    let end_y = y.checked_add(i64::try_from(mask.height).ok()?)?.min(height as i64).max(start_y);
    let span = (end_x - start_x) as usize;
    if span == 0 || end_y == start_y {
        return Some(());
    }
    let src_x = (start_x - x) as usize;
    let dst_x = start_x as usize;
    let (dst_pixels, []) = bytes.as_chunks_mut::<4>() else { return None };
    if mask.rgba {
        let (src_pixels, []) = mask.bytes.as_chunks::<4>() else { return None };
        for row in start_y..end_y {
            let src_start = (row - y) as usize * mask.width + src_x;
            let dst_start = row as usize * width + dst_x;
            for (&src, dst) in src_pixels[src_start..src_start + span].iter().zip(&mut dst_pixels[dst_start..dst_start + span]) {
                blend_rgba_pixel(dst, src);
            }
        }
    } else {
        for row in start_y..end_y {
            let src_start = (row - y) as usize * mask.width + src_x;
            let dst_start = row as usize * width + dst_x;
            let (src_chunks, src_tail) = mask.bytes[src_start..src_start + span].as_chunks::<8>();
            let (dst_chunks, dst_tail) = dst_pixels[dst_start..dst_start + span].as_chunks_mut::<8>();
            for (src_chunk, dst_chunk) in src_chunks.iter().zip(dst_chunks) {
                if u64::from_ne_bytes(*src_chunk) == 0 {
                    continue;
                }
                for (&value, dst) in src_chunk.iter().zip(dst_chunk.iter_mut()) {
                    blend_alpha_pixel(dst, value, alpha, ink, solid);
                }
            }
            for (&value, dst) in src_tail.iter().zip(dst_tail) {
                blend_alpha_pixel(dst, value, alpha, ink, solid);
            }
        }
    }
    Some(())
}

pub fn raster_into(width: usize, height: usize, geometry: &Contours, masks: &[Mask], color: [f32; 4], remaining_work: usize, bytes: &mut [u8]) -> Option<()> {
    if bytes.len() != checked_length(width, height)?
        || remaining_work > 1 << 23
        || !color.iter().all(|v| (0.0..=1.0).contains(v))
        || geometry.points().len() > 1 << 20
        || !geometry.points().iter().flatten().all(|v| v.is_finite())
        || masks.len() > 65536
    {
        return None;
    }
    let mut total_mask_bytes = 0usize;
    for mask in masks {
        total_mask_bytes = total_mask_bytes.checked_add(mask.bytes.len())?;
        if total_mask_bytes > 64 * 1024 * 1024 {
            return None;
        }
    }

    let mut coverage = Coverage::<4>::new(width, height);
    if coverage.take(geometry, Rule::NonZero) > remaining_work / 16 {
        return None;
    }

    let alpha = color[3];
    let ink = [color[0] * alpha * 255.0, color[1] * alpha * 255.0, color[2] * alpha * 255.0, alpha * 255.0];
    let solid = ink.map(|i| (i + 0.5).min(255.0) as u8);
    bytes.fill(0);
    let paint = |v: f32| ink.map(|i| (i * v.min(1.0) + 0.5) as u8);
    let mut rows = coverage.rows();
    while let Some(row) = rows.next_row() {
        let line = bytes.get_mut(row.row * width * 4..(row.row + 1) * width * 4)?;
        let (pixels, []) = line.as_chunks_mut::<4>() else { return None };
        for part in row.parts() {
            match part {
                Part::Even { start, end, cover } if cover > 0.0 => pixels.get_mut(start..end)?.fill(paint(cover)),
                Part::Cells { start, covers } => {
                    for (pixel, &cover) in pixels.get_mut(start..start + covers.len())?.iter_mut().zip(covers) {
                        if cover > 0.0 {
                            *pixel = paint(cover);
                        }
                    }
                }
                _ => {}
            }
        }
    }

    for mask in masks {
        composite_mask(mask, width, height, bytes, alpha, ink, solid)?;
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_blend(dst: &mut [u8; 4], src: [u8; 4], rgba: bool, alpha: f32, ink: [f32; 4]) {
        let cover = f32::from(if rgba { src[3] } else { src[0] }) / 255.0;
        if cover <= 0.0 {
            return;
        }
        let remaining = 1.0 - if rgba { cover } else { alpha * cover };
        for channel in 0..4 {
            let source = if rgba { f32::from(src[channel]) } else { ink[channel] * cover };
            dst[channel] = (source + f32::from(dst[channel]) * remaining + 0.5).min(255.0) as u8;
        }
    }

    #[test]
    fn covers_table_matches_exact_division() {
        for i in 0..=255u8 {
            assert_eq!(COVERS[usize::from(i)].to_bits(), (f32::from(i) / 255.0).to_bits());
        }
    }

    #[test]
    fn alpha_and_rgba_blending_match_reference_bit_for_bit() {
        for alpha in [0.0f32, 0.25, 0.5, 0.85, 0.99, 1.0] {
            let color = [0.37f32, 0.71, 0.93, alpha];
            let ink = [color[0] * alpha * 255.0, color[1] * alpha * 255.0, color[2] * alpha * 255.0, alpha * 255.0];
            let solid = ink.map(|i| (i + 0.5).min(255.0) as u8);
            for dst_val in [0u8, 1, 17, 127, 128, 254, 255] {
                for value in 0..=255u8 {
                    let mut fast = [dst_val, dst_val.wrapping_add(31), dst_val.wrapping_add(97), dst_val];
                    let mut expected = fast;
                    blend_alpha_pixel(&mut fast, value, alpha, ink, solid);
                    reference_blend(&mut expected, [value, 0, 0, 0], false, alpha, ink);
                    assert_eq!(fast, expected);
                }
            }
        }
        for dst_val in [0u8, 1, 64, 128, 200, 255] {
            for a in 0..=255u8 {
                let src = [a.wrapping_mul(3), a.wrapping_mul(7), a.wrapping_mul(11), a];
                let mut fast = [dst_val, dst_val.wrapping_add(50), dst_val.wrapping_add(150), dst_val];
                let mut expected = fast;
                blend_rgba_pixel(&mut fast, src);
                reference_blend(&mut expected, src, true, 1.0, [0.0; 4]);
                assert_eq!(fast, expected);
            }
        }
    }

    #[test]
    fn clipped_spans_and_zero_chunks_match_expected_pixels() {
        let empty = Contours::new();
        for span in 0..=18usize {
            let bytes: Vec<u8> = (0..span).map(|i| if i < 8 { 0 } else { (i * 19) as u8 }).collect();
            let masks = [Mask { x: 0, y: 0, width: span, height: 1, rgba: false, bytes: &bytes }];
            let out = raster(span + 2, 1, &empty, &masks, [1.0, 0.5, 0.25, 1.0], 1 << 23).unwrap();
            let ink = [255.0f32, 127.5, 63.75, 255.0];
            for (col, &val) in bytes.iter().enumerate() {
                let mut expected = [0u8; 4];
                reference_blend(&mut expected, [val, 0, 0, 0], false, 1.0, ink);
                assert_eq!(&out[col * 4..col * 4 + 4], &expected);
            }
            assert_eq!(&out[span * 4..], &[0u8; 8]);
        }
    }
}
