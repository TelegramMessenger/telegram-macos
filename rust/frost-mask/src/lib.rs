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
    let alpha: Vec<u8> = pixels
        .chunks_exact(row)
        .flat_map(|pixels| pixels[..line].chunks_exact(PIXEL))
        .map(|pixel| solid[usize::from(pixel[ALPHA])])
        .collect();
    let mut result = vec![0; size];
    for (pixels, alpha) in result.chunks_exact_mut(row).zip(eroded(alpha, width, height, radius).chunks_exact(width)) {
        for (pixel, alpha) in pixels.chunks_exact_mut(PIXEL).zip(alpha) {
            pixel[ALPHA] = *alpha;
        }
    }
    Some(result)
}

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
    let inside = reach * width..(height - reach) * width;
    lowest[inside.clone()].fill(u8::MAX);
    let mut reached = 0;
    for down in (0..=reach).rev() {
        let down_f = down as f64;
        let span = (radius * radius - down_f * down_f).max(0.0).sqrt() as usize;
        while reached < span {
            let step = (span - reached).min(2 * reached + 1);
            values = narrowed(&values, width, step);
            reached += step;
        }
        let above = &values[inside.start - down * width..];
        let below = &values[inside.start + down * width..];
        for (lowest, (above, below)) in lowest[inside.clone()].iter_mut().zip(above.iter().zip(below)) {
            *lowest = (*lowest).min(*above).min(*below);
        }
    }
    lowest
}

fn narrowed(values: &[u8], width: usize, step: usize) -> Vec<u8> {
    let mut result = vec![0; values.len()];
    for (result, values) in result.chunks_exact_mut(width).zip(values.chunks_exact(width)) {
        let sides = values.iter().zip(&values[step * 2..]);
        for (result, (middle, (left, right))) in result[step..].iter_mut().zip(values[step..].iter().zip(sides)) {
            *result = *middle.min(left).min(right);
        }
    }
    result
}

fn levels() -> [u8; 256] {
    let scale = 8.0 / (1.0 - THRESHOLD);
    std::array::from_fn(|value| (((value as f64 / 255.0 - THRESHOLD) * scale).clamp(0.0, 1.0) * 255.0).round() as u8)
}
