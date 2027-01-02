const LEADS: usize = 0xff - 0x81;
const TRAILS: usize = 0xff - 0x40;
const UNKNOWN: u16 = 0xfffd;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Order {
    Little,
    Big,
}

pub fn utf8(bytes: &[u8]) -> Option<&[u8]> {
    if !is_utf8(bytes) {
        return None;
    }
    if cfg!(target_vendor = "apple") {
        return Some(bytes);
    }
    Some(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes))
}

fn is_utf8(bytes: &[u8]) -> bool {
    const LANES: usize = 64;
    const BEFORE: usize = 3;
    const LONG: usize = 8 * LANES;
    let mut padded = [0; BEFORE + LANES];
    let first = bytes.len().min(LANES);
    padded[BEFORE..BEFORE + first].copy_from_slice(&bytes[..first]);
    let mut start = 0;
    while start + LANES <= bytes.len() {
        let window = match start {
            0 => &padded,
            _ => bytes[start - BEFORE..].first_chunk().unwrap_or(&padded),
        };
        start += LANES;
        if window.is_ascii() {
            while let Some(part) = bytes[start..].first_chunk::<LONG>()
                && part.iter().fold(0, |all, byte| all | byte) < 0x80
            {
                start += LONG;
            }
        } else if has_fault(window) {
            return false;
        }
    }
    if start > 0 {
        let rest = &bytes[start - BEFORE..];
        padded = [0; BEFORE + LANES];
        padded[..rest.len()].copy_from_slice(rest);
    }
    !has_fault(&padded)
}

fn has_fault<const N: usize>(window: &[u8; N]) -> bool {
    let mut fault = false;
    for index in 3..N {
        let [third, second, before, byte] = [window[index - 3], window[index - 2], window[index - 1], window[index]];
        let continues = byte & 0xc0 == 0x80;
        let is_due = (before >= 0xc0) | (second >= 0xe0) | (third >= 0xf0);
        fault |= (continues != is_due)
            | (byte == 0xc0)
            | (byte == 0xc1)
            | (byte >= 0xf5)
            | ((before == 0xe0) & (byte < 0xa0))
            | ((before == 0xed) & (byte >= 0xa0))
            | ((before == 0xf0) & (byte < 0x90))
            | ((before == 0xf4) & (byte >= 0x90));
    }
    fault
}

pub fn utf16(bytes: &[u8], order: Order) -> Option<Vec<u8>> {
    match order {
        Order::Little => transcode(bytes, u16::from_le_bytes),
        Order::Big => transcode(bytes, u16::from_be_bytes),
    }
}

fn transcode(bytes: &[u8], unit: impl Fn([u8; 2]) -> u16 + Copy) -> Option<Vec<u8>> {
    const LANES: usize = 16;
    const BUF: usize = 512;
    let (pairs, _) = bytes.as_chunks::<2>();
    let mut out = Vec::new();
    let mut scratch = [0u8; BUF];
    let mut pos = 0usize;
    let mut index = 0usize;
    while index < pairs.len() {
        if pos > BUF - 64 {
            flush_utf16(&mut out, &scratch, &mut pos, index, pairs.len());
        }
        if let Some(block) = pairs[index..].first_chunk::<LANES>() {
            let units = block.map(unit);
            let or_all = units.iter().fold(0u16, |all, &u| all | u);
            if or_all < 0x80 {
                let ascii = units.map(|u| u as u8);
                scratch[pos..pos + LANES].copy_from_slice(&ascii);
                pos += LANES;
                index += LANES;
                continue;
            }
            if or_all < 0x800 {
                for u in units {
                    let p = pos;
                    if u < 0x80 {
                        scratch[p] = u as u8;
                        pos = p + 1;
                    } else {
                        scratch[p] = 0xc0 | (u >> 6) as u8;
                        scratch[p + 1] = 0x80 | (u as u8 & 0x3f);
                        pos = p + 2;
                    }
                }
                index += LANES;
                continue;
            }
            let (mut surr, mut low) = (false, false);
            for u in units {
                surr |= u & 0xf800 == 0xd800;
                low |= u < 0x800;
            }
            if !surr {
                if !low {
                    let mut wide = [0u8; LANES * 3];
                    for (i, u) in units.into_iter().enumerate() {
                        let p = i * 3;
                        wide[p] = 0xe0 | (u >> 12) as u8;
                        wide[p + 1] = 0x80 | ((u >> 6) as u8 & 0x3f);
                        wide[p + 2] = 0x80 | (u as u8 & 0x3f);
                    }
                    scratch[pos..pos + LANES * 3].copy_from_slice(&wide);
                    pos += LANES * 3;
                } else {
                    for letter in units.map(Letter::new) {
                        let p = pos;
                        if let Some(dst) = scratch[p..].first_chunk_mut::<4>() {
                            *dst = letter.0.to_le_bytes();
                        }
                        pos = p + (letter.0 >> 24) as usize;
                    }
                }
                index += LANES;
                continue;
            }
        }
        let stop = pairs.len().min(index + LANES);
        while index < stop {
            let first = unit(pairs[index]);
            index += 1;
            if first & 0xf800 != 0xd800 {
                push_bmp_letter(&mut scratch, &mut pos, first);
                continue;
            }
            let second = unit(*pairs.get(index)?);
            if first >= 0xdc00 || second & 0xfc00 != 0xdc00 {
                return None;
            }
            index += 1;
            let scalar = 0x10000 + (u32::from(first - 0xd800) << 10) + u32::from(second - 0xdc00);
            scratch[pos..pos + 4].copy_from_slice(&[
                0xf0 | (scalar >> 18) as u8,
                0x80 | (scalar >> 12) as u8 & 0x3f,
                0x80 | (scalar >> 6) as u8 & 0x3f,
                0x80 | scalar as u8 & 0x3f,
            ]);
            pos += 4;
            if pos > BUF - 64 {
                flush_utf16(&mut out, &scratch, &mut pos, index, pairs.len());
            }
        }
    }
    if out.is_empty() {
        return Some(scratch[..pos].to_vec());
    }
    if pos > 0 {
        out.extend_from_slice(&scratch[..pos]);
    }
    Some(out)
}

#[inline(always)]
fn push_bmp_letter(scratch: &mut [u8], pos: &mut usize, unit: u16) {
    let letter = Letter::new(unit);
    let p = *pos;
    if let Some(dst) = scratch[p..].first_chunk_mut::<4>() {
        *dst = letter.0.to_le_bytes();
    }
    *pos = p + (letter.0 >> 24) as usize;
}

#[inline(always)]
fn flush_utf16(out: &mut Vec<u8>, scratch: &[u8], pos: &mut usize, index: usize, total: usize) {
    if out.is_empty() && index > 0 {
        let estimate = (total as u128 * (*pos as u128) / (index as u128)) as usize;
        let cap = estimate.clamp(total, total.saturating_mul(3));
        out.reserve_exact(cap.max(*pos));
    }
    out.extend_from_slice(&scratch[..*pos]);
    *pos = 0;
}

#[derive(Clone, Copy)]
pub(crate) struct Letter(pub(crate) u32);

impl Letter {
    pub(crate) const UNKNOWN: Self = Self::new(UNKNOWN);

    pub(crate) const fn new(unit: u16) -> Self {
        let unit = unit as u32;
        let last = 0x80 | unit & 0x3f;
        let two = 2 << 24 | 0xc0 | unit >> 6 | last << 8;
        let three = 3 << 24 | 0xe0 | unit >> 12 | (0x80 | unit >> 6 & 0x3f) << 8 | last << 16;
        Self(if unit < 0x80 {
            1 << 24 | unit
        } else if unit < 0x800 {
            two
        } else {
            three
        })
    }
}

#[inline(always)]
pub(crate) fn ascii_prefix(bytes: &[u8]) -> usize {
    const MASK: u128 = 0x8080_8080_8080_8080_8080_8080_8080_8080;
    let (chunks, tail) = bytes.as_chunks::<16>();
    for (index, chunk) in chunks.iter().enumerate() {
        let word = u128::from_le_bytes(*chunk) & MASK;
        if word != 0 {
            return index * 16 + (word.trailing_zeros() as usize / 8);
        }
    }
    let base = chunks.len() * 16;
    base + tail.iter().position(|&b| b >= 0x80).unwrap_or(tail.len())
}

#[derive(Clone, Copy)]
pub struct CodePage(Page);

#[derive(Clone, Copy)]
enum Page {
    Utf8,
    Narrow(&'static NarrowPage),
    Wide(&'static WidePage),
}

pub(crate) struct NarrowPage {
    pub(crate) utf8: [Letter; 256],
    pub(crate) utf16: [u16; 256],
}

pub(crate) struct WidePage {
    leads: [bool; 256],
    single_utf8: [Letter; 256],
    pairs: [u16; LEADS * TRAILS],
}

#[inline(always)]
fn narrow_by_number(number: i64) -> &'static NarrowPage {
    match number {
        1252 => &NARROW[0].1,
        1250 => &NARROW[1].1,
        1251 => &NARROW[2].1,
        1253 => &NARROW[3].1,
        1254 => &NARROW[4].1,
        1255 => &NARROW[5].1,
        1256 => &NARROW[6].1,
        1257 => &NARROW[7].1,
        1258 => &NARROW[8].1,
        874 => &NARROW[9].1,
        437 => &NARROW[10].1,
        850 => &NARROW[11].1,
        852 => &NARROW[12].1,
        866 => &NARROW[13].1,
        10000 => &NARROW[14].1,
        10007 => &NARROW[15].1,
        _ => &NARROW[0].1,
    }
}

pub(crate) fn narrow_page(number: i64) -> &'static NarrowPage {
    narrow_by_number(number)
}

impl CodePage {
    pub fn new(number: i64) -> Self {
        Self(match number {
            65001 => Page::Utf8,
            932 => Page::Wide(&PAGE_932),
            936 => Page::Wide(&PAGE_936),
            949 => Page::Wide(&PAGE_949),
            950 => Page::Wide(&PAGE_950),
            _ => Page::Narrow(narrow_by_number(number)),
        })
    }

    pub fn for_charset(charset: i64) -> Option<i64> {
        Some(match charset {
            0 => 1252,
            77 => 10000,
            128 => 932,
            129 => 949,
            134 => 936,
            136 => 950,
            161 => 1253,
            162 => 1254,
            163 => 1258,
            177 | 181 => 1255,
            178..=180 => 1256,
            186 => 1257,
            204 => 1251,
            222 => 874,
            238 => 1250,
            254 => 437,
            _ => return None,
        })
    }

    pub fn is_wide(self) -> bool {
        !matches!(self.0, Page::Narrow(_))
    }

    pub fn single_byte_units(self) -> Option<&'static [u16; 256]> {
        match self.0 {
            Page::Narrow(page) => Some(&page.utf16),
            _ => None,
        }
    }

    pub fn opens_pair(self, byte: u8) -> bool {
        match self.0 {
            Page::Wide(page) => page.leads[usize::from(byte)],
            _ => false,
        }
    }

    pub fn decode(self, bytes: &[u8], text: &mut Vec<u8>) {
        match self.0 {
            Page::Utf8 => text.extend_from_slice(String::from_utf8_lossy(bytes).as_bytes()),
            Page::Narrow(page) => decode_narrow(page, bytes, text),
            Page::Wide(page) => decode_wide(page, bytes, text),
        }
    }
}

fn decode_narrow(page: &NarrowPage, mut rest: &[u8], text: &mut Vec<u8>) {
    text.reserve(rest.len());
    let mut scratch = [0u8; 256];
    while !rest.is_empty() {
        if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
            let ascii = ascii_prefix(rest);
            text.extend_from_slice(&rest[..ascii]);
            rest = &rest[ascii..];
            if rest.is_empty() {
                break;
            }
        }
        let mut pos = 0;
        while pos <= 224 && !rest.is_empty() {
            if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
                break;
            }
            let step = rest.len().min(8);
            for &byte in &rest[..step] {
                let letter = page.utf8[usize::from(byte)];
                *scratch[pos..].first_chunk_mut::<4>().unwrap() = letter.0.to_le_bytes();
                pos += (letter.0 >> 24) as usize;
            }
            rest = &rest[step..];
        }
        text.extend_from_slice(&scratch[..pos]);
    }
}

fn decode_wide(page: &WidePage, mut rest: &[u8], text: &mut Vec<u8>) {
    text.reserve(rest.len());
    let mut scratch = [0u8; 256];
    while !rest.is_empty() {
        if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
            let ascii = ascii_prefix(rest);
            text.extend_from_slice(&rest[..ascii]);
            rest = &rest[ascii..];
            if rest.is_empty() {
                break;
            }
        }
        let mut pos = 0;
        while pos <= 240
            && let [first, after @ ..] = rest
        {
            if *first < 0x80 && rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
                break;
            }
            rest = after;
            let letter = match after {
                [second, after_pair @ ..] if page.leads[usize::from(*first)] => {
                    rest = after_pair;
                    Letter::new(page.pair(*first, *second))
                }
                _ => page.single_utf8[usize::from(*first)],
            };
            *scratch[pos..].first_chunk_mut::<4>().unwrap() = letter.0.to_le_bytes();
            pos += (letter.0 >> 24) as usize;
        }
        text.extend_from_slice(&scratch[..pos]);
    }
}

impl WidePage {
    #[inline(always)]
    pub(crate) fn pair(&self, lead: u8, trail: u8) -> u16 {
        if !(0x40..0xff).contains(&trail) {
            return UNKNOWN;
        }
        self.pairs[usize::from(lead - 0x81) * TRAILS + usize::from(trail - 0x40)]
    }

    #[inline(always)]
    pub(crate) fn pair_char(&self, lead: u8, trail: u8) -> Option<char> {
        let unit = self.pair(lead, trail);
        (unit != UNKNOWN).then(|| char::from_u32(u32::from(unit))).flatten()
    }
}

const fn scalar(text: &[u8], index: usize) -> (u16, usize) {
    let first = text[index];
    if first < 0x80 {
        return (first as u16, index + 1);
    }
    let second = (text[index + 1] & 0x3f) as u16;
    if first < 0xe0 {
        return ((first as u16 & 0x1f) << 6 | second, index + 2);
    }
    ((first as u16 & 0x0f) << 12 | second << 6 | (text[index + 2] & 0x3f) as u16, index + 3)
}

const fn narrow(text: &str) -> NarrowPage {
    let mut page = NarrowPage { utf8: [Letter::UNKNOWN; 256], utf16: [UNKNOWN; 256] };
    let mut place = 0;
    while place < 0x80 {
        page.utf16[place] = place as u16;
        place += 1;
    }
    let mut index = 0;
    while index < text.len() {
        (page.utf16[place], index) = scalar(text.as_bytes(), index);
        place += 1;
    }
    place = 0;
    while place < page.utf16.len() {
        page.utf8[place] = Letter::new(page.utf16[place]);
        place += 1;
    }
    page
}

const fn find_single(singles: &[(u8, u8, u16)], byte: u8) -> Option<u16> {
    let mut i = 0;
    while i < singles.len() {
        let s = singles[i];
        if byte >= s.0 && byte <= s.1 {
            return Some(s.2 + (byte - s.0) as u16);
        }
        i += 1;
    }
    None
}

const fn wide(singles: &'static [(u8, u8, u16)], text: &str) -> WidePage {
    let mut pairs = [UNKNOWN; LEADS * TRAILS];
    let (mut index, mut row, mut place) = (0, 0, 0);
    while index < text.len() {
        let unit;
        (unit, index) = scalar(text.as_bytes(), index);
        if unit == 0x0a {
            row += TRAILS;
            place = row;
        } else {
            pairs[place] = unit;
            place += 1;
        }
    }
    let mut leads = [false; 256];
    let mut single_utf8 = [Letter::UNKNOWN; 256];
    let mut b = 0usize;
    while b < 256 {
        let byte = b as u8;
        if byte < 0x80 {
            single_utf8[b] = Letter::new(byte as u16);
        } else if let Some(unit) = find_single(singles, byte) {
            single_utf8[b] = Letter::new(unit);
        } else if byte >= 0x81 && byte < 0xff {
            leads[b] = true;
        }
        b += 1;
    }
    WidePage { leads, single_utf8, pairs }
}

const HALF_WIDTH: (u8, u8, u16) = (0xa1, 0xdf, 0xff61);
const NEVER_OPENS: (u8, u8, u16) = (0xa0, 0xa0, UNKNOWN);

pub(crate) static PAGE_932: WidePage = wide(
    if cfg!(windows) { &[HALF_WIDTH, NEVER_OPENS, (0x80, 0x80, 0x80)] } else { &[HALF_WIDTH, NEVER_OPENS] },
    include_str!("tables/932.txt"),
);
pub(crate) static PAGE_936: WidePage = wide(
    if cfg!(windows) { &[(0x80, 0x80, 0x20ac)] } else { &[(0x80, 0x80, 0x20ac), (0xff, 0xff, 0xf8f5)] },
    include_str!("tables/936.txt"),
);
pub(crate) static PAGE_949: WidePage = wide(
    if cfg!(windows) { &[(0x80, 0x80, 0x80)] } else { &[(0x80, 0x80, 0x80), (0xff, 0xff, 0xf8f7)] },
    include_str!("tables/949.txt"),
);
pub(crate) static PAGE_950: WidePage = wide(
    if cfg!(windows) { &[(0x80, 0x80, 0x80)] } else { &[(0x80, 0x80, 0x80), (0xff, 0xff, 0xf8f8)] },
    include_str!("tables/950.txt"),
);

static NARROW: [(i64, NarrowPage); 16] = [
    (
        1252,
        narrow(
            "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8d}Ž\u{8f}\u{90}‘’“”•–—˜™š›œ\u{9d}žŸ\u{a0}¡¢£¤¥¦§¨©ª«¬\u{ad}®¯°±²³´µ¶·¸¹º»¼½¾¿ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ",
        ),
    ),
    (
        1250,
        narrow(
            "€\u{81}‚\u{83}„…†‡\u{88}‰Š‹ŚŤŽŹ\u{90}‘’“”•–—\u{98}™š›śťžź\u{a0}ˇ˘Ł¤Ą¦§¨©Ş«¬\u{ad}®Ż°±˛ł´µ¶·¸ąş»Ľ˝ľżŔÁÂĂÄĹĆÇČÉĘËĚÍÎĎĐŃŇÓÔŐÖ×ŘŮÚŰÜÝŢßŕáâăäĺćçčéęëěíîďđńňóôőö÷řůúűüýţ˙",
        ),
    ),
    (
        1251,
        narrow(
            "ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u{98}™љ›њќћџ\u{a0}ЎўЈ¤Ґ¦§Ё©Є«¬\u{ad}®Ї°±Ііґµ¶·ё№є»јЅѕїАБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя",
        ),
    ),
    (
        1253,
        narrow(
            "€\u{81}‚ƒ„…†‡\u{88}‰\u{8a}‹\u{8c}\u{8d}\u{8e}\u{8f}\u{90}‘’“”•–—\u{98}™\u{9a}›\u{9c}\u{9d}\u{9e}\u{9f}\u{a0}΅Ά£¤¥¦§¨©\u{fffd}«¬\u{ad}®―°±²³΄µ¶·ΈΉΊ»Ό½ΎΏΐΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡ\u{fffd}ΣΤΥΦΧΨΩΪΫάέήίΰαβγδεζηθικλμνξοπρςστυφχψωϊϋόύώ\u{fffd}",
        ),
    ),
    (
        1254,
        narrow(
            "€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8d}\u{8e}\u{8f}\u{90}‘’“”•–—˜™š›œ\u{9d}\u{9e}Ÿ\u{a0}¡¢£¤¥¦§¨©ª«¬\u{ad}®¯°±²³´µ¶·¸¹º»¼½¾¿ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏĞÑÒÓÔÕÖ×ØÙÚÛÜİŞßàáâãäåæçèéêëìíîïğñòóôõö÷øùúûüışÿ",
        ),
    ),
    (
        1255,
        narrow(
            "€\u{81}‚ƒ„…†‡ˆ‰\u{8a}‹\u{8c}\u{8d}\u{8e}\u{8f}\u{90}‘’“”•–—˜™\u{9a}›\u{9c}\u{9d}\u{9e}\u{9f}\u{a0}¡¢£₪¥¦§¨©×«¬\u{ad}®¯°±²³´µ¶·¸¹÷»¼½¾¿\u{5b0}\u{5b1}\u{5b2}\u{5b3}\u{5b4}\u{5b5}\u{5b6}\u{5b7}\u{5b8}\u{5b9}\u{fffd}\u{5bb}\u{5bc}\u{5bd}\u{5be}\u{5bf}\u{5c0}\u{5c1}\u{5c2}\u{5c3}\u{5f0}\u{5f1}\u{5f2}\u{5f3}\u{5f4}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{5d0}\u{5d1}\u{5d2}\u{5d3}\u{5d4}\u{5d5}\u{5d6}\u{5d7}\u{5d8}\u{5d9}\u{5da}\u{5db}\u{5dc}\u{5dd}\u{5de}\u{5df}\u{5e0}\u{5e1}\u{5e2}\u{5e3}\u{5e4}\u{5e5}\u{5e6}\u{5e7}\u{5e8}\u{5e9}\u{5ea}\u{fffd}\u{fffd}\u{200e}\u{200f}\u{fffd}",
        ),
    ),
    (
        1256,
        narrow(
            "€\u{67e}‚ƒ„…†‡ˆ‰\u{679}‹Œ\u{686}\u{698}\u{688}\u{6af}‘’“”•–—\u{6a9}™\u{691}›œ\u{200c}\u{200d}\u{6ba}\u{a0}\u{60c}¢£¤¥¦§¨©\u{6be}«¬\u{ad}®¯°±²³´µ¶·¸¹\u{61b}»¼½¾\u{61f}\u{6c1}\u{621}\u{622}\u{623}\u{624}\u{625}\u{626}\u{627}\u{628}\u{629}\u{62a}\u{62b}\u{62c}\u{62d}\u{62e}\u{62f}\u{630}\u{631}\u{632}\u{633}\u{634}\u{635}\u{636}×\u{637}\u{638}\u{639}\u{63a}\u{640}\u{641}\u{642}\u{643}à\u{644}â\u{645}\u{646}\u{647}\u{648}çèéêë\u{649}\u{64a}îï\u{64b}\u{64c}\u{64d}\u{64e}ô\u{64f}\u{650}÷\u{651}ù\u{652}ûü\u{200e}\u{200f}\u{6d2}",
        ),
    ),
    (
        1257,
        narrow(
            "€\u{81}‚\u{83}„…†‡\u{88}‰\u{8a}‹\u{8c}¨ˇ¸\u{90}‘’“”•–—\u{98}™\u{9a}›\u{9c}¯˛\u{9f}\u{a0}\u{fffd}¢£¤\u{fffd}¦§Ø©Ŗ«¬\u{ad}®Æ°±²³´µ¶·ø¹ŗ»¼½¾æĄĮĀĆÄÅĘĒČÉŹĖĢĶĪĻŠŃŅÓŌÕÖ×ŲŁŚŪÜŻŽßąįāćäåęēčéźėģķīļšńņóōõö÷ųłśūüżž˙",
        ),
    ),
    (
        1258,
        narrow(
            "€\u{81}‚ƒ„…†‡ˆ‰\u{8a}‹Œ\u{8d}\u{8e}\u{8f}\u{90}‘’“”•–—˜™\u{9a}›œ\u{9d}\u{9e}Ÿ\u{a0}¡¢£¤¥¦§¨©ª«¬\u{ad}®¯°±²³´µ¶·¸¹º»¼½¾¿ÀÁÂĂÄÅÆÇÈÉÊË\u{300}ÍÎÏĐÑ\u{309}ÓÔƠÖ×ØÙÚÛÜƯ\u{303}ßàáâăäåæçèéêë\u{301}íîïđñ\u{323}óôơö÷øùúûüư₫ÿ",
        ),
    ),
    (
        874,
        narrow(
            "€\u{81}\u{82}\u{83}\u{84}…\u{86}\u{87}\u{88}\u{89}\u{8a}\u{8b}\u{8c}\u{8d}\u{8e}\u{8f}\u{90}‘’“”•–—\u{98}\u{99}\u{9a}\u{9b}\u{9c}\u{9d}\u{9e}\u{9f}\u{a0}\u{e01}\u{e02}\u{e03}\u{e04}\u{e05}\u{e06}\u{e07}\u{e08}\u{e09}\u{e0a}\u{e0b}\u{e0c}\u{e0d}\u{e0e}\u{e0f}\u{e10}\u{e11}\u{e12}\u{e13}\u{e14}\u{e15}\u{e16}\u{e17}\u{e18}\u{e19}\u{e1a}\u{e1b}\u{e1c}\u{e1d}\u{e1e}\u{e1f}\u{e20}\u{e21}\u{e22}\u{e23}\u{e24}\u{e25}\u{e26}\u{e27}\u{e28}\u{e29}\u{e2a}\u{e2b}\u{e2c}\u{e2d}\u{e2e}\u{e2f}\u{e30}\u{e31}\u{e32}\u{e33}\u{e34}\u{e35}\u{e36}\u{e37}\u{e38}\u{e39}\u{e3a}\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{e3f}\u{e40}\u{e41}\u{e42}\u{e43}\u{e44}\u{e45}\u{e46}\u{e47}\u{e48}\u{e49}\u{e4a}\u{e4b}\u{e4c}\u{e4d}\u{e4e}\u{e4f}\u{e50}\u{e51}\u{e52}\u{e53}\u{e54}\u{e55}\u{e56}\u{e57}\u{e58}\u{e59}\u{e5a}\u{e5b}\u{fffd}\u{fffd}\u{fffd}\u{fffd}",
        ),
    ),
    (
        437,
        narrow(
            "ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒáíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■\u{a0}",
        ),
    ),
    (
        850,
        narrow(
            "ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜø£Ø×ƒáíóúñÑªº¿®¬½¼¡«»░▒▓│┤ÁÂÀ©╣║╗╝¢¥┐└┴┬├─┼ãÃ╚╔╩╦╠═╬¤ðÐÊËÈıÍÎÏ┘┌█▄¦Ì▀ÓßÔÒõÕµþÞÚÛÙýÝ¯´\u{ad}±‗¾¶§÷¸°¨·¹³²■\u{a0}",
        ),
    ),
    (
        852,
        narrow(
            "ÇüéâäůćçłëŐőîŹÄĆÉĹĺôöĽľŚśÖÜŤťŁ×čáíóúĄąŽžĘę¬źČş«»░▒▓│┤ÁÂĚŞ╣║╗╝Żż┐└┴┬├─┼Ăă╚╔╩╦╠═╬¤đĐĎËďŇÍÎě┘┌█▄ŢŮ▀ÓßÔŃńňŠšŔÚŕŰýÝţ´\u{ad}˝˛ˇ˘§÷¸°¨˙űŘř■\u{a0}",
        ),
    ),
    (
        866,
        narrow(
            "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмноп░▒▓│┤╡╢╖╕╣║╗╝╜╛┐└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀рстуфхцчшщъыьэюяЁёЄєЇїЎў°∙·√№¤■\u{a0}",
        ),
    ),
    (
        10000,
        narrow(
            "ÄÅÇÉÑÖÜáàâäãåçéèêëíìîïñóòôöõúùûü†°¢£§•¶ß®©™´¨≠ÆØ∞±≤≥¥µ∂∑∏π∫ªºΩæø¿¡¬√ƒ≈∆«»…\u{a0}ÀÃÕŒœ–—“”‘’÷◊ÿŸ⁄€‹›ﬁﬂ‡·‚„‰ÂÊÁËÈÍÎÏÌÓÔÒÚÛÙıˆ˜¯˘˙˚¸˝˛ˇ",
        ),
    ),
    (
        10007,
        narrow(
            "АБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ†°Ґ£§•¶І®©™Ђђ≠Ѓѓ∞±≤≥іµґЈЄєЇїЉљЊњјЅ¬√ƒ≈∆«»…\u{a0}ЋћЌќѕ–—“”‘’÷„ЎўЏџ№Ёёяабвгдежзийклмнопрстуфхцчшщъыьэю€",
        ),
    ),
];
