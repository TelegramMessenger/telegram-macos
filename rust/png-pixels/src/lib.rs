#![forbid(unsafe_code)]

mod filter;
pub mod ico;

use telegram_zip_archive::crc32;

pub struct Pixels {
    pub width: usize,
    pub height: usize,
    pub rgba: Vec<u8>,
}

struct Png<'a> {
    width: usize,
    height: usize,
    depth: usize,
    color: u8,
    channels: usize,
    interlaced: bool,
    palette: &'a [u8],
    transparency: &'a [u8],
    compressed: &'a [u8],
}

fn word(bytes: &[u8]) -> u32 {
    u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

fn chunk<'a>(input: &mut &'a [u8]) -> Option<(&'a [u8], &'a [u8])> {
    let (length, rest) = input.split_first_chunk::<4>()?;
    let (kind, rest) = rest.split_at_checked(4)?;
    let (data, rest) = rest.split_at_checked(u32::from_be_bytes(*length) as usize)?;
    let (check, rest) = rest.split_first_chunk::<4>()?;
    if crc32(0, &input[4..8 + data.len()]) != u32::from_be_bytes(*check) {
        return None;
    }
    *input = rest;
    Some((kind, data))
}

impl<'a> Png<'a> {
    fn read(bytes: &'a [u8], limit: usize, frame: Option<(usize, usize)>) -> Option<Self> {
        let (start, mut input) = bytes.split_at_checked(33)?;
        if &start[8..16] != b"\0\0\0\rIHDR" || crc32(0, &start[12..29]) != word(&start[29..]) {
            return None;
        }
        let header = &start[16..29];
        if header[10..12] != [0, 0] || header[12] > 1 {
            return None;
        }
        let width = word(header) as usize;
        let height = word(&header[4..]) as usize;
        if !(1..=8192).contains(&width)
            || !(1..=8192).contains(&height)
            || width * height > limit
            || frame.is_some_and(|size| size != (width, height))
        {
            return None;
        }
        let depth = usize::from(header[8]);
        let color = header[9];
        let channels = match (color, depth) {
            (0, 1 | 2 | 4 | 8 | 16) | (3, 1 | 2 | 4 | 8) => 1,
            (2, 8 | 16) => 3,
            (4, 8 | 16) => 2,
            (6, 8 | 16) => 4,
            _ => return None,
        };
        let mut palette = &[][..];
        let mut transparency = &[][..];
        let mut compressed = None;
        let mut length = 0;
        let mut has_data = false;
        let mut ended = false;
        loop {
            let before = input;
            let (kind, data) = chunk(&mut input)?;
            match kind {
                b"PLTE" => {
                    if compressed.is_some()
                        || !palette.is_empty()
                        || !transparency.is_empty()
                        || matches!(color, 0 | 4)
                        || data.is_empty()
                        || !data.len().is_multiple_of(3)
                        || data.len() / 3 > 256.min(1 << depth)
                    {
                        return None;
                    }
                    palette = data;
                }
                b"tRNS" => {
                    if compressed.is_some() || !transparency.is_empty() {
                        return None;
                    }
                    match color {
                        0 | 2
                            if data.len() == 2 * channels
                                && data
                                    .as_chunks::<2>()
                                    .0
                                    .iter()
                                    .all(|&key| usize::from(u16::from_be_bytes(key)) < 1 << depth) => {}
                        3 if !data.is_empty() && data.len() <= palette.len() / 3 => {}
                        _ => return None,
                    }
                    transparency = data;
                }
                b"IDAT" => {
                    if ended || (color == 3 && palette.is_empty()) {
                        return None;
                    }
                    let start = compressed.get_or_insert(before);
                    length = start.len() - input.len();
                    has_data |= !data.is_empty();
                }
                b"IEND" => {
                    let compressed = &compressed?[..length];
                    if !data.is_empty() || !has_data {
                        return None;
                    }
                    return Some(Self {
                        width,
                        height,
                        depth,
                        color,
                        channels,
                        interlaced: header[12] == 1,
                        palette,
                        transparency,
                        compressed,
                    });
                }
                _ if kind[0] & 32 != 0 => ended = compressed.is_some(),
                _ => return None,
            }
        }
    }

    fn passes(&self) -> impl Iterator<Item = Pass> + '_ {
        const ADAM7: [(usize, usize, usize, usize); 7] =
            [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)];
        let layout = if self.interlaced { &ADAM7[..] } else { &[(0, 0, 1, 1)][..] };
        layout.iter().filter_map(|&(x, y, dx, dy)| {
            if x >= self.width || y >= self.height {
                return None;
            }
            let columns = (self.width - x).div_ceil(dx);
            let rows = (self.height - y).div_ceil(dy);
            let stride = 1 + (columns * self.channels * self.depth).div_ceil(8);
            Some(Pass { x, y, dx, dy, rows, stride })
        })
    }

    fn levels(&self) -> Vec<[u8; 4]> {
        if self.depth > 8 {
            return Vec::new();
        }
        if self.color == 3 {
            let colors = self.palette.as_chunks::<3>().0.iter();
            let alphas = self.transparency.iter().copied().chain(std::iter::repeat(255));
            return colors.zip(alphas).map(|(&[r, g, b], a)| rgba(r, g, b, a)).collect();
        }
        let max = (1 << self.depth) - 1;
        let clear = self.transparency.first_chunk().map(|&key| usize::from(u16::from_be_bytes(key)));
        let level = |v: usize| if clear == Some(v) { [0; 4] } else { gray(((v * 255 + max / 2) / max) as u8) };
        (0..=max).map(level).collect()
    }

    fn row(&self, bytes: &[u8], levels: &[[u8; 4]], output: &mut [[u8; 4]], step: usize) -> Option<()> {
        let key = self.transparency;
        match (self.color, self.depth) {
            (0 | 3, 8) => unpack::<1>(bytes, levels, output, step)?,
            (0 | 3, 4) => unpack::<2>(bytes, levels, output, step)?,
            (0 | 3, 2) => unpack::<4>(bytes, levels, output, step)?,
            (0 | 3, 1) => unpack::<8>(bytes, levels, output, step)?,
            (0, _) => paint(bytes, output, step, |v: [u8; 2]| if v == *key { [0; 4] } else { gray(high(v)) }),
            (2, 8) => {
                let clear = if let &[_, r, _, g, _, b] = key { Some([r, g, b]) } else { None };
                paint(bytes, output, step, |rgb: [u8; 3]| {
                    let [r, g, b] = rgb;
                    if clear == Some(rgb) { [0; 4] } else { [r, g, b, 255] }
                });
            }
            (2, _) => paint(bytes, output, step, |v: [u8; 6]| {
                let [a, b, c, d, e, f] = v;
                if v == *key { [0; 4] } else { [high([a, b]), high([c, d]), high([e, f]), 255] }
            }),
            (4, 8) => paint(bytes, output, step, |[v, a]: [u8; 2]| rgba(v, v, v, a)),
            (4, _) => paint(bytes, output, step, |[a, b, c, d]: [u8; 4]| {
                let v = high([a, b]);
                rgba(v, v, v, high([c, d]))
            }),
            (_, 8) => paint(bytes, output, step, |[r, g, b, a]: [u8; 4]| rgba(r, g, b, a)),
            _ => paint(bytes, output, step, |[a, b, c, d, e, f, g, h]: [u8; 8]| {
                rgba(high([a, b]), high([c, d]), high([e, f]), high([g, h]))
            }),
        }
        Some(())
    }
}

fn unpack<const N: usize>(bytes: &[u8], levels: &[[u8; 4]], output: &mut [[u8; 4]], step: usize) -> Option<()> {
    let depth = 8 / N;
    let level = |byte: u8, i: usize| levels.get(usize::from(byte) >> (8 - depth - i * depth) & ((1 << depth) - 1));
    let (whole, rest) = if step == 1 { output.as_chunks_mut::<N>() } else { (&mut [][..], output) };
    for (pixels, &byte) in whole.iter_mut().zip(bytes) {
        for (i, pixel) in pixels.iter_mut().enumerate() {
            *pixel = *level(byte, i)?;
        }
    }
    let bytes = &bytes[whole.len()..];
    for (x, pixel) in rest.iter_mut().step_by(step).enumerate() {
        *pixel = *level(bytes[x / N], x % N)?;
    }
    Some(())
}

fn paint<const N: usize>(bytes: &[u8], output: &mut [[u8; 4]], step: usize, color: impl Fn([u8; N]) -> [u8; 4]) {
    let samples = bytes.as_chunks::<N>().0;
    if step == 1 {
        for (pixel, sample) in output.iter_mut().zip(samples) {
            *pixel = color(*sample);
        }
    } else {
        for (pixel, sample) in output.iter_mut().step_by(step).zip(samples) {
            *pixel = color(*sample);
        }
    }
}

fn high(sample: [u8; 2]) -> u8 {
    let v = u16::from_be_bytes(sample);
    ((v - (((v >> 1) + 64) >> 7) + 128) >> 8) as u8
}

fn gray(v: u8) -> [u8; 4] {
    [v, v, v, 255]
}

fn rgba(r: u8, g: u8, b: u8, a: u8) -> [u8; 4] {
    let alpha = u32::from(a);
    let channel = |v: u8| (((u32::from(v) * alpha + 128) * 257) >> 16) as u8;
    [channel(r), channel(g), channel(b), a]
}

struct Pass {
    x: usize,
    y: usize,
    dx: usize,
    dy: usize,
    rows: usize,
    stride: usize,
}

pub fn header_channel_depth(bytes: &[u8]) -> Option<u8> {
    const SIGNATURE: [u8; 16] = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    ];
    if bytes.len() < 25 || !bytes.starts_with(&SIGNATURE) {
        return None;
    }
    let depth = bytes[24];
    matches!(depth, 1 | 2 | 4 | 8 | 16).then_some(depth)
}

pub fn dimensions(bytes: &[u8], pixel_limit: usize) -> Option<(usize, usize)> {
    let png = Png::read(bytes, pixel_limit, None)?;
    Some((png.width, png.height))
}

pub fn decode(
    bytes: &[u8],
    pixel_limit: usize,
    frame: Option<(usize, usize)>,
    allows: impl FnOnce(usize) -> bool,
    inflate_zlib: impl FnOnce(&[u8], usize) -> Option<Vec<u8>>,
) -> Option<Pixels> {
    decode_chunks(bytes, pixel_limit, frame, allows, |chunks, expected| {
        let first = chunks.next()?;
        let Some(second) = chunks.next() else {
            return inflate_zlib(first, expected);
        };
        let mut compressed = Vec::with_capacity(first.len() + second.len());
        compressed.extend_from_slice(first);
        compressed.extend_from_slice(second);
        for chunk in chunks {
            compressed.extend_from_slice(chunk);
        }
        inflate_zlib(&compressed, expected)
    })
}

pub fn decode_chunks<'a>(
    bytes: &'a [u8],
    pixel_limit: usize,
    frame: Option<(usize, usize)>,
    allows: impl FnOnce(usize) -> bool,
    inflate_zlib: impl FnOnce(&mut dyn Iterator<Item = &'a [u8]>, usize) -> Option<Vec<u8>>,
) -> Option<Pixels> {
    let png = Png::read(bytes, pixel_limit, frame)?;
    let (width, height) = (png.width, png.height);
    if !allows(width * height) {
        return None;
    }
    let expected = png.passes().map(|p| p.rows * p.stride).sum();
    let mut input = png.compressed;
    let mut chunks = std::iter::from_fn(|| {
        if input.is_empty() {
            return None;
        }
        let length = word(input) as usize;
        let data = &input[8..8 + length];
        input = &input[12 + length..];
        Some(data)
    });
    let mut raw = inflate_zlib(&mut chunks, expected)?;
    if raw.len() != expected {
        return None;
    }
    if !png.interlaced && (png.color, png.depth) == (6, 8) {
        let stride = width * 4 + 1;
        let premultiply = |row: &mut [u8]| {
            let (blocks, rest) = row.as_chunks_mut::<4>().0.as_chunks_mut::<8>();
            for block in blocks {
                let mut all_opaque = 0xffu8;
                let mut any_visible = 0u8;
                for pixel in block.iter() {
                    all_opaque &= pixel[3];
                    any_visible |= pixel[3];
                }
                if all_opaque == 255 {
                    continue;
                }
                if any_visible == 0 {
                    block.fill([0; 4]);
                    continue;
                }
                for pixel in block {
                    let [r, g, b, a] = *pixel;
                    *pixel = rgba(r, g, b, a);
                }
            }
            for pixel in rest {
                let [r, g, b, a] = *pixel;
                *pixel = rgba(r, g, b, a);
            }
        };
        let mut previous = &mut [][..];
        for row in raw.chunks_exact_mut(stride) {
            let (kind, bytes) = row.split_first_mut()?;
            filter::undo(*kind, bytes, previous, 4)?;
            premultiply(std::mem::replace(&mut previous, bytes));
        }
        premultiply(previous);
        for y in 0..height {
            raw.copy_within(y * stride + 1..(y + 1) * stride, y * width * 4);
        }
        raw.truncate(width * height * 4);
        return Some(Pixels { width, height, rgba: raw });
    }
    let mut rgba = vec![0; width * height * 4];
    let pixels = rgba.as_chunks_mut::<4>().0;
    let distance = (png.channels * png.depth).div_ceil(8);
    let levels = png.levels();
    let mut remaining = raw.as_mut_slice();
    for pass in png.passes() {
        let (rows, rest) = remaining.split_at_mut(pass.rows * pass.stride);
        remaining = rest;
        let mut previous = &[][..];
        for (i, row) in rows.chunks_exact_mut(pass.stride).enumerate() {
            let (kind, bytes) = row.split_first_mut()?;
            filter::undo(*kind, bytes, previous, distance)?;
            let start = (pass.y + i * pass.dy) * width;
            png.row(bytes, &levels, &mut pixels[start + pass.x..start + width], pass.dx)?;
            previous = bytes;
        }
    }
    Some(Pixels { width, height, rgba })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_png(width: usize, height: usize, pixels: &[[u8; 4]]) -> Vec<u8> {
        let mut raw = Vec::with_capacity(height * (width * 4 + 1));
        for row in pixels.chunks_exact(width) {
            raw.push(0);
            raw.extend_from_slice(row.as_flattened());
        }
        let mut ihdr = Vec::with_capacity(13);
        ihdr.extend_from_slice(&(width as u32).to_be_bytes());
        ihdr.extend_from_slice(&(height as u32).to_be_bytes());
        ihdr.extend_from_slice(&[8, 6, 0, 0, 0]);
        let mut file = b"\x89PNG\r\n\x1a\n".to_vec();
        for (name, data) in [(b"IHDR", ihdr.as_slice()), (b"IDAT", raw.as_slice()), (b"IEND", &[][..])] {
            file.extend_from_slice(&(data.len() as u32).to_be_bytes());
            file.extend_from_slice(name);
            file.extend_from_slice(data);
            file.extend_from_slice(&crc32(crc32(0, name), data).to_be_bytes());
        }
        file
    }

    #[test]
    fn premultiply_fast_paths_match_exact_division() {
        for a in 0..=255u8 {
            for v in 0..=255u8 {
                let expected = ((u16::from(v) * u16::from(a) + 127) / 255) as u8;
                assert_eq!(rgba(v, v, v, a), [expected, expected, expected, a]);
            }
        }
        for width in [1, 7, 8, 9, 15, 16, 17, 32] {
            let mut pixels = Vec::with_capacity(width * 4);
            for row in 0..4 {
                for x in 0..width {
                    let r = ((x * 37 + row * 19) % 256) as u8;
                    let g = ((x * 53 + row * 29) % 256) as u8;
                    let b = ((x * 71 + row * 41) % 256) as u8;
                    let a = match row {
                        0 => 255,
                        1 => 0,
                        2 => match x % 3 {
                            0 => 0,
                            1 => 255,
                            _ => 1 + ((x * 17) % 254) as u8,
                        },
                        _ => 1 + ((x * 43 + 11) % 254) as u8,
                    };
                    pixels.push([r, g, b, a]);
                }
            }
            let expected: Vec<u8> = pixels
                .iter()
                .flat_map(|&[r, g, b, a]| {
                    let ch = |v: u8| ((u16::from(v) * u16::from(a) + 127) / 255) as u8;
                    [ch(r), ch(g), ch(b), a]
                })
                .collect();
            let png = test_png(width, 4, &pixels);
            let decoded = decode(&png, 1 << 20, None, |_| true, |bytes, _| Some(bytes.to_vec())).unwrap();
            assert_eq!(decoded.rgba, expected, "width {width}");
        }
    }
}
