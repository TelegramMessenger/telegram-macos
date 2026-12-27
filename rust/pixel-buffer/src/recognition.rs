use crate::Format;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GrayPicture {
    pub width: usize,
    pub height: usize,
    pub gray: Vec<u8>,
}

fn luminance(r: u8, g: u8, b: u8) -> u16 {
    77 * u16::from(r) + 150 * u16::from(g) + 29 * u16::from(b)
}

pub fn linux_text_picture(
    pixels: &[u8],
    width: usize,
    height: usize,
    bytes_per_row: usize,
    format: Format,
    mut cancelled: impl FnMut() -> bool,
) -> Option<GrayPicture> {
    if !(1..=8192).contains(&width)
        || !(1..=8192).contains(&height)
        || bytes_per_row < width * 4
        || bytes_per_row > 256 * 1024 * 1024 / height
        || pixels.len() != bytes_per_row * height
    {
        return None;
    }
    let red = match format {
        Format::Rgba8 => 0,
        Format::Bgra8 => 2,
        _ => return None,
    };
    let step = width.max(height).div_ceil(4096);
    let columns = width.div_ceil(step);
    let rows = height.div_ceil(step);
    let mut gray = vec![0; columns * rows];
    for (row, to) in pixels.chunks_exact(bytes_per_row).step_by(step).zip(gray.chunks_exact_mut(columns)) {
        if cancelled() {
            return None;
        }
        let convert = |p: &[u8]| {
            let value = (luminance(p[red], p[1], p[2 - red]) + 128) >> 8;
            (value as u8).saturating_add(255 - p[3])
        };
        let source = row[..width * 4].as_chunks::<4>().0.iter();
        if step == 1 {
            for (p, d) in source.zip(to) {
                *d = convert(p);
            }
        } else {
            for (p, d) in source.step_by(step).zip(to) {
                *d = convert(p);
            }
        }
    }
    Some(GrayPicture { width: columns, height: rows, gray })
}

pub fn windows_text_picture(rgba: &[u8], width: usize, height: usize, maximum_side: usize) -> Option<GrayPicture> {
    if height == 0 || width == 0 || maximum_side == 0 || width > (1 << 26) / height || rgba.len() != width * height * 4
    {
        return None;
    }
    let longest = width.max(height);
    let step = longest.div_ceil(maximum_side);
    if width.min(height) < step {
        return None;
    }
    let mut gray = vec![0; width * height];
    let (mut light, mut cover) = (0u64, 0u64);
    for (p, out) in rgba.as_chunks::<4>().0.iter().zip(gray.iter_mut()) {
        *out = (luminance(p[0], p[1], p[2]) >> 8) as u8;
        light += u64::from(*out);
        cover += u64::from(p[3]);
    }
    if cover < gray.len() as u64 * 255 && light * 2 < cover {
        for (p, out) in rgba.as_chunks::<4>().0.iter().zip(gray.iter_mut()) {
            *out = out.saturating_add(255 - p[3]);
        }
    }
    if step > 1 {
        let columns = width / step;
        let rows = height / step;
        let mut result = Vec::with_capacity(columns * rows);
        for strip in gray.chunks_exact(width * step) {
            for x in 0..columns {
                let mut sum = 0u64;
                for line in strip.chunks_exact(width) {
                    for &p in &line[x * step..(x + 1) * step] {
                        sum += u64::from(p);
                    }
                }
                result.push((sum / (step * step) as u64) as u8);
            }
        }
        Some(GrayPicture { width: columns, height: rows, gray: result })
    } else if longest <= 1600 && longest <= maximum_side / 2 {
        Some(GrayPicture { width: width * 2, height: height * 2, gray: doubled(&gray, width, height) })
    } else {
        Some(GrayPicture { width, height, gray })
    }
}

fn doubled(gray: &[u8], width: usize, height: usize) -> Vec<u8> {
    let mut result = vec![0; gray.len() * 4];
    let mut row = vec![0u16; width + 2];
    for (y, to) in result.chunks_exact_mut(2 * width).enumerate() {
        let near = &gray[y / 2 * width..][..width];
        let adj = if y % 2 == 0 { (y / 2).saturating_sub(1) } else { (y / 2 + 1).min(height - 1) };
        let far = &gray[adj * width..][..width];
        for ((&a, &b), d) in near.iter().zip(far).zip(&mut row[1..]) {
            *d = 3 * u16::from(a) + u16::from(b);
        }
        row[0] = row[1];
        row[width + 1] = row[width];
        for (s, d) in row.windows(3).zip(to.as_chunks_mut::<2>().0.iter_mut()) {
            let center = 3 * s[1] + 8;
            d[0] = ((center + s[0]) >> 4) as u8;
            d[1] = ((center + s[2]) >> 4) as u8;
        }
    }
    result
}
