use crate::entities::style_entity;
use crate::scan::is_blank;

const ENCODINGS: [&str; 4] = ["utf-8", "utf8", "us-ascii", "ascii"];
const NAMESPACES: [&str; 2] = ["http://ns.adobe.com/", "http://www.w3.org/"];
const LEGACY_ENCODINGS: [&str; 3] = ["windows-1251", "windows-1252", "iso-8859-1"];
const WINDOWS_1251: &str = "\u{0402}\u{0403}\u{201A}\u{0453}\u{201E}\u{2026}\u{2020}\u{2021}\u{20AC}\u{2030}\u{0409}\u{2039}\
    \u{040A}\u{040C}\u{040B}\u{040F}\u{0452}\u{2018}\u{2019}\u{201C}\u{201D}\u{2022}\u{2013}\u{2014}\
    \u{0098}\u{2122}\u{0459}\u{203A}\u{045A}\u{045C}\u{045B}\u{045F}\u{00A0}\u{040E}\u{045E}\u{0408}\
    \u{00A4}\u{0490}\u{00A6}\u{00A7}\u{0401}\u{00A9}\u{0404}\u{00AB}\u{00AC}\u{00AD}\u{00AE}\u{0407}\
    \u{00B0}\u{00B1}\u{0406}\u{0456}\u{0491}\u{00B5}\u{00B6}\u{00B7}\u{0451}\u{2116}\u{0454}\u{00BB}\
    \u{0458}\u{0405}\u{0455}\u{0457}";
const WINDOWS_1252: &str = "\u{20AC}\u{0081}\u{201A}\u{0192}\u{201E}\u{2026}\u{2020}\u{2021}\u{02C6}\u{2030}\u{0160}\u{2039}\
    \u{0152}\u{008D}\u{017D}\u{008F}\u{0090}\u{2018}\u{2019}\u{201C}\u{201D}\u{2022}\u{2013}\u{2014}\
    \u{02DC}\u{2122}\u{0161}\u{203A}\u{0153}\u{009D}\u{017E}\u{0178}";
const LONGEST_DECODED_FILE: usize = 1 << 23;

pub fn is_acceptable(data: &[u8], allows_doctype: bool) -> bool {
    let decoded = decoded_legacy(data);
    str::from_utf8(decoded.as_deref().unwrap_or(data)).is_ok_and(|text| {
        !text.contains('\0')
            && text
                .split("<!ENTITY")
                .skip(1)
                .all(|entity| allows_doctype && (is_a_namespace(entity) || style_entity(entity).is_some()))
            && (allows_doctype || !text.contains("<!DOCTYPE"))
            && has_known_encoding(text, decoded.is_some()).unwrap_or(false)
    })
}

pub fn decoded_legacy(data: &[u8]) -> Option<Vec<u8>> {
    if data.len() > LONGEST_DECODED_FILE || str::from_utf8(data).is_ok() {
        return None;
    }
    let start = data.trim_ascii_start();
    if !start.starts_with(b"<?xml") {
        return None;
    }
    let end = start.windows(2).position(|pair| pair == b"?>")?;
    let encoding = declared_encoding(str::from_utf8(&start[..end + 2]).ok()?)??;
    let encoding = LEGACY_ENCODINGS.iter().find(|known| encoding.eq_ignore_ascii_case(known))?;
    let mut text = String::with_capacity(data.len());
    text.extend(data.iter().map(|&byte| legacy_scalar(encoding, byte)));
    Some(text.into_bytes())
}

fn legacy_scalar(encoding: &str, byte: u8) -> char {
    let table = if encoding == "windows-1251" {
        if byte >= 0xC0 {
            return char::from_u32(0x410 + u32::from(byte - 0xC0)).unwrap_or(char::REPLACEMENT_CHARACTER);
        }
        WINDOWS_1251
    } else {
        WINDOWS_1252
    };
    let special = byte.checked_sub(0x80).and_then(|place| table.chars().nth(usize::from(place)));
    special.unwrap_or(char::from(byte))
}

fn is_a_namespace(entity: &str) -> bool {
    let Some((declaration, _)) = entity.split_once('>') else {
        return false;
    };
    let mut words = declaration.split_ascii_whitespace();
    let (Some(_), Some(value), None) = (words.next(), words.next(), words.next()) else {
        return false;
    };
    let address = value.strip_prefix('"').and_then(|value| value.strip_suffix('"'));
    address.is_some_and(|address| {
        NAMESPACES.iter().any(|start| address.starts_with(start)) && !address.contains(['"', '&', '%', '<'])
    })
}

fn has_known_encoding(text: &str, is_decoded: bool) -> Option<bool> {
    let Some(encoding) = declared_encoding(text)? else {
        return Some(true);
    };
    Some(
        ENCODINGS.iter().any(|known| encoding.eq_ignore_ascii_case(known))
            || (LEGACY_ENCODINGS.iter().any(|known| encoding.eq_ignore_ascii_case(known))
                && (is_decoded || text.is_ascii())),
    )
}

fn declared_encoding(text: &str) -> Option<Option<&str>> {
    let start = text.trim_start_matches(|scalar: char| scalar == '\u{FEFF}' || scalar.is_whitespace());
    let Some(rest) = start.strip_prefix("<?xml") else {
        return Some(None);
    };
    if rest.starts_with(|scalar: char| scalar.is_ascii_alphanumeric() || matches!(scalar, '-' | '_' | '.' | ':')) {
        return Some(None);
    }
    let (declaration, _) = start.split_once("?>")?;
    let Some((_, assignment)) = declaration.split_once("encoding") else {
        return Some(None);
    };
    let quoted = assignment.trim_matches(is_blank).strip_prefix('=')?.trim_matches(is_blank);
    let quote = quoted.chars().next().filter(|quote| matches!(quote, '"' | '\''))?;
    let (encoding, _) = quoted[1..].split_once(quote)?;
    Some(Some(encoding))
}
