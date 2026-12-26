use crate::{Bytes, Dict, File, Object, Stream, budget::Budget, hex};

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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FaxRows {
    pub columns: usize,
    pub rows: usize,
    pub scheme: i64,
    pub aligned: bool,
    pub skip_end: bool,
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

    fn fax(&self, _input: &[u8], _spec: FaxRows, _budget: &mut Budget<'_>) -> Option<(Vec<u8>, usize)> {
        None
    }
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
            let settings = self.dictionary(params.get(index)).unwrap_or_default();
            let name = filter.name()?;
            let limit = LARGEST.min(self.budget.data());
            bytes = match name {
                "FlateDecode" | "Fl" | "LZWDecode" | "LZW" => {
                    let mut settings = settings;
                    if matches!(name, "LZWDecode" | "LZW")
                        && let Some(value @ Object::Reference(_)) = settings.get("EarlyChange")
                    {
                        let resolved = self.resolve(Some(value));
                        if let Some((_, entry)) =
                            std::rc::Rc::make_mut(&mut settings.0).iter_mut().find(|(key, _)| &**key == b"EarlyChange")
                        {
                            *entry = resolved;
                        }
                    }
                    let data = self.unpacker.unpack(name, &bytes, &settings, limit, &mut self.budget)?;
                    if data.len() > limit {
                        return None;
                    }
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

fn ascii_hex(bytes: &[u8]) -> Vec<u8> {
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

fn ascii85(bytes: &[u8], limit: usize) -> Option<Vec<u8>> {
    let mut output = Vec::with_capacity((bytes.len() / 5 * 4).min(limit));
    let (mut group, mut count) = (0u32, 0);
    for &byte in bytes {
        match byte {
            b'~' => break,
            b'z' if count == 0 => {
                if output.len() >= limit {
                    return None;
                }
                output.extend([0; 4])
            }
            b'!'..=b'u' => {
                group = group.wrapping_mul(85).wrapping_add(u32::from(byte - b'!'));
                count += 1;
                if count == 5 {
                    output.extend(group.to_be_bytes());
                    count = 0;
                    group = 0;
                }
            }
            _ => {}
        }
        if output.len() > limit {
            return None;
        }
    }
    if count > 1 {
        for _ in count..5 {
            group = group.wrapping_mul(85).wrapping_add(84)
        }
        output.extend_from_slice(&group.to_be_bytes()[..count - 1]);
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
    let size = (colors * bits / 8).max(1);
    let line = (colors * bits * columns).div_ceil(8);
    let count = bytes.len().div_ceil(line + 1).checked_mul(line).filter(|&n| n <= limit)?;
    if kind == 2 {
        for row in bytes.chunks_mut(line) {
            tiff(row, colors, bits)
        }
        return Some(bytes);
    }
    let mut output = vec![0u8; count];
    for (y, source) in bytes.chunks(line + 1).enumerate() {
        let (above, rows) = output.split_at_mut(y * line);
        let up = &above[above.len().saturating_sub(line)..];
        let row = &mut rows[..line];
        for (i, &byte) in source[1..].iter().enumerate() {
            let left = if i >= size { row[i - size] } else { 0 };
            let top = up.get(i).copied().unwrap_or_default();
            let guess = match source[0] {
                1 => left,
                2 => top,
                3 => ((u16::from(left) + u16::from(top)) / 2) as u8,
                4 => paeth(left, top, if i >= size && !up.is_empty() { up[i - size] } else { 0 }),
                _ => 0,
            };
            row[i] = byte.wrapping_add(guess);
        }
    }
    Some(output)
}

fn paeth(left: u8, up: u8, corner: u8) -> u8 {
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
}

fn tiff(row: &mut [u8], colors: usize, bits: usize) {
    match bits {
        8 => {
            for i in colors..row.len() {
                row[i] = row[i].wrapping_add(row[i - colors])
            }
        }
        16 => {
            let words = row.as_chunks_mut::<2>().0;
            for i in colors..words.len() {
                words[i] =
                    u16::from_be_bytes(words[i]).wrapping_add(u16::from_be_bytes(words[i - colors])).to_be_bytes();
            }
        }
        _ => {
            let mut last = [0u8; 32];
            let mut color = 0;
            let mask = (1 << bits) - 1;
            for byte in row {
                let mut result = 0;
                for shift in (0..8).step_by(bits).rev() {
                    last[color] = last[color].wrapping_add(*byte >> shift) & mask;
                    result |= last[color] << shift;
                    color = (color + 1) % colors;
                }
                *byte = result;
            }
        }
    }
}
