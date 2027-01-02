use crate::encoding::{self, Encoding};
use telegram_encodings::Charset;

const ALPHABET: &[u8; 45] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QrMessage {
    pub text: String,
    pub bytes: Vec<u8>,
}

impl QrMessage {
    fn encoding_for(designator: u32) -> Option<Encoding> {
        match designator {
            1 | 3 => Some(Encoding::IsoLatin1),
            0 | 2 => Some(Encoding::Cp437),
            4 => Some(Encoding::IsoLatin2),
            5 => Some(Encoding::IsoLatin3),
            6 => Some(Encoding::IsoLatin4),
            12 => Some(Encoding::IsoLatin6),
            15 => Some(Encoding::IsoLatin7),
            16 => Some(Encoding::IsoLatin8),
            18 => Some(Encoding::IsoLatin10),
            7 => Some(Encoding::Named(Charset::Iso8859_5)),
            8 => Some(Encoding::IsoArabic),
            9 => Some(Encoding::Named(Charset::Iso8859_7)),
            10 => Some(Encoding::IsoHebrew),
            11 => Some(Encoding::Named(Charset::Iso8859_9)),
            13 => Some(Encoding::IsoThai),
            17 => Some(Encoding::Named(Charset::Iso8859_15)),
            20 => Some(Encoding::ShiftJis),
            21 => Some(Encoding::WindowsCp1250),
            22 => Some(Encoding::WindowsCp1251),
            23 => Some(Encoding::WindowsCp1252),
            24 => Some(Encoding::WindowsCp1256),
            25 => Some(Encoding::Utf16),
            33 => Some(Encoding::Utf16Le),
            34 => Some(Encoding::Utf32Be),
            35 => Some(Encoding::Utf32Le),
            26 => Some(Encoding::Utf8),
            27 | 170 => Some(Encoding::Ascii),
            28 => Some(Encoding::Named(Charset::Big5)),
            29 => Some(Encoding::Named(Charset::Gb18030)),
            30 => Some(Encoding::Named(Charset::EucKr)),
            31 | 32 => Some(Encoding::Named(Charset::Gb18030)),
            _ => None,
        }
    }

    pub fn decode(data: &[u8], version: usize) -> Option<Self> {
        let lengths = if version < 10 {
            [10, 9, 8, 8]
        } else if version < 27 {
            [12, 11, 16, 10]
        } else {
            [14, 13, 16, 12]
        };
        let mut bits = QrBits::new(data);
        let mut current_encoding: Option<Encoding> = None;
        let mut is_marked = false;
        let mut runs: Vec<(Option<Encoding>, Vec<u8>)> = Vec::new();
        while bits.left() >= 4 {
            let mode = bits.next(4)?;
            if mode == 0 {
                break;
            }
            let part = match mode {
                1 => {
                    let count = bits.next(lengths[0])? as usize;
                    bits.digits(count)
                }
                2 => {
                    let count = bits.next(lengths[1])? as usize;
                    bits.letters(count)
                }
                4 => {
                    let count = bits.next(lengths[2])? as usize;
                    bits.bytes(count)
                }
                8 => {
                    let count = bits.next(lengths[3])? as usize;
                    bits.characters(count, 0xC0, [0x8140, 0xC140], 0x1F00)
                }
                13 if bits.next(4)? == 1 => {
                    let count = bits.next(lengths[3])? as usize;
                    bits.characters(count, 0x60, [0xA1A1, 0xA6A1], 0x0A00)
                }
                3 => bits.next(16).map(|_| Vec::new()),
                5 => {
                    is_marked = true;
                    Some(Vec::new())
                }
                9 => {
                    is_marked = true;
                    bits.next(8).map(|_| Vec::new())
                }
                7 => {
                    let designator = bits.designator()?;
                    let known = Self::encoding_for(designator)?;
                    current_encoding = Some(known);
                    Some(Vec::new())
                }
                _ => None,
            };
            let mut part = part?;
            if mode == 2 && is_marked {
                part = Self::separated(&part);
            }
            let used = match mode {
                8 => Some(Encoding::ShiftJis),
                13 => Some(Encoding::Named(Charset::Gb18030)),
                _ => current_encoding,
            };
            if let Some(last) = runs.last_mut().filter(|r| r.0 == used) {
                last.1.extend_from_slice(&part);
            } else {
                runs.push((used, part));
            }
        }
        let mut text = String::new();
        let mut total_bytes = 0usize;
        let has_characters = runs.iter().any(|run| run.0 == Some(Encoding::ShiftJis));
        for (enc, run_bytes) in &runs {
            total_bytes += run_bytes.len();
            let decoded = match enc {
                Some(enc) => encoding::decode(run_bytes, *enc)?,
                None => Self::unnamed(run_bytes, has_characters)?,
            };
            text.push_str(&decoded);
        }
        let mut bytes = Vec::with_capacity(total_bytes);
        for (_, run_bytes) in runs {
            bytes.extend_from_slice(&run_bytes);
        }
        Some(Self { text, bytes })
    }

    fn unnamed(bytes: &[u8], has_characters: bool) -> Option<String> {
        let has_letters = || bytes.windows(3).any(|part| matches!(part, [0x82..=0x84, _, 0x82..=0x84]));
        let likely = match bytes.first_chunk() {
            Some(b"ST00011") => Some(Encoding::WindowsCp1251),
            Some(b"ST00013") => Some(Encoding::Named(Charset::Koi8R)),
            _ if has_characters || has_letters() || Self::has_japanese(bytes) => Some(Encoding::ShiftJis),
            _ => None,
        };
        encoding::decode(bytes, Encoding::Utf8)
            .or_else(|| encoding::decode(bytes, likely?))
            .or_else(|| encoding::decode(bytes, Encoding::IsoLatin1))
    }

    fn has_japanese(bytes: &[u8]) -> bool {
        let is_voiced =
            bytes.windows(2).any(|pair| matches!(pair, [0xB6..=0xC4 | 0xCA..=0xCE, 0xDE] | [0xCA..=0xCE, 0xDF]));
        let has_kanji = || {
            bytes.windows(6).any(|run| {
                run.as_chunks::<2>().0.iter().all(|&[lead, trail]| (0x88..=0x9F).contains(&lead) && trail >= 0x40)
            })
        };
        is_voiced || has_kanji()
    }

    fn separated(letters: &[u8]) -> Vec<u8> {
        let mut result = Vec::with_capacity(letters.len());
        let mut index = 0;
        while index < letters.len() {
            let is_pair = letters[index] == b'%' && index + 1 < letters.len() && letters[index + 1] == b'%';
            result.push(if letters[index] == b'%' && !is_pair { 0x1D } else { letters[index] });
            index += if is_pair { 2 } else { 1 };
        }
        result
    }
}

struct QrBits<'a> {
    data: &'a [u8],
    position: usize,
}

impl<'a> QrBits<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, position: 0 }
    }

    fn left(&self) -> usize {
        self.data.len() * 8 - self.position
    }

    fn next(&mut self, count: usize) -> Option<u32> {
        if count > self.left() {
            return None;
        }
        let mut result = 0u32;
        for place in self.position..self.position + count {
            result = (result << 1) | u32::from((self.data[place >> 3] >> (7 - (place & 7))) & 1);
        }
        self.position += count;
        Some(result)
    }

    fn digits(&mut self, count: usize) -> Option<Vec<u8>> {
        let mut result = Vec::with_capacity(count);
        let mut start = 0;
        while start < count {
            let length = (count - start).min(3);
            let limit = match length {
                1 => 10u32,
                2 => 100u32,
                _ => 1000u32,
            };
            let value = self.next(length * 3 + 1)?;
            if value >= limit {
                return None;
            }
            match length {
                1 => result.push(b'0' + value as u8),
                2 => {
                    result.push(b'0' + (value / 10) as u8);
                    result.push(b'0' + (value % 10) as u8);
                }
                _ => {
                    result.push(b'0' + (value / 100) as u8);
                    result.push(b'0' + ((value / 10) % 10) as u8);
                    result.push(b'0' + (value % 10) as u8);
                }
            }
            start += 3;
        }
        Some(result)
    }

    fn letters(&mut self, count: usize) -> Option<Vec<u8>> {
        let mut result = Vec::with_capacity(count);
        let mut start = 0;
        while start < count {
            let is_pair = start + 1 < count;
            let value = self.next(if is_pair { 11 } else { 6 })? as usize;
            if value >= if is_pair { 45 * 45 } else { 45 } {
                return None;
            }
            if is_pair {
                result.push(ALPHABET[value / 45]);
                result.push(ALPHABET[value % 45]);
            } else {
                result.push(ALPHABET[value]);
            }
            start += 2;
        }
        Some(result)
    }

    fn bytes(&mut self, count: usize) -> Option<Vec<u8>> {
        if count.checked_mul(8)? > self.left() {
            return None;
        }
        let mut result = Vec::with_capacity(count);
        for _ in 0..count {
            result.push(self.next(8)? as u8);
        }
        Some(result)
    }

    fn characters(&mut self, count: usize, row: u32, starts: [u32; 2], limit: u32) -> Option<Vec<u8>> {
        if count.checked_mul(13)? > self.left() {
            return None;
        }
        let mut result = Vec::with_capacity(count * 2);
        for _ in 0..count {
            let value = self.next(13)?;
            let joined = ((value / row) << 8) | (value % row);
            let code = joined + starts[usize::from(joined >= limit)];
            result.push((code >> 8) as u8);
            result.push((code & 0xFF) as u8);
        }
        Some(result)
    }

    fn designator(&mut self) -> Option<u32> {
        let first = self.next(8)?;
        if first < 0x80 {
            return Some(first);
        }
        if first < 0xC0 {
            return self.next(8).map(|lo| ((first & 0x3F) << 8) | lo);
        }
        if first < 0xE0 {
            return self.next(16).map(|lo| ((first & 0x1F) << 16) | lo);
        }
        None
    }
}
