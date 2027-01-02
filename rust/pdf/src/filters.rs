use crate::{Bytes, Dict, File, Object, Stream, budget::Budget};
use telegram_picture_compression::{Codes, LzwReader};

pub const LARGEST: usize = 256 << 20;
const MOST_FILTERS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImageKind {
    Jpeg,
    Jpeg2000,
    Fax,
    Jbig2,
}

pub struct Image<'a> {
    pub kind: ImageKind,
    pub settings: Dict<'a>,
}

pub struct Decoded<'a> {
    pub bytes: Bytes<'a>,
    pub image: Option<Image<'a>>,
}

pub trait Unpack {
    fn unpack(
        &self,
        filter: &str,
        input: &[u8],
        settings: &Dict<'_>,
        limit: usize,
        budget: &mut Budget<'_>,
    ) -> Option<Vec<u8>>;
}

impl Unpack for () {
    fn unpack(&self, filter: &str, input: &[u8], _: &Dict<'_>, _: usize, _: &mut Budget<'_>) -> Option<Vec<u8>> {
        (matches!(filter, "FlateDecode" | "Fl") && input.len() <= 2).then(Vec::new)
    }
}

impl<'a> File<'a> {
    fn list(&mut self, dict: &Dict<'a>, long: &str, short: &str) -> Vec<Object<'a>> {
        match self.resolve(dict.get(long).or_else(|| dict.get(short))) {
            Object::Null => Vec::new(),
            Object::Array(values) => values.iter().take(MOST_FILTERS + 1).map(|v| self.resolve(Some(v))).collect(),
            other => vec![other],
        }
    }

    pub fn data(&mut self, stream: &Stream<'a>) -> Option<Bytes<'a>> {
        let bytes = self.plain(stream);
        let result = self.decode(bytes, &stream.dictionary)?;
        result.image.is_none().then_some(result.bytes)
    }

    pub fn decode(&mut self, mut bytes: Bytes<'a>, dict: &Dict<'a>) -> Option<Decoded<'a>> {
        let filters = self.list(dict, "Filter", "F");
        let params = self.list(dict, "DecodeParms", "DP");
        if filters.is_empty() {
            return self.budget.take(bytes.len()).then_some(Decoded { bytes, image: None });
        }
        if filters.len() > MOST_FILTERS || !self.budget.spend(bytes.len() + 256) {
            return None;
        }
        for (index, filter) in filters.iter().enumerate() {
            let given = self.dictionary(params.get(index)).unwrap_or_default();
            let settings = if given.pairs().iter().any(|(_, value)| matches!(value, Object::Reference(_))) {
                Dict::new(given.pairs().iter().map(|(key, value)| (key.clone(), self.resolve(Some(value)))).collect())
            } else {
                given
            };
            let name = filter.name()?;
            let limit = LARGEST.min(self.budget.data());
            bytes = match name {
                "FlateDecode" | "Fl" => {
                    let data = self.unpacker.unpack(name, &bytes, &settings, limit, &mut self.budget)?;
                    if data.len() > limit {
                        return None;
                    }
                    Bytes::owned(predict(data, &settings, self, limit)?)
                }
                "LZWDecode" | "LZW" => {
                    let is_late = self.integer(settings.get("EarlyChange")) == Some(0);
                    let codes = if is_late { Codes::Late } else { Codes::Early };
                    let data = LzwReader::new(&bytes[..], codes, || !self.budget.spend(1 << 16)).read_all(limit);
                    Bytes::owned(predict(data, &settings, self, limit)?)
                }
                "ASCII85Decode" | "A85" => Bytes::owned(ascii85(&bytes, limit)?),
                "ASCIIHexDecode" | "AHx" => Bytes::owned(ascii_hex(&bytes)),
                "RunLengthDecode" | "RL" => {
                    if !self.budget.charge(bytes.len(), 64) {
                        return None;
                    }
                    Bytes::owned(runs(&bytes, limit)?)
                }
                "Crypt" => bytes,
                _ => {
                    let kind = match name {
                        "DCT" | "DCTDecode" => ImageKind::Jpeg,
                        "JPXDecode" => ImageKind::Jpeg2000,
                        "CCITTFaxDecode" | "CCF" => ImageKind::Fax,
                        "JBIG2Decode" => ImageKind::Jbig2,
                        _ => return None,
                    };
                    return Some(Decoded { bytes, image: Some(Image { kind, settings }) });
                }
            };
            if !self.budget.take(bytes.len()) {
                return None;
            }
        }
        Some(Decoded { bytes, image: None })
    }
}

const fn hex_table() -> [u8; 256] {
    let mut table = [0xFF; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = match i as u8 {
            b @ b'0'..=b'9' => b - b'0',
            b @ b'A'..=b'F' => b - b'A' + 10,
            b @ b'a'..=b'f' => b - b'a' + 10,
            _ => 0xFF,
        };
        i += 1;
    }
    table
}

/// Value of a hex digit, or a byte of 16 or more for anything else.
static NIBBLES: [u8; 256] = hex_table();

fn ascii_hex(bytes: &[u8]) -> Vec<u8> {
    let end = bytes.iter().position(|&byte| byte == b'>').unwrap_or(bytes.len());
    let mut rest = &bytes[..end];
    let mut output = Vec::with_capacity(rest.len() / 2 + 1);
    let mut high = 0u8;
    let mut open = false;
    while let Some((&byte, tail)) = rest.split_first() {
        // Between pairs, eight digits in a row make four bytes at once.
        if !open && let Some(eight) = rest.first_chunk::<8>() {
            let n = eight.map(|digit| NIBBLES[usize::from(digit)]);
            if n.iter().all(|&value| value < 16) {
                output.extend_from_slice(&[n[0] << 4 | n[1], n[2] << 4 | n[3], n[4] << 4 | n[5], n[6] << 4 | n[7]]);
                rest = &rest[8..];
                continue;
            }
        }
        rest = tail;
        let value = NIBBLES[usize::from(byte)];
        if value < 16 {
            if open {
                output.push(high << 4 | value)
            } else {
                high = value
            }
            open = !open;
        }
    }
    if open {
        output.push(high << 4)
    }
    output
}

#[inline(always)]
fn ascii85_group(chunk: &[u8; 5]) -> Option<u32> {
    let d0 = chunk[0].wrapping_sub(b'!');
    let d1 = chunk[1].wrapping_sub(b'!');
    let d2 = chunk[2].wrapping_sub(b'!');
    let d3 = chunk[3].wrapping_sub(b'!');
    let d4 = chunk[4].wrapping_sub(b'!');
    if d0 < 85 && d1 < 85 && d2 < 85 && d3 < 85 && d4 < 85 {
        Some(
            u32::from(d0)
                .wrapping_mul(52_200_625)
                .wrapping_add(u32::from(d1).wrapping_mul(614_125))
                .wrapping_add(u32::from(d2).wrapping_mul(7_225))
                .wrapping_add(u32::from(d3).wrapping_mul(85))
                .wrapping_add(u32::from(d4)),
        )
    } else {
        None
    }
}

fn ascii85(bytes: &[u8], limit: usize) -> Option<Vec<u8>> {
    let append = |output: &mut Vec<u8>, bytes: &[u8]| {
        (bytes.len() <= limit - output.len()).then(|| output.extend_from_slice(bytes))
    };
    let mut output = Vec::with_capacity((bytes.len() / 5 * 4).min(limit));
    let (mut group, mut count) = (0u32, 0);
    let mut index = 0;
    while index < bytes.len() {
        let byte = bytes[index];
        match byte {
            b'~' => break,
            b'z' if count == 0 => {
                append(&mut output, &[0; 4])?;
                index += 1;
            }
            b'!'..=b'u' => {
                if count == 0
                    && limit - output.len() >= 4
                    && let Some(chunk) = bytes[index..].first_chunk::<5>()
                    && let Some(value) = ascii85_group(chunk)
                {
                    output.extend_from_slice(&value.to_be_bytes());
                    index += 5;
                    while limit - output.len() >= 4
                        && let Some(next) = bytes[index..].first_chunk::<5>()
                        && let Some(value) = ascii85_group(next)
                    {
                        output.extend_from_slice(&value.to_be_bytes());
                        index += 5;
                    }
                    continue;
                }
                index += 1;
                group = group.wrapping_mul(85).wrapping_add(u32::from(byte - b'!'));
                count += 1;
                if count == 5 {
                    append(&mut output, &group.to_be_bytes())?;
                    count = 0;
                    group = 0;
                }
            }
            _ => {
                index += 1;
                while index < bytes.len()
                    && bytes[index] != b'~'
                    && bytes[index] != b'z'
                    && !(b'!'..=b'u').contains(&bytes[index])
                {
                    index += 1;
                }
            }
        }
    }
    if count > 1 {
        for _ in count..5 {
            group = group.wrapping_mul(85).wrapping_add(84)
        }
        append(&mut output, &group.to_be_bytes()[..count - 1])?;
    }
    Some(output)
}

fn runs(bytes: &[u8], limit: usize) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut rest = bytes;
    while let Some((&count, tail)) = rest.split_first() {
        rest = tail;
        match count {
            128 => break,
            0..=127 => {
                let n = (usize::from(count) + 1).min(rest.len());
                if out.len() + n > limit {
                    return None;
                }
                out.extend_from_slice(&rest[..n]);
                rest = &rest[n..];
            }
            _ => {
                let Some((&value, tail)) = rest.split_first() else { break };
                let size = out.len() + 257 - usize::from(count);
                if size > limit {
                    return None;
                }
                out.resize(size, value);
                rest = tail;
            }
        }
    }
    Some(out)
}

fn predict<'a>(mut bytes: Vec<u8>, dict: &Dict<'a>, file: &mut File<'a>, limit: usize) -> Option<Vec<u8>> {
    let kind = file.integer(dict.get("Predictor")).unwrap_or(1);
    if kind <= 1 {
        return Some(bytes);
    }
    if !file.budget.charge(bytes.len(), 4) {
        return None;
    }
    let colors = file.integer(dict.get("Colors")).unwrap_or(1);
    let bits = file.integer(dict.get("BitsPerComponent")).unwrap_or(8);
    let columns = file.integer(dict.get("Columns")).unwrap_or(1);
    if !(1..=32).contains(&colors) || !matches!(bits, 1 | 2 | 4 | 8 | 16) || !(1..=1 << 24).contains(&columns) {
        return None;
    }
    let (colors, bits, columns) = (colors as usize, bits as usize, columns as usize);
    let size = (colors * bits).div_ceil(8);
    let line = (colors * bits * columns).div_ceil(8);
    let count = bytes.len().div_ceil(line + 1).checked_mul(line).filter(|&n| n <= limit)?;
    if kind == 2 {
        for row in bytes.chunks_mut(line) {
            tiff(row, colors, bits)
        }
        return Some(bytes);
    }
    let mut output = vec![0u8; count];
    let zeros = vec![0u8; line.min(bytes.len())];
    for (y, source) in bytes.chunks(line + 1).enumerate() {
        let (above, rows) = output.split_at_mut(y * line);
        let up = &above[above.len().saturating_sub(line)..];
        let up = if up.is_empty() { &zeros[..] } else { up };
        let (filter, source) = (source[0], &source[1..]);
        let row = &mut rows[..source.len()];
        let up = &up[..source.len()];
        match size {
            _ if line < 4 => unfilter_from(filter, row, source, up, size),
            1 => unfilter::<1>(filter, row, source, up),
            2 => unfilter::<2>(filter, row, source, up),
            3 => unfilter::<3>(filter, row, source, up),
            4 => unfilter::<4>(filter, row, source, up),
            6 => unfilter::<6>(filter, row, source, up),
            8 => unfilter::<8>(filter, row, source, up),
            _ => unfilter_from(filter, row, source, up, size),
        }
    }
    Some(output)
}

fn unfilter<const SIZE: usize>(filter: u8, row: &mut [u8], source: &[u8], up: &[u8]) {
    match filter {
        1 => walk::<SIZE>(row, source, up, |left, _, _| left),
        2 => {
            for ((byte, &source), &top) in row.iter_mut().zip(source).zip(up) {
                *byte = source.wrapping_add(top);
            }
        }
        3 => walk::<SIZE>(row, source, up, |left, top, _| ((u16::from(left) + u16::from(top)) / 2) as u8),
        4 => if SIZE == 4 {
            walk::<SIZE>(row, source, up, paeth_wide)
        } else {
            walk::<SIZE>(row, source, up, paeth)
        },
        _ => row.copy_from_slice(source),
    }
}

#[inline(always)]
fn walk<const SIZE: usize>(row: &mut [u8], source: &[u8], up: &[u8], guess: impl Fn(u8, u8, u8) -> u8) {
    let (pixels, rest) = row.as_chunks_mut::<SIZE>();
    let mut left = [0u8; SIZE];
    let mut corner = [0u8; SIZE];
    for ((pixel, source), top) in pixels.iter_mut().zip(source.as_chunks::<SIZE>().0).zip(up.as_chunks::<SIZE>().0) {
        for i in 0..SIZE {
            left[i] = source[i].wrapping_add(guess(left[i], top[i], corner[i]));
        }
        corner = *top;
        *pixel = left;
    }
    let done = pixels.len() * SIZE;
    for (i, (byte, &source)) in rest.iter_mut().zip(&source[done..]).enumerate() {
        *byte = source.wrapping_add(guess(left[i], up[done + i], corner[i]));
    }
}

fn unfilter_from(filter: u8, row: &mut [u8], source: &[u8], up: &[u8], size: usize) {
    for i in 0..source.len() {
        let left = if i >= size { row[i - size] } else { 0 };
        let top = up[i];
        let guess = match filter {
            1 => left,
            2 => top,
            3 => ((u16::from(left) + u16::from(top)) / 2) as u8,
            4 => paeth(left, top, if i >= size { up[i - size] } else { 0 }),
            _ => 0,
        };
        row[i] = source[i].wrapping_add(guess);
    }
}

#[inline(always)]
fn paeth(left: u8, up: u8, corner: u8) -> u8 {
    let a = i16::from(left);
    let b = i16::from(up);
    let c = i16::from(corner);
    let da = b - c;
    let db = a - c;
    let dc = da + db;
    let ma = da >> 15;
    let mb = db >> 15;
    let mc = dc >> 15;
    let pa = (da ^ ma) - ma;
    let pb = (db ^ mb) - mb;
    let pc = (dc ^ mc) - mc;
    let (d, p) = if pa <= pb { (pa, left) } else { (pb, up) };
    if d <= pc { p } else { corner }
}

#[inline(always)]
fn paeth_wide(left: u8, up: u8, corner: u8) -> u8 {
    let a = i32::from(left);
    let b = i32::from(up);
    let c = i32::from(corner);
    let da = b - c;
    let db = a - c;
    let dc = da + db;
    let ma = da >> 31;
    let mb = db >> 31;
    let mc = dc >> 31;
    let pa = (da ^ ma) - ma;
    let pb = (db ^ mb) - mb;
    let pc = (dc ^ mc) - mc;
    let (d, p) = if pa <= pb { (pa, a) } else { (pb, b) };
    (if d <= pc { p } else { c }) as u8
}

fn tiff(row: &mut [u8], colors: usize, bits: usize) {
    match bits {
        8 => match colors {
            _ if row.len() < 16 => step(row, colors),
            1 => sums::<1>(row),
            2 => sums::<2>(row),
            3 => sums::<3>(row),
            4 => sums::<4>(row),
            _ => step(row, colors),
        },
        16 => match colors {
            1 => sums16::<1>(row),
            2 => sums16::<2>(row),
            3 => sums16::<3>(row),
            4 => sums16::<4>(row),
            _ => {
                let words = row.as_chunks_mut::<2>().0;
                for i in colors..words.len() {
                    words[i] =
                        u16::from_be_bytes(words[i]).wrapping_add(u16::from_be_bytes(words[i - colors])).to_be_bytes();
                }
            }
        },
        _ => tiff_packed(row, colors, bits),
    }
}

fn sums16<const COLORS: usize>(row: &mut [u8]) {
    let mut left = [0u16; COLORS];
    let (pixels, rest) = row.as_chunks_mut::<2>().0.as_chunks_mut::<COLORS>();
    for pixel in pixels {
        for i in 0..COLORS {
            left[i] = left[i].wrapping_add(u16::from_be_bytes(pixel[i]));
            pixel[i] = left[i].to_be_bytes();
        }
    }
    for (word, left) in rest.iter_mut().zip(left) {
        *word = left.wrapping_add(u16::from_be_bytes(*word)).to_be_bytes();
    }
}

fn tiff_packed(row: &mut [u8], colors: usize, bits: usize) {
    match (bits, colors) {
        (1, 1) => {
            let mut last = 0u8;
            for byte in row {
                let mut x = *byte;
                x ^= x >> 1;
                x ^= x >> 2;
                x ^= x >> 4;
                x ^= last;
                *byte = x;
                last = (x & 1).wrapping_neg();
            }
        }
        (1, 2) => {
            let mut last = 0u8;
            for byte in row {
                let mut x = *byte;
                x ^= x >> 2;
                x ^= x >> 4;
                x ^= last;
                *byte = x;
                last = (x & 0x03).wrapping_mul(0x55);
            }
        }
        (1, 4) => {
            let mut last = 0u8;
            for byte in row {
                let mut x = *byte;
                x ^= x >> 4;
                x ^= last;
                *byte = x;
                let tail = x & 0x0f;
                last = tail | (tail << 4);
            }
        }
        (2, 1) => {
            let mut last = 0u8;
            for byte in row {
                let b = *byte;
                let a = last.wrapping_add(b >> 6) & 3;
                let c = a.wrapping_add(b >> 4) & 3;
                let d = c.wrapping_add(b >> 2) & 3;
                last = d.wrapping_add(b) & 3;
                *byte = (a << 6) | (c << 4) | (d << 2) | last;
            }
        }
        (2, 4) => {
            let mut last = [0u8; 4];
            for byte in row {
                let b = *byte;
                last[0] = last[0].wrapping_add(b >> 6) & 3;
                last[1] = last[1].wrapping_add(b >> 4) & 3;
                last[2] = last[2].wrapping_add(b >> 2) & 3;
                last[3] = last[3].wrapping_add(b) & 3;
                *byte = (last[0] << 6) | (last[1] << 4) | (last[2] << 2) | last[3];
            }
        }
        (4, 1) => {
            let mut last = 0u8;
            for byte in row {
                let b = *byte;
                let hi = last.wrapping_add(b >> 4) & 0x0f;
                last = hi.wrapping_add(b) & 0x0f;
                *byte = (hi << 4) | last;
            }
        }
        (4, 2) => {
            let mut c0 = 0u8;
            let mut c1 = 0u8;
            for byte in row {
                let b = *byte;
                c0 = c0.wrapping_add(b >> 4) & 0x0f;
                c1 = c1.wrapping_add(b) & 0x0f;
                *byte = (c0 << 4) | c1;
            }
        }
        _ => {
            let mut last = [0u8; 32];
            let mut color = 0;
            let mask = (1 << bits) - 1;
            for byte in row {
                let b = *byte;
                let mut result = 0;
                let mut shift = 8;
                while shift > 0 {
                    shift -= bits;
                    let next = last[color].wrapping_add(b >> shift) & mask;
                    last[color] = next;
                    result |= next << shift;
                    color += 1;
                    if color == colors {
                        color = 0;
                    }
                }
                *byte = result;
            }
        }
    }
}

fn step(row: &mut [u8], colors: usize) {
    for i in colors..row.len() {
        row[i] = row[i].wrapping_add(row[i - colors])
    }
}

fn sums<const COLORS: usize>(row: &mut [u8]) {
    let mut left = [0u8; COLORS];
    let (pixels, rest) = row.as_chunks_mut::<COLORS>();
    for pixel in pixels {
        for i in 0..COLORS {
            left[i] = left[i].wrapping_add(pixel[i]);
        }
        *pixel = left;
    }
    for (byte, left) in rest.iter_mut().zip(left) {
        *byte = byte.wrapping_add(left);
    }
}

#[cfg(test)]
mod tests {
    use super::{ascii_hex, ascii85, tiff, unfilter, unfilter_from};
    use crate::hex;

    #[test]
    fn paeth_variants_match_reference_formula() {
        let reference = |left: u8, up: u8, corner: u8| {
            let sum = i16::from(left) + i16::from(up) - i16::from(corner);
            let distances = [left, up, corner].map(|n| (sum - i16::from(n)).abs());
            let [a, b, c] = distances;
            if a <= b && a <= c {
                left
            } else if b <= c {
                up
            } else {
                corner
            }
        };
        for left in (0..=255u8).step_by(5) {
            for up in (0..=255u8).step_by(5) {
                for corner in (0..=255u8).step_by(5) {
                    let expected = reference(left, up, corner);
                    assert_eq!(super::paeth(left, up, corner), expected);
                    assert_eq!(super::paeth_wide(left, up, corner), expected);
                }
            }
        }
        for &(left, up, corner) in &[(0, 0, 0), (255, 255, 255), (0, 255, 128), (128, 128, 0), (128, 0, 128), (0, 128, 128), (10, 20, 15), (20, 10, 15), (255, 0, 255), (0, 255, 255)] {
            let expected = reference(left, up, corner);
            assert_eq!(super::paeth(left, up, corner), expected);
            assert_eq!(super::paeth_wide(left, up, corner), expected);
        }
    }

    #[test]
    fn rows_of_whole_pixels_give_the_bytes_of_the_walk_byte_by_byte() {
        let bytes = |seed: usize| move |at: usize| ((at * 197 + seed * 91 + at * at) >> 2) as u8;
        for filter in 0..=6 {
            for length in 0..50 {
                let source: Vec<u8> = (0..length).map(bytes(filter as usize)).collect();
                let up: Vec<u8> = (0..length).map(bytes(7)).collect();
                let check = |size: usize, run: fn(u8, &mut [u8], &[u8], &[u8])| {
                    let (mut row, mut expected) = (vec![9; length], vec![9; length]);
                    run(filter, &mut row, &source, &up);
                    unfilter_from(filter, &mut expected, &source, &up, size);
                    assert_eq!(row, expected, "filter {filter}, size {size}, length {length}");
                };
                check(1, unfilter::<1>);
                check(2, unfilter::<2>);
                check(3, unfilter::<3>);
                check(4, unfilter::<4>);
                check(6, unfilter::<6>);
                check(8, unfilter::<8>);
            }
        }
    }

    #[test]
    fn rows_of_eight_bit_colours_add_the_colour_one_pixel_before() {
        for colors in 1..=6 {
            for length in 0..50 {
                let source: Vec<u8> = (0..length).map(|at| (at * 197 + colors * 91) as u8).collect();
                let mut expected = source.clone();
                for i in colors..length {
                    expected[i] = expected[i].wrapping_add(expected[i - colors]);
                }
                let mut row = source;
                tiff(&mut row, colors, 8);
                assert_eq!(row, expected, "{colors} colours, length {length}");
            }
        }
    }

    #[test]
    fn tiff_predictor_fast_paths_match_reference_for_all_depths() {
        let mut ref_row = Vec::new();
        for colors in 1..=6 {
            for length in 0..50 {
                let source: Vec<u8> = (0..length).map(|at| ((at * 197 + colors * 91 + at * at) >> 1) as u8).collect();
                ref_row.clone_from(&source);
                let words = ref_row.as_chunks_mut::<2>().0;
                for i in colors..words.len() {
                    words[i] = u16::from_be_bytes(words[i])
                        .wrapping_add(u16::from_be_bytes(words[i - colors]))
                        .to_be_bytes();
                }
                let mut row = source;
                tiff(&mut row, colors, 16);
                assert_eq!(row, ref_row, "16-bit {colors} colours, length {length}");
            }
        }
        for bits in [1, 2, 4] {
            let mask = (1u8 << bits) - 1;
            for colors in [1, 2, 3, 4, 5, 6, 7, 8, 32] {
                for length in 0..50 {
                    let source: Vec<u8> =
                        (0..length).map(|at: usize| at.wrapping_mul(173).wrapping_add(colors * 41 + bits * 19) as u8).collect();
                    let mut expected = source.clone();
                    let mut last = [0u8; 32];
                    let mut color = 0;
                    for byte in &mut expected {
                        let mut result = 0;
                        for shift in (0..8).step_by(bits).rev() {
                            last[color] = last[color].wrapping_add(*byte >> shift) & mask;
                            result |= last[color] << shift;
                            color = (color + 1) % colors;
                        }
                        *byte = result;
                    }
                    let mut row = source;
                    tiff(&mut row, colors, bits);
                    assert_eq!(row, expected, "{bits}-bit {colors} colours, length {length}");
                }
            }
        }
        for (bits, colors) in [(1, 1), (1, 2), (1, 4), (2, 1), (2, 4), (4, 1), (4, 2)] {
            let mask = (1u8 << bits) - 1;
            let mut input = vec![0u8; 256 * 2];
            for b in 0..256 {
                input[b * 2] = b as u8;
                input[b * 2 + 1] = 255u8.wrapping_sub(b as u8);
            }
            let mut expected = input.clone();
            let mut last = [0u8; 32];
            let mut color = 0;
            for byte in &mut expected {
                let mut result = 0;
                for shift in (0..8).step_by(bits).rev() {
                    last[color] = last[color].wrapping_add(*byte >> shift) & mask;
                    result |= last[color] << shift;
                    color = (color + 1) % colors;
                }
                *byte = result;
            }
            let mut row = input;
            tiff(&mut row, colors, bits);
            assert_eq!(row, expected, "exhaustive {bits}-bit {colors} colours");
        }
    }

    #[test]
    fn ascii_hex_fast_path_matches_scalar_decoder() {
        fn scalar(bytes: &[u8]) -> Vec<u8> {
            let mut output = Vec::new();
            let mut high = None;
            for &byte in bytes {
                if byte == b'>' {
                    break;
                }
                if let Some(n) = hex(byte) {
                    if let Some(first) = high.take() { output.push(first << 4 | n) } else { high = Some(n) }
                }
            }
            if let Some(n) = high {
                output.push(n << 4)
            }
            output
        }
        let alphabet = b"0123456789abcdefABCDEF \n>gG\xff";
        let mut state = 0x2545_f491_4f6c_dd1du64;
        for length in 0..70 {
            for _ in 0..200 {
                let input: Vec<u8> = (0..length)
                    .map(|_| {
                        state ^= state << 13;
                        state ^= state >> 7;
                        state ^= state << 17;
                        alphabet[(state >> 16) as usize % alphabet.len()]
                    })
                    .collect();
                assert_eq!(ascii_hex(&input), scalar(&input), "{input:?}");
            }
        }
        assert_eq!(
            ascii_hex(b"0123456789abcdefABCDEF1>zz"),
            [0x01, 0x23, 0x45, 0x67, 0x89, 0xab, 0xcd, 0xef, 0xab, 0xcd, 0xef, 0x10]
        );
    }

    #[test]
    fn ascii85_never_passes_its_limit() {
        let check = |input: &[u8], limit, bytes: Option<&[u8]>| assert_eq!(ascii85(input, limit).as_deref(), bytes);
        check(b"z", 3, None);
        check(b"!!!!!", 3, None);
        check(b"z", 4, Some(&[0; 4]));
        check(b"!!", 0, None);
        check(b"!!", 1, Some(&[0]));
        check(b"z!!!!", 6, None);
        check(b"z!!", 4, None);
        check(b"9jqo^", 4, Some(b"Man "));
        check(b"9jqo^", 3, None);
    }

    #[test]
    fn ascii85_fast_path_matches_scalar_decoder() {
        let scalar = |bytes: &[u8], limit: usize| -> Option<Vec<u8>> {
            let mut output = Vec::new();
            let (mut group, mut count) = (0u32, 0usize);
            for &byte in bytes {
                match byte {
                    b'~' => break,
                    b'z' if count == 0 => {
                        if limit - output.len() < 4 {
                            return None;
                        }
                        output.extend_from_slice(&[0; 4]);
                    }
                    b'!'..=b'u' => {
                        group = group.wrapping_mul(85).wrapping_add(u32::from(byte - b'!'));
                        count += 1;
                        if count == 5 {
                            if limit - output.len() < 4 {
                                return None;
                            }
                            output.extend_from_slice(&group.to_be_bytes());
                            count = 0;
                            group = 0;
                        }
                    }
                    _ => {}
                }
            }
            if count > 1 {
                for _ in count..5 {
                    group = group.wrapping_mul(85).wrapping_add(84);
                }
                if limit - output.len() < count - 1 {
                    return None;
                }
                output.extend_from_slice(&group.to_be_bytes()[..count - 1]);
            }
            Some(output)
        };
        let cases: &[&[u8]] = &[
            b"",
            b"~>",
            b"!",
            b"!!",
            b"!!!",
            b"!!!!",
            b"9jqo^",
            b"9jqo^~>",
            b"9jqo^!~>",
            b"9jqo^9jqo^",
            b"9jqo^!!!!",
            b"9jqo^z9jqo^BlbD-BleB1~>",
            b"9jq\no^Bl\nbD-BleB1~>",
            b"9jvqo^BlbD-!z!!~>",
            b"9j~qo^",
            b"uuuuu9jqo^uuuuu~>",
            b"zzzzz~>",
            b"   9jqo^   BlbD-   ",
        ];
        for &input in cases {
            for limit in [0, 1, 2, 3, 4, 5, 7, 8, 16, 1024, usize::MAX] {
                assert_eq!(ascii85(input, limit), scalar(input, limit), "input={input:?} limit={limit}");
            }
        }
        let mut long = Vec::new();
        for i in 0..1000usize {
            long.push(b'!' + ((i * 37 + (i >> 2)) % 85) as u8);
            if i % 72 == 71 {
                long.push(b'\n');
            } else if i % 53 == 0 {
                long.push(b'z');
            } else if i % 89 == 0 {
                long.push(b'v');
            }
        }
        long.extend_from_slice(b"~>");
        for limit in [0, 3, 4, 63, 64, 65, 512, 4096] {
            assert_eq!(ascii85(&long, limit), scalar(&long, limit), "long limit={limit}");
        }
    }
}
