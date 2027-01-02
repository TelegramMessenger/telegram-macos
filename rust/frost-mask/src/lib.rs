#![forbid(unsafe_code)]

const PIXEL: usize = 4;
const ALPHA: usize = 3;
const THRESHOLD: f64 = 0.12;
const LARGEST: usize = 1 << 28;

pub fn mask(pixels: &[u8], width: usize, height: usize, row: usize, radius: f64) -> Option<Vec<u8>> {
    let size = row.checked_mul(height).filter(|size| *size <= LARGEST)?;
    let line = width.checked_mul(PIXEL).filter(|line| *line <= row)?;
    let pixels = pixels.get(..size)?;
    if line == 0 || size == 0 {
        return Some(vec![0; size]);
    }
    let solid = levels();
    let mut alpha = vec![0; width * height];
    for (dst, src) in alpha.chunks_exact_mut(width).zip(pixels.chunks_exact(row)) {
        for (out, pixel) in dst.iter_mut().zip(src[..line].as_chunks::<PIXEL>().0) {
            *out = solid[usize::from(pixel[ALPHA])];
        }
    }
    let eroded = eroded(alpha, width, height, radius);
    let mut result = vec![0; size];
    for (pixels, alpha) in result.chunks_exact_mut(row).zip(eroded.chunks_exact(width)) {
        for (pixel, &alpha) in pixels[..line].as_chunks_mut::<PIXEL>().0.iter_mut().zip(alpha) {
            *pixel = [0, 0, 0, alpha];
        }
    }
    Some(result)
}

const TILE_BUDGET: usize = 192 * 1024;

pub fn eroded(mut values: Vec<u8>, width: usize, height: usize, radius: f64) -> Vec<u8> {
    if width.checked_mul(height) != Some(values.len()) {
        return Vec::new();
    }
    let reach = radius as usize;
    if reach == 0 {
        return values;
    }
    let mut lowest = vec![0; values.len()];
    if width / 2 < reach || height / 2 < reach || width == 2 * reach || height == 2 * reach {
        return lowest;
    }
    let r2 = radius * radius;
    let mut groups = Vec::with_capacity(reach + 1);
    let mut down = reach + 1;
    while down > 0 {
        down -= 1;
        let down_f = down as f64;
        let span = (r2 - down_f * down_f).max(0.0).sqrt() as usize;
        let mut group_end = down;
        while group_end > 0 {
            let next_f = (group_end - 1) as f64;
            if (r2 - next_f * next_f).max(0.0).sqrt() as usize != span {
                break;
            }
            group_end -= 1;
        }
        groups.push((span, group_end, down));
        down = group_end;
    }
    let inside = reach * width..(height - reach) * width;
    lowest[inside.clone()].fill(u8::MAX);
    let total_inside = height - 2 * reach;
    let band_rows = (TILE_BUDGET / width).max(2 * reach.max(8)).min(total_inside);
    if total_inside <= band_rows || values.len() <= TILE_BUDGET {
        let mut scratch = vec![0; values.len()];
        let mut reached = 0;
        let out = &mut lowest[inside.clone()];
        for &(span, group_end, group_start) in &groups {
            let lo = (reach - group_start) * width;
            let hi = (height - reach + group_start) * width;
            while reached < span {
                let step = (span - reached).min(2 * reached + 1);
                narrowed_into(&values[lo..hi], &mut scratch[lo..hi], width, step);
                std::mem::swap(&mut values, &mut scratch);
                reached += step;
            }
            apply_vertical(&values, out, width, inside.start, group_start, group_end);
        }
        return lowest;
    }
    let mut buf_a = vec![0; (band_rows + 2 * reach) * width];
    let mut buf_b = vec![0; (band_rows + 2 * reach) * width];
    let base = reach * width;
    let inside_end = height - reach;
    let mut y = reach;
    while y < inside_end {
        let rows = band_rows.min(inside_end - y);
        let src_start = y - reach;
        let src_len = (rows + 2 * reach) * width;
        let src_ref = &values[src_start * width..][..src_len];
        let out = &mut lowest[y * width..][..rows * width];
        let mut reached = 0;
        let mut state = 0u8;
        for &(span, group_end, group_start) in &groups {
            let lo = (reach - group_start) * width;
            let hi = (reach + rows + group_start) * width;
            while reached < span {
                let step = (span - reached).min(2 * reached + 1);
                match state {
                    0 => {
                        narrowed_into(&src_ref[lo..hi], &mut buf_a[lo..hi], width, step);
                        state = 1;
                    }
                    1 => {
                        narrowed_into(&buf_a[lo..hi], &mut buf_b[lo..hi], width, step);
                        state = 2;
                    }
                    _ => {
                        narrowed_into(&buf_b[lo..hi], &mut buf_a[lo..hi], width, step);
                        state = 1;
                    }
                }
                reached += step;
            }
            let vals = match state {
                1 => &buf_a[..src_len],
                2 => &buf_b[..src_len],
                _ => src_ref,
            };
            apply_vertical(vals, out, width, base, group_start, group_end);
        }
        y += rows;
    }
    lowest
}

fn apply_vertical(vals: &[u8], out: &mut [u8], width: usize, base: usize, group_start: usize, group_end: usize) {
    let out_len = out.len();
    let mut remaining = group_start - group_end + 1;
    let mut d = group_start;
    while remaining >= 4 {
        let (d1, d2, d3) = (d - 1, d - 2, d - 3);
        let a0 = &vals[base - d * width..][..out_len];
        let b0 = &vals[base + d * width..][..out_len];
        let a1 = &vals[base - d1 * width..][..out_len];
        let b1 = &vals[base + d1 * width..][..out_len];
        let a2 = &vals[base - d2 * width..][..out_len];
        let b2 = &vals[base + d2 * width..][..out_len];
        let a3 = &vals[base - d3 * width..][..out_len];
        let b3 = &vals[base + d3 * width..][..out_len];
        for i in 0..out_len {
            out[i] = out[i].min(a0[i]).min(b0[i]).min(a1[i]).min(b1[i]).min(a2[i]).min(b2[i]).min(a3[i]).min(b3[i]);
        }
        remaining -= 4;
        d = d.saturating_sub(4);
    }
    while remaining >= 2 {
        let d1 = d - 1;
        let a0 = &vals[base - d * width..][..out_len];
        let b0 = &vals[base + d * width..][..out_len];
        let a1 = &vals[base - d1 * width..][..out_len];
        let b1 = &vals[base + d1 * width..][..out_len];
        for i in 0..out_len {
            out[i] = out[i].min(a0[i]).min(b0[i]).min(a1[i]).min(b1[i]);
        }
        remaining -= 2;
        d = d.saturating_sub(2);
    }
    if remaining == 1 {
        let a = &vals[base - d * width..][..out_len];
        if d == 0 {
            for i in 0..out_len {
                out[i] = out[i].min(a[i]);
            }
        } else {
            let b = &vals[base + d * width..][..out_len];
            for i in 0..out_len {
                out[i] = out[i].min(a[i]).min(b[i]);
            }
        }
    }
}

fn narrowed_into(values: &[u8], result: &mut [u8], width: usize, step: usize) {
    let span = width - step * 2;
    for (out_row, in_row) in result.chunks_exact_mut(width).zip(values.chunks_exact(width)) {
        out_row[..step].fill(0);
        out_row[width - step..].fill(0);
        let left = &in_row[..span];
        let mid = &in_row[step..step + span];
        let right = &in_row[step * 2..];
        for (out, ((&l, &m), &r)) in out_row[step..step + span].iter_mut().zip(left.iter().zip(mid).zip(right)) {
            *out = m.min(l).min(r);
        }
    }
}

fn levels() -> [u8; 256] {
    let scale = 8.0 / (1.0 - THRESHOLD);
    std::array::from_fn(|value| (((value as f64 / 255.0 - THRESHOLD) * scale).clamp(0.0, 1.0) * 255.0).round() as u8)
}

#[cfg(test)]
mod tests {
    use super::{eroded, levels, mask};

    #[test]
    fn scratch_buffer_and_span_grouping_match_disc_minimum() {
        let mut seed = 17u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 40) as u8
        };
        for &(width, height, radius) in &[
            (21usize, 19usize, 1.0),
            (25, 25, 3.0),
            (37, 33, 5.5),
            (49, 45, 10.2),
            (63, 57, 15.0),
        ] {
            let values: Vec<u8> = (0..width * height).map(|_| next()).collect();
            let actual = eroded(values.clone(), width, height, radius);
            let reach = radius as isize;
            for y in 0..height {
                for x in 0..width {
                    let mut best = u8::MAX;
                    for dy in -reach..=reach {
                        for dx in -reach..=reach {
                            if (dx * dx + dy * dy) as f64 <= radius * radius {
                                let nx = x.wrapping_add_signed(dx);
                                let ny = y.wrapping_add_signed(dy);
                                best = best.min(if nx < width && ny < height { values[ny * width + nx] } else { 0 });
                            }
                        }
                    }
                    assert_eq!(actual[y * width + x], best, "{width}x{height} r={radius} at ({x},{y})");
                }
            }
        }
        let lut = levels();
        let (width, height, row) = (19, 17, 19 * 4 + 8);
        let mut pixels = vec![99u8; row * height];
        for y in 0..height {
            for x in 0..width {
                pixels[y * row + x * 4 + 3] = next();
            }
        }
        let expected_alpha = eroded(
            (0..height)
                .flat_map(|y| (0..width).map(move |x| (x, y)))
                .map(|(x, y)| lut[usize::from(pixels[y * row + x * 4 + 3])])
                .collect(),
            width,
            height,
            4.2,
        );
        let actual = mask(&pixels, width, height, row, 4.2).unwrap();
        for y in 0..height {
            for x in 0..width {
                assert_eq!(&actual[y * row + x * 4..][..4], &[0, 0, 0, expected_alpha[y * width + x]]);
            }
            assert!(actual[y * row + width * 4..(y + 1) * row].iter().all(|&b| b == 0));
        }
    }

    #[test]
    fn tiled_erosion_matches_disc_minimum() {
        let mut seed = 91u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 40) as u8
        };
        for &(width, height, radius) in &[(513usize, 419usize, 12.5), (1024, 240, 15.0)] {
            let values: Vec<u8> = (0..width * height).map(|_| next()).collect();
            assert!(values.len() > super::TILE_BUDGET);
            let actual = eroded(values.clone(), width, height, radius);
            let reach = radius as isize;
            for y in (0..height).step_by(13) {
                for x in (0..width).step_by(17) {
                    let mut best = u8::MAX;
                    for dy in -reach..=reach {
                        for dx in -reach..=reach {
                            if (dx * dx + dy * dy) as f64 <= radius * radius {
                                let nx = x.wrapping_add_signed(dx);
                                let ny = y.wrapping_add_signed(dy);
                                best = best.min(if nx < width && ny < height { values[ny * width + nx] } else { 0 });
                            }
                        }
                    }
                    assert_eq!(actual[y * width + x], best, "{width}x{height} r={radius} at ({x},{y})");
                }
            }
        }
    }
}
