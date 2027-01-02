use crate::encoding::{Letter, PAGE_932, PAGE_936, PAGE_949, PAGE_950, ascii_prefix, narrow_page};
use std::ops::RangeInclusive;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Charset {
    Iso8859_1,
    Iso8859_2,
    Iso8859_3,
    Iso8859_4,
    Iso8859_5,
    Iso8859_6,
    Iso8859_7,
    Iso8859_8,
    Iso8859_9,
    Iso8859_10,
    Iso8859_13,
    Iso8859_14,
    Iso8859_15,
    Iso8859_16,
    Windows1250,
    Windows1251,
    Windows1252,
    Windows1253,
    Windows1254,
    Windows1255,
    Windows1256,
    Windows1257,
    Windows1258,
    Windows874,
    Koi8R,
    Koi8U,
    MacRoman,
    ShiftJis,
    EucJp,
    Gb18030,
    Big5,
    EucKr,
}

impl Charset {
    pub fn decode(self, bytes: &[u8]) -> Option<String> {
        let prefix = ascii_prefix(bytes);
        if prefix == bytes.len() {
            return String::from_utf8(bytes.to_vec()).ok();
        }
        match self {
            Self::Iso8859_1 => narrow_packed(&ISO_8859_1_LETTERS, bytes, prefix),
            Self::Iso8859_2 => narrow_packed(&ISO_8859_2_LETTERS, bytes, prefix),
            Self::Iso8859_3 => narrow_packed(&ISO_8859_3_LETTERS, bytes, prefix),
            Self::Iso8859_4 => narrow_packed(&ISO_8859_4_LETTERS, bytes, prefix),
            Self::Iso8859_5 => narrow_packed(&ISO_8859_5_LETTERS, bytes, prefix),
            Self::Iso8859_6 => narrow_packed(&ISO_8859_6_LETTERS, bytes, prefix),
            Self::Iso8859_7 => narrow_packed(&ISO_8859_7_LETTERS, bytes, prefix),
            Self::Iso8859_8 => narrow_packed(&ISO_8859_8_LETTERS, bytes, prefix),
            Self::Iso8859_9 => narrow_packed(&ISO_8859_9_LETTERS, bytes, prefix),
            Self::Iso8859_10 => narrow_packed(&ISO_8859_10_LETTERS, bytes, prefix),
            Self::Iso8859_13 => narrow_packed(&ISO_8859_13_LETTERS, bytes, prefix),
            Self::Iso8859_14 => narrow_packed(&ISO_8859_14_LETTERS, bytes, prefix),
            Self::Iso8859_15 => narrow_packed(&ISO_8859_15_LETTERS, bytes, prefix),
            Self::Iso8859_16 => narrow_packed(&ISO_8859_16_LETTERS, bytes, prefix),
            Self::Windows1250 => page_checked::<false>(1250, bytes, prefix),
            Self::Windows1251 => page_checked::<false>(1251, bytes, prefix),
            Self::Windows1252 => page_checked::<true>(1252, bytes, prefix),
            Self::Windows1253 => narrow_packed(&WINDOWS_1253_LETTERS, bytes, prefix),
            Self::Windows1254 => page_checked::<false>(1254, bytes, prefix),
            Self::Windows1255 => page_checked::<false>(1255, bytes, prefix),
            Self::Windows1256 => page_checked::<false>(1256, bytes, prefix),
            Self::Windows1257 => page_checked::<false>(1257, bytes, prefix),
            Self::Windows1258 => page_checked::<false>(1258, bytes, prefix),
            Self::Windows874 => page_checked::<false>(874, bytes, prefix),
            Self::Koi8R => narrow_packed(&KOI8_R_LETTERS, bytes, prefix),
            Self::Koi8U => narrow_packed(&KOI8_U_LETTERS, bytes, prefix),
            Self::MacRoman => page_checked::<false>(10000, bytes, prefix),
            Self::ShiftJis => wide(bytes, prefix, next_in_shift_jis),
            Self::EucJp => wide(bytes, prefix, next_in_euc_jp),
            Self::Gb18030 => wide(bytes, prefix, next_in_gb_18030),
            Self::Big5 => wide(bytes, prefix, next_in_big5),
            Self::EucKr => wide(bytes, prefix, next_in_euc_kr),
        }
    }
}

fn page_checked<const FORBID_1252: bool>(number: i64, bytes: &[u8], prefix: usize) -> Option<String> {
    let page = narrow_page(number);
    let mut out = Vec::with_capacity(bytes.len() + (bytes.len() - prefix));
    if prefix > 0 {
        out.extend_from_slice(&bytes[..prefix]);
    }
    let mut rest = &bytes[prefix..];
    let mut scratch = [0u8; 256];
    while !rest.is_empty() {
        if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
            let ascii = ascii_prefix(rest);
            out.extend_from_slice(&rest[..ascii]);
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
                if FORBID_1252 && matches!(byte, 0x81 | 0x8D | 0x8F | 0x90 | 0x9D) {
                    return None;
                }
                let letter = page.utf8[usize::from(byte)];
                if letter.0 == Letter::UNKNOWN.0 {
                    return None;
                }
                *scratch[pos..].first_chunk_mut::<4>().unwrap() = letter.0.to_le_bytes();
                pos += (letter.0 >> 24) as usize;
            }
            rest = &rest[step..];
        }
        out.extend_from_slice(&scratch[..pos]);
    }
    String::from_utf8(out).ok()
}

const fn next_scalar(bytes: &[u8], at: usize) -> (u32, usize) {
    let first = bytes[at];
    if first < 0x80 {
        return (first as u32, at + 1);
    }
    let second = (bytes[at + 1] & 0x3F) as u32;
    if first < 0xE0 {
        return ((((first & 0x1F) as u32) << 6) | second, at + 2);
    }
    let third = (bytes[at + 2] & 0x3F) as u32;
    ((((first & 0x0F) as u32) << 12) | (second << 6) | third, at + 3)
}

const fn narrow_letters(table: &str) -> [u32; 256] {
    let bytes = table.as_bytes();
    let mut entries = [0u32; 256];
    let mut at = 0;
    let mut count = 0;
    while at < bytes.len() {
        let (_, next) = next_scalar(bytes, at);
        at = next;
        count += 1;
    }
    let start = entries.len() - count;
    let mut index = 0;
    while index < start {
        entries[index] = Letter::new(index as u16).0;
        index += 1;
    }
    at = 0;
    while index < entries.len() {
        let (code, next) = next_scalar(bytes, at);
        entries[index] = if code == 0xFFFD || code > 0xFFFF { 0 } else { Letter::new(code as u16).0 };
        at = next;
        index += 1;
    }
    entries
}

static ISO_8859_1_LETTERS: [u32; 256] = narrow_letters("");
static ISO_8859_2_LETTERS: [u32; 256] = narrow_letters(ISO_8859_2);
static ISO_8859_3_LETTERS: [u32; 256] = narrow_letters(ISO_8859_3);
static ISO_8859_4_LETTERS: [u32; 256] = narrow_letters(ISO_8859_4);
static ISO_8859_5_LETTERS: [u32; 256] = narrow_letters(ISO_8859_5);
static ISO_8859_6_LETTERS: [u32; 256] = narrow_letters(ISO_8859_6);
static ISO_8859_7_LETTERS: [u32; 256] = narrow_letters(ISO_8859_7);
static ISO_8859_8_LETTERS: [u32; 256] = narrow_letters(ISO_8859_8);
static ISO_8859_9_LETTERS: [u32; 256] = narrow_letters(ISO_8859_9);
static ISO_8859_10_LETTERS: [u32; 256] = narrow_letters(ISO_8859_10);
static ISO_8859_13_LETTERS: [u32; 256] = narrow_letters(ISO_8859_13);
static ISO_8859_14_LETTERS: [u32; 256] = narrow_letters(ISO_8859_14);
static ISO_8859_15_LETTERS: [u32; 256] = narrow_letters(ISO_8859_15);
static ISO_8859_16_LETTERS: [u32; 256] = narrow_letters(ISO_8859_16);
static WINDOWS_1253_LETTERS: [u32; 256] = narrow_letters(WINDOWS_1253);
static KOI8_R_LETTERS: [u32; 256] = narrow_letters(KOI8_R);
static KOI8_U_LETTERS: [u32; 256] = narrow_letters(KOI8_U);

fn narrow_packed(table: &[u32; 256], bytes: &[u8], prefix: usize) -> Option<String> {
    let mut out = Vec::with_capacity(bytes.len() + (bytes.len() - prefix));
    if prefix > 0 {
        out.extend_from_slice(&bytes[..prefix]);
    }
    let mut rest = &bytes[prefix..];
    let mut scratch = [0u8; 256];
    while !rest.is_empty() {
        if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
            let ascii = ascii_prefix(rest);
            out.extend_from_slice(&rest[..ascii]);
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
                let packed = table[usize::from(byte)];
                if packed == 0 {
                    return None;
                }
                *scratch[pos..].first_chunk_mut::<4>().unwrap() = packed.to_le_bytes();
                pos += (packed >> 24) as usize;
            }
            rest = &rest[step..];
        }
        out.extend_from_slice(&scratch[..pos]);
    }
    String::from_utf8(out).ok()
}

fn wide(bytes: &[u8], prefix: usize, next: impl Fn(&[u8]) -> Option<(char, usize)>) -> Option<String> {
    let mut out = Vec::with_capacity(bytes.len() + (bytes.len() - prefix) / 2);
    if prefix > 0 {
        out.extend_from_slice(&bytes[..prefix]);
    }
    let mut rest = &bytes[prefix..];
    let mut scratch = [0u8; 256];
    while !rest.is_empty() {
        if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
            let ascii = ascii_prefix(rest);
            out.extend_from_slice(&rest[..ascii]);
            rest = &rest[ascii..];
            if rest.is_empty() {
                break;
            }
        }
        let mut pos = 0;
        while pos <= 240 && !rest.is_empty() {
            if rest[0] < 0x80 {
                if rest.first_chunk::<8>().is_some_and(|chunk| chunk.is_ascii()) {
                    break;
                }
                scratch[pos] = rest[0];
                pos += 1;
                rest = &rest[1..];
                continue;
            }
            let (character, size) = next(rest)?;
            pos += character.encode_utf8(&mut scratch[pos..]).len();
            rest = &rest[size..];
        }
        out.extend_from_slice(&scratch[..pos]);
    }
    String::from_utf8(out).ok()
}

#[inline(always)]
fn next_in_shift_jis(bytes: &[u8]) -> Option<(char, usize)> {
    match *bytes {
        [byte @ ..=0x7F, ..] => Some((byte.into(), 1)),
        [byte @ 0xA1..=0xDF, ..] => Some((char::from_u32(0xFF61 + u32::from(byte - 0xA1))?, 1)),
        [lead @ (0x81..=0x9F | 0xE0..=0xFE), trail, ..] => Some((PAGE_932.pair_char(lead, trail)?, 2)),
        _ => None,
    }
}

#[inline(always)]
fn next_in_euc_jp(bytes: &[u8]) -> Option<(char, usize)> {
    match *bytes {
        [byte @ ..=0x7F, ..] => Some((byte.into(), 1)),
        [0x8E, byte @ 0xA1..=0xDF, ..] => Some((char::from_u32(0xFF61 + u32::from(byte - 0xA1))?, 2)),
        [lead @ 0xA1..=0xFE, trail @ 0xA1..=0xFE, ..] => {
            let (row, cell) = (lead - 0xA1, trail - 0xA1);
            let first = if row < 62 { 0x81 } else { 0xC1 };
            let start = match cell {
                _ if row % 2 == 1 => 0x9F,
                0..63 => 0x40,
                _ => 0x41,
            };
            Some((PAGE_932.pair_char(first + row / 2, start + cell)?, 2))
        }
        _ => None,
    }
}

#[inline(always)]
fn next_in_big5(bytes: &[u8]) -> Option<(char, usize)> {
    match *bytes {
        [byte @ ..=0x80, ..] => Some((byte.into(), 1)),
        [0xFF, ..] => Some(('\u{F8F8}', 1)),
        [lead, trail, ..] => Some((PAGE_950.pair_char(lead, trail)?, 2)),
        _ => None,
    }
}

#[inline(always)]
fn next_in_gb_18030(bytes: &[u8]) -> Option<(char, usize)> {
    match *bytes {
        [byte @ ..0x80, ..] => Some((byte.into(), 1)),
        [0x80, ..] => Some(('€', 1)),
        [first, second @ b'0'..=b'9', third, fourth, ..] => Some((long_code([first, second, third, fourth])?, 4)),
        [lead @ 0x81..=0xFE, trail, ..] => Some((newer(PAGE_936.pair_char(lead, trail)?)?, 2)),
        _ => None,
    }
}

#[inline(always)]
fn next_in_euc_kr(bytes: &[u8]) -> Option<(char, usize)> {
    match *bytes {
        [byte @ (..=0x8D | 0x90..=0x9F), ..] => Some((byte.into(), 1)),
        [0xA2, 0xE6 | 0xE7, ..] => None,
        [lead @ 0xA1..=0xFE, trail @ 0xA1..=0xFE, ..] => Some((PAGE_949.pair_char(lead, trail)?, 2)),
        _ => None,
    }
}

#[inline(always)]
fn newer(character: char) -> Option<char> {
    if !('\u{E000}'..='\u{F8FF}').contains(&character) {
        return Some(character);
    }
    let value = u32::from(character);
    let idx = NEWER_LETTERS.partition_point(|run| run.0 <= value);
    if let Some(&run) = idx.checked_sub(1).and_then(|i| NEWER_LETTERS.get(i))
        && value < run.0 + run.1
    {
        return char::from_u32(run.2 + value - run.0);
    }
    Some(character)
}

fn place(byte: u8, range: &RangeInclusive<u8>) -> Option<usize> {
    range.contains(&byte).then(|| usize::from(byte - range.start()))
}

fn long_code(code: [u8; 4]) -> Option<char> {
    let [first, second, third, fourth] = code;
    let digits =
        [(first, 0x81..=0xFE, 126), (second, b'0'..=b'9', 10), (third, 0x81..=0xFE, 126), (fourth, b'0'..=b'9', 10)];
    let index =
        digits.iter().try_fold(0, |index, (byte, range, count)| Some(index * count + place(*byte, range)?))? as u32;
    if let Some(index) = index.checked_sub(FIRST_AFTER_THE_BASIC_PLANE) {
        return char::from_u32(0x10000 + index);
    }
    let ranges = RANGES.as_chunks::<2>().0;
    let &[start, value] = ranges[..ranges.partition_point(|range| u32::from(range[0]) <= index)].last()?;
    char::from_u32(u32::from(value) + index - u32::from(start)).filter(|&character| character <= '\u{FFFF}')
}

const ISO_8859_2: &str =
    "\u{A0}Ą˘Ł¤ĽŚ§¨ŠŞŤŹ\u{AD}ŽŻ°ą˛ł´ľśˇ¸šşťź˝žżŔÁÂĂÄĹĆÇČÉĘËĚÍÎĎĐŃŇÓÔŐÖ×ŘŮÚŰÜÝŢßŕáâăäĺćçčéęëěíîďđńňóôőö÷řůúűüýţ˙";
const ISO_8859_5: &str =
    "\u{A0}ЁЂЃЄЅІЇЈЉЊЋЌ\u{AD}ЎЏАБВГДЕЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯабвгдежзийклмнопрстуфхцчшщъыьэюя№ёђѓєѕіїјљњћќ§ўџ";
const ISO_8859_7: &str =
    "\u{A0}‘’£€₯¦§¨©ͺ«¬\u{AD}�―°±²³΄΅Ά·ΈΉΊ»Ό½ΎΏΐΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡ�ΣΤΥΦΧΨΩΪΫάέήίΰαβγδεζηθικλμνξοπρςστυφχψωϊϋόύώ�";
const ISO_8859_9: &str =
    "\u{A0}¡¢£¤¥¦§¨©ª«¬\u{AD}®¯°±²³´µ¶·¸¹º»¼½¾¿ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏĞÑÒÓÔÕÖ×ØÙÚÛÜİŞßàáâãäåæçèéêëìíîïğñòóôõö÷øùúûüışÿ";
const ISO_8859_15: &str =
    "\u{A0}¡¢£€¥Š§š©ª«¬\u{AD}®¯°±²³Žµ¶·ž¹º»ŒœŸ¿ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖ×ØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõö÷øùúûüýþÿ";
const WINDOWS_1253: &str = "\
    €\u{81}‚ƒ„…†‡\u{88}‰\u{8A}‹\u{8C}\u{8D}\u{8E}\u{8F}\u{90}‘’“”•–—\u{98}™\u{9A}›\u{9C}\u{9D}\u{9E}\u{9F}\u{A0}΅Ά\
    £¤¥¦§¨©ª«¬\u{AD}®―°±²³΄µ¶·ΈΉΊ»Ό½ΎΏΐΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡ�ΣΤΥΦΧΨΩΪΫάέήίΰαβγδεζηθικλμνξοπρςστυφχψωϊϋόύώ�";
const KOI8_R: &str = "\
    ─│┌┐└┘├┤┬┴┼▀▄█▌▐░▒▓⌠■∙√≈≤≥\u{A0}⌡°²·÷═║╒ё╓╔╕╖╗╘╙╚╛╜╝╞╟╠╡Ё╢╣╤╥╦╧╨╩╪╫╬©юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХ\
    ИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ";
const KOI8_U: &str = "\
    ─│┌┐└┘├┤┬┴┼▀▄█▌▐░▒▓⌠■∙√≈≤≥\u{A0}⌡°²·÷═║╒ёє╔ії╗╘╙╚╛ґ╝╞╟╠╡ЁЄ╣ІЇ╦╧╨╩╪Ґ╬©юабцдефгхийклмнопярстужвьызшэщчъЮАБЦДЕФГХ\
    ИЙКЛМНОПЯРСТУЖВЬЫЗШЭЩЧЪ";
const NEWER_LETTERS: [(u32, u32, u32); 72] = [
    (0xE5E5, 1, 0x3000),
    (0xE76C, 1, 0x20AC),
    (0xE78D, 1, 0xFE10),
    (0xE78E, 1, 0xFE12),
    (0xE78F, 1, 0xFE11),
    (0xE790, 7, 0xFE13),
    (0xE7C7, 1, 0x1E3F),
    (0xE7C8, 1, 0x01F9),
    (0xE7E7, 1, 0x303E),
    (0xE7E8, 12, 0x2FF0),
    (0xE815, 1, 0x2E81),
    (0xE819, 1, 0x2E84),
    (0xE81A, 1, 0x3473),
    (0xE81B, 1, 0x3447),
    (0xE81C, 1, 0x2E88),
    (0xE81D, 1, 0x2E8B),
    (0xE81E, 1, 0x9FB4),
    (0xE81F, 1, 0x359E),
    (0xE820, 1, 0x361A),
    (0xE821, 1, 0x360E),
    (0xE822, 1, 0x2E8C),
    (0xE823, 1, 0x2E97),
    (0xE824, 1, 0x396E),
    (0xE825, 1, 0x3918),
    (0xE826, 1, 0x9FB5),
    (0xE827, 1, 0x39CF),
    (0xE828, 1, 0x39DF),
    (0xE829, 1, 0x3A73),
    (0xE82A, 1, 0x39D0),
    (0xE82B, 2, 0x9FB6),
    (0xE82D, 1, 0x3B4E),
    (0xE82E, 1, 0x3C6E),
    (0xE82F, 1, 0x3CE0),
    (0xE830, 1, 0x2EA7),
    (0xE832, 1, 0x9FB8),
    (0xE833, 1, 0x2EAA),
    (0xE834, 1, 0x4056),
    (0xE835, 1, 0x415F),
    (0xE836, 1, 0x2EAE),
    (0xE837, 1, 0x4337),
    (0xE838, 1, 0x2EB3),
    (0xE839, 2, 0x2EB6),
    (0xE83C, 1, 0x43B1),
    (0xE83D, 1, 0x43AC),
    (0xE83E, 1, 0x2EBB),
    (0xE83F, 1, 0x43DD),
    (0xE840, 1, 0x44D6),
    (0xE841, 1, 0x4661),
    (0xE842, 1, 0x464C),
    (0xE843, 1, 0x9FB9),
    (0xE844, 1, 0x4723),
    (0xE845, 1, 0x4729),
    (0xE846, 1, 0x477C),
    (0xE847, 1, 0x478D),
    (0xE848, 1, 0x2ECA),
    (0xE849, 1, 0x4947),
    (0xE84A, 1, 0x497A),
    (0xE84B, 1, 0x497D),
    (0xE84C, 2, 0x4982),
    (0xE84E, 2, 0x4985),
    (0xE850, 1, 0x499F),
    (0xE851, 1, 0x499B),
    (0xE852, 1, 0x49B7),
    (0xE853, 1, 0x49B6),
    (0xE854, 1, 0x9FBA),
    (0xE856, 1, 0x4CA3),
    (0xE857, 3, 0x4C9F),
    (0xE85A, 1, 0x4C77),
    (0xE85B, 1, 0x4CA2),
    (0xE85C, 7, 0x4D13),
    (0xE863, 1, 0x4DAE),
    (0xE864, 1, 0x9FBB),
];
const FIRST_AFTER_THE_BASIC_PLANE: u32 = 189_000;
const RANGES: &[u16] = &[
    0, 0x0080, 36, 0x00A5, 38, 0x00A9, 45, 0x00B2, 50, 0x00B8, 81, 0x00D8, 89, 0x00E2, 95, 0x00EB, 96, 0x00EE, 100,
    0x00F4, 103, 0x00F8, 104, 0x00FB, 105, 0x00FD, 109, 0x0102, 126, 0x0114, 133, 0x011C, 148, 0x012C, 172, 0x0145,
    175, 0x0149, 179, 0x014E, 208, 0x016C, 306, 0x01CF, 307, 0x01D1, 308, 0x01D3, 309, 0x01D5, 310, 0x01D7, 311,
    0x01D9, 312, 0x01DB, 313, 0x01DD, 341, 0x01FA, 428, 0x0252, 443, 0x0262, 544, 0x02C8, 545, 0x02CC, 558, 0x02DA,
    741, 0x03A2, 742, 0x03AA, 749, 0x03C2, 750, 0x03CA, 805, 0x0402, 819, 0x0450, 820, 0x0452, 7457, 0xE7C7, 7458,
    0x1E40, 7922, 0x2011, 7924, 0x2017, 7925, 0x201A, 7927, 0x201E, 7934, 0x2027, 7943, 0x2031, 7944, 0x2034, 7945,
    0x2036, 7950, 0x203C, 8062, 0x20AD, 8148, 0x2104, 8149, 0x2106, 8152, 0x210A, 8164, 0x2117, 8174, 0x2122, 8236,
    0x216C, 8240, 0x217A, 8262, 0x2194, 8264, 0x219A, 8374, 0x2209, 8380, 0x2210, 8381, 0x2212, 8384, 0x2216, 8388,
    0x221B, 8390, 0x2221, 8392, 0x2224, 8393, 0x2226, 8394, 0x222C, 8396, 0x222F, 8401, 0x2238, 8406, 0x223E, 8416,
    0x2249, 8419, 0x224D, 8424, 0x2253, 8437, 0x2262, 8439, 0x2268, 8445, 0x2270, 8482, 0x2296, 8485, 0x229A, 8496,
    0x22A6, 8521, 0x22C0, 8603, 0x2313, 8936, 0x246A, 8946, 0x249C, 9046, 0x254C, 9050, 0x2574, 9063, 0x2590, 9066,
    0x2596, 9076, 0x25A2, 9092, 0x25B4, 9100, 0x25BE, 9108, 0x25C8, 9111, 0x25CC, 9113, 0x25D0, 9131, 0x25E6, 9162,
    0x2607, 9164, 0x260A, 9218, 0x2641, 9219, 0x2643, 11329, 0x2E82, 11331, 0x2E85, 11334, 0x2E89, 11336, 0x2E8D,
    11346, 0x2E98, 11361, 0x2EA8, 11363, 0x2EAB, 11366, 0x2EAF, 11370, 0x2EB4, 11372, 0x2EB8, 11375, 0x2EBC, 11389,
    0x2ECB, 11682, 0x2FFC, 11686, 0x3004, 11687, 0x3018, 11692, 0x301F, 11694, 0x302A, 11714, 0x303F, 11716, 0x3094,
    11723, 0x309F, 11725, 0x30F7, 11730, 0x30FF, 11736, 0x312A, 11982, 0x322A, 11989, 0x3232, 12102, 0x32A4, 12336,
    0x3390, 12348, 0x339F, 12350, 0x33A2, 12384, 0x33C5, 12393, 0x33CF, 12395, 0x33D3, 12397, 0x33D6, 12510, 0x3448,
    12553, 0x3474, 12851, 0x359F, 12962, 0x360F, 12973, 0x361B, 13738, 0x3919, 13823, 0x396F, 13919, 0x39D1, 13933,
    0x39E0, 14080, 0x3A74, 14298, 0x3B4F, 14585, 0x3C6F, 14698, 0x3CE1, 15583, 0x4057, 15847, 0x4160, 16318, 0x4338,
    16434, 0x43AD, 16438, 0x43B2, 16481, 0x43DE, 16729, 0x44D7, 17102, 0x464D, 17122, 0x4662, 17315, 0x4724, 17320,
    0x472A, 17402, 0x477D, 17418, 0x478E, 17859, 0x4948, 17909, 0x497B, 17911, 0x497E, 17915, 0x4984, 17916, 0x4987,
    17936, 0x499C, 17939, 0x49A0, 17961, 0x49B8, 18664, 0x4C78, 18703, 0x4CA4, 18814, 0x4D1A, 18962, 0x4DAF, 19043,
    0x9FA6, 33469, 0xE76C, 33470, 0xE7C8, 33471, 0xE7E7, 33484, 0xE815, 33485, 0xE819, 33490, 0xE81F, 33497, 0xE827,
    33501, 0xE82D, 33505, 0xE833, 33513, 0xE83C, 33520, 0xE844, 33536, 0xE856, 33550, 0xE865, 37845, 0xF92D, 37921,
    0xF97A, 37948, 0xF996, 38029, 0xF9E8, 38038, 0xF9F2, 38064, 0xFA10, 38065, 0xFA12, 38066, 0xFA15, 38069, 0xFA19,
    38075, 0xFA22, 38076, 0xFA25, 38078, 0xFA2A, 39108, 0xFE32, 39109, 0xFE45, 39113, 0xFE53, 39114, 0xFE58, 39115,
    0xFE67, 39116, 0xFE6C, 39265, 0xFF5F, 39394, 0xFFE6,
];
const ISO_8859_3: &str =
    "\u{A0}Ħ˘£¤�Ĥ§¨İŞĞĴ\u{AD}�Ż°ħ²³´µĥ·¸ışğĵ½�żÀÁÂ�ÄĊĈÇÈÉÊËÌÍÎÏ�ÑÒÓÔĠÖ×ĜÙÚÛÜŬŜßàáâ�äċĉçèéêëìíîï�ñòóôġö÷ĝùúûüŭŝ˙";
const ISO_8859_4: &str =
    "\u{A0}ĄĸŖ¤ĨĻ§¨ŠĒĢŦ\u{AD}Ž¯°ą˛ŗ´ĩļˇ¸šēģŧŊžŋĀÁÂÃÄÅÆĮČÉĘËĖÍÎĪĐŅŌĶÔÕÖ×ØŲÚÛÜŨŪßāáâãäåæįčéęëėíîīđņōķôõö÷øųúûüũū˙";
const ISO_8859_6: &str =
    "\u{A0}���¤�������،\u{AD}�������������؛���؟�ءآأؤإئابةتثجحخدذرزسشصضطظعغ�����ـفقكلمنهوىيًٌٍَُِّْ�������������";
const ISO_8859_8: &str = "\u{A0}�¢£¤¥¦§¨©×«¬\u{AD}®¯°±²³´µ¶·¸¹÷»¼½¾��������������������������������‗אבגדהוזחטיךכלםמןנסעףפץצקרשת��\u{200E}\u{200F}�";
const ISO_8859_10: &str =
    "\u{A0}ĄĒĢĪĨĶ§ĻĐŠŦŽ\u{AD}ŪŊ°ąēģīĩķ·ļđšŧž―ūŋĀÁÂÃÄÅÆĮČÉĘËĖÍÎÏÐŅŌÓÔÕÖŨØŲÚÛÜÝÞßāáâãäåæįčéęëėíîïðņōóôõöũøųúûüýþĸ";
const ISO_8859_13: &str =
    "\u{A0}”¢£¤„¦§Ø©Ŗ«¬\u{AD}®Æ°±²³“µ¶·ø¹ŗ»¼½¾æĄĮĀĆÄÅĘĒČÉŹĖĢĶĪĻŠŃŅÓŌÕÖ×ŲŁŚŪÜŻŽßąįāćäåęēčéźėģķīļšńņóōõö÷ųłśūüżž’";
const ISO_8859_14: &str =
    "\u{A0}Ḃḃ£ĊċḊ§Ẁ©ẂḋỲ\u{AD}®ŸḞḟĠġṀṁ¶ṖẁṗẃṠỳẄẅṡÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏŴÑÒÓÔÕÖṪØÙÚÛÜÝŶßàáâãäåæçèéêëìíîïŵñòóôõöṫøùúûüýŷÿ";
const ISO_8859_16: &str =
    "\u{A0}ĄąŁ€„Š§š©Ș«Ź\u{AD}źŻ°±ČłŽ”¶·žčș»ŒœŸżÀÁÂĂÄĆÆÇÈÉÊËÌÍÎÏĐŃÒÓÔŐÖŚŰÙÚÛÜĘȚßàáâăäćæçèéêëìíîïđńòóôőöśűùúûüęțÿ";

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_narrow(table: &str, bytes: &[u8]) -> Option<String> {
        let mut characters: [char; 128] = std::array::from_fn(|index| char::from(index as u8 + 0x80));
        let start = characters.len() - table.chars().count();
        characters[start..].iter_mut().zip(table.chars()).for_each(|(character, known)| *character = known);
        let character = |&byte: &u8| {
            let character = byte.checked_sub(0x80).map_or(char::from(byte), |index| characters[usize::from(index)]);
            (character != char::REPLACEMENT_CHARACTER).then_some(character)
        };
        bytes.iter().map(character).collect()
    }

    #[test]
    fn narrow_tables_match_reference_for_all_charsets() {
        let cases: [(Charset, &str); 17] = [
            (Charset::Iso8859_1, ""),
            (Charset::Iso8859_2, ISO_8859_2),
            (Charset::Iso8859_3, ISO_8859_3),
            (Charset::Iso8859_4, ISO_8859_4),
            (Charset::Iso8859_5, ISO_8859_5),
            (Charset::Iso8859_6, ISO_8859_6),
            (Charset::Iso8859_7, ISO_8859_7),
            (Charset::Iso8859_8, ISO_8859_8),
            (Charset::Iso8859_9, ISO_8859_9),
            (Charset::Iso8859_10, ISO_8859_10),
            (Charset::Iso8859_13, ISO_8859_13),
            (Charset::Iso8859_14, ISO_8859_14),
            (Charset::Iso8859_15, ISO_8859_15),
            (Charset::Iso8859_16, ISO_8859_16),
            (Charset::Windows1253, WINDOWS_1253),
            (Charset::Koi8R, KOI8_R),
            (Charset::Koi8U, KOI8_U),
        ];
        for (charset, table) in cases {
            for byte in 0..=u8::MAX {
                assert_eq!(charset.decode(&[byte]), reference_narrow(table, &[byte]), "{charset:?} 0x{byte:02X}");
            }
            let mixed: Vec<u8> =
                [b"hello world 0123456789 ".as_slice(), &[0x80, b'Z', 0xA4, 0xA5, 0xD2, 0xDF, 0xE0, 0xF0, 0xFF, b'0']]
                    .concat()
                    .repeat(6);
            assert_eq!(charset.decode(&mixed), reference_narrow(table, &mixed), "{charset:?} mixed");
        }
        let sample = narrow_letters("Aé€");
        assert_eq!(narrow_packed(&sample, b"x\xfd\xfe\xff", 1).as_deref(), Some("xAé€"));
        for control in [0x81u8, 0x8D, 0x8F, 0x90, 0x9D] {
            assert_eq!(Charset::Windows1252.decode(&[b'a', control, b'z']), None);
        }
    }
}
