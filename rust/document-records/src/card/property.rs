use crate::signs::{Skip, find, is, is_alone, split, split_once, starts_with, trimmed, upper};
use std::borrow::Cow;
use telegram_encodings::Charset;

pub(crate) const QUOTED_PRINTABLE: &str = "QUOTED-PRINTABLE";
const CHARSETS: [(Charset, &[&str]); 32] = [
    (Charset::MacRoman, &["MACROMAN", "MACINTOSH"]),
    (Charset::Iso8859_1, &["ISO-8859-1", "ISO8859-1", "LATIN1"]),
    (Charset::Iso8859_2, &["ISO-8859-2", "ISO8859-2", "LATIN2"]),
    (Charset::Iso8859_3, &["ISO-8859-3", "ISO8859-3", "LATIN3"]),
    (Charset::Iso8859_4, &["ISO-8859-4", "ISO8859-4", "LATIN4"]),
    (Charset::Iso8859_5, &["ISO-8859-5", "ISO8859-5"]),
    (Charset::Iso8859_6, &["ISO-8859-6", "ISO8859-6"]),
    (Charset::Iso8859_7, &["ISO-8859-7", "ISO8859-7"]),
    (Charset::Iso8859_8, &["ISO-8859-8", "ISO8859-8"]),
    (Charset::Iso8859_9, &["ISO-8859-9", "ISO8859-9", "LATIN5"]),
    (Charset::Iso8859_10, &["ISO-8859-10", "ISO8859-10", "LATIN6"]),
    (Charset::Iso8859_13, &["ISO-8859-13", "ISO8859-13", "LATIN7"]),
    (Charset::Iso8859_14, &["ISO-8859-14", "ISO8859-14", "LATIN8"]),
    (Charset::Iso8859_15, &["ISO-8859-15", "ISO8859-15", "LATIN9"]),
    (Charset::Iso8859_16, &["ISO-8859-16", "ISO8859-16", "LATIN10"]),
    (Charset::Windows1250, &["WINDOWS-1250", "CP1250"]),
    (Charset::Windows1251, &["WINDOWS-1251", "CP1251"]),
    (Charset::Windows1252, &["WINDOWS-1252", "CP1252"]),
    (Charset::Windows1253, &["WINDOWS-1253", "CP1253"]),
    (Charset::Windows1254, &["WINDOWS-1254", "CP1254"]),
    (Charset::Windows1255, &["WINDOWS-1255", "CP1255"]),
    (Charset::Windows1256, &["WINDOWS-1256", "CP1256"]),
    (Charset::Windows1257, &["WINDOWS-1257", "CP1257"]),
    (Charset::Windows1258, &["WINDOWS-1258", "CP1258"]),
    (Charset::Windows874, &["WINDOWS-874", "CP874"]),
    (Charset::Koi8R, &["KOI8-R"]),
    (Charset::Koi8U, &["KOI8-U"]),
    (Charset::ShiftJis, &["SHIFT_JIS", "SHIFT-JIS", "SJIS", "X-SJIS", "MS_KANJI", "CSSHIFTJIS", "WINDOWS-31J", "CP932", "MS932"]),
    (Charset::EucJp, &["EUC-JP", "EUCJP", "EUC_JP", "X-EUC-JP", "UJIS", "CSEUCPKDFMTJAPANESE"]),
    (Charset::Gb18030, &["GB18030", "GBK", "GB2312", "CP936", "WINDOWS-936", "MS936", "X-GBK", "EUC-CN", "CSGB2312"]),
    (Charset::Big5, &["BIG5"]),
    (Charset::EucKr, &["EUC-KR", "EUCKR", "EUC_KR", "CP949", "MS949", "UHC", "KS_C_5601-1987"]),
];

pub(crate) struct Property<'a> {
    pub(crate) group: Option<&'a str>,
    pub(crate) name: Cow<'a, str>,
    pub(crate) types: Vec<&'a str>,
    pub(crate) value: &'a str,
    parameters: Vec<(&'a str, &'a str)>,
}

impl<'a> Property<'a> {
    pub(crate) fn read(line: &'a str) -> Option<Self> {
        let colon = find(line, b':', 0, Skip::Quoted)?;
        let (head, value) = (&line[..colon.start], &line[colon.end..]);
        let end_of_name = find(head, b';', 0, Skip::Nothing).map_or(head.len(), |end| end.start);
        let group = split_once(&head[..end_of_name], b'.').map(|(group, _)| group);
        let head = &head[group.map_or(0, |group| group.len() + 1)..];
        let mut items = split(head, b';', Skip::Quoted).map(trimmed);
        let name = items.next().filter(|name| !name.is_empty()).map(upper)?;
        let mut property = Self { group, name, types: Vec::new(), value, parameters: Vec::new() };
        items.filter(|item| !item.is_empty()).for_each(|item| property.add(item));
        Some(property)
    }

    fn add(&mut self, item: &'a str) {
        let Some((name, value)) = split_once(item, b'=') else { return self.types.push(item) };
        let (name, value) = (trimmed(name), trimmed(value));
        if is(name, "TYPE") {
            let groups = split(value, b',', Skip::Quoted).map(trimmed).map(without_quotes);
            let types = groups.flat_map(|group| split(group, b',', Skip::Nothing));
            self.types.extend(types.filter(|part| !part.is_empty()).map(trimmed));
        } else {
            self.parameters.push((name, without_quotes(value)));
        }
    }

    pub(crate) fn parameter(&self, name: &str) -> Option<&'a str> {
        self.parameters.iter().rfind(|parameter| is(parameter.0, name)).map(|parameter| parameter.1)
    }

    pub(crate) fn has_type(&self, name: &str) -> bool {
        self.types.iter().any(|kind| is(kind, name))
    }

    pub(crate) fn type_besides(&self, names: &[&str]) -> Option<&'a str> {
        self.types.iter().copied().find(|kind| !names.iter().any(|name| is(kind, name)))
    }

    pub(crate) fn rank(&self) -> u32 {
        let is_a_rank =
            |rank: &&str| rank.len() <= 2 && rank.bytes().all(|byte| byte.is_ascii_digit()) || *rank == "100";
        let rank = self.parameter("PREF").filter(is_a_rank).and_then(|rank| rank.parse().ok());
        match rank {
            Some(rank) if rank > 0 => rank,
            _ if self.has_type("PREF") => 1,
            _ => u32::MAX,
        }
    }

    fn is_quoted(&self) -> bool {
        self.parameter("ENCODING").is_some_and(|encoding| is(encoding, QUOTED_PRINTABLE))
            || self.has_type(QUOTED_PRINTABLE)
    }

    pub(crate) fn decoded(&self, version: &str) -> Cow<'a, str> {
        if !self.is_quoted() {
            return self.value.strip_prefix('\u{FEFF}').unwrap_or(self.value).into();
        }
        let charset = self.parameter("CHARSET").map(upper);
        text(unquoted(self.value), charset.as_deref(), version).map_or(self.value.into(), Cow::Owned)
    }

    pub(super) fn encoded_parts<const COUNT: usize>(
        &self,
        version: &str,
        is_short_allowed: bool,
    ) -> Option<[Cow<'a, str>; COUNT]> {
        if version != "2.1" || !self.is_quoted() {
            return None;
        }
        let charset = self.parameter("CHARSET").map(upper);
        let literal_backslash =
            charset.as_deref() == Some("UTF-8") && (self.value.contains("=5C") || self.value.contains("=5c"));
        if !literal_backslash && !self.value.contains("=3B") && !self.value.contains("=3b") {
            return None;
        }
        let mut parts = self.value.split(';');
        let mut result = std::array::from_fn(|_| Cow::Borrowed(""));
        let mut seen = 0;
        for item in &mut result {
            let Some(part) = parts.next() else { break };
            seen += 1;
            if part.is_empty() {
                continue;
            }
            let bytes = unquoted(part);
            if bytes.len() * 3 != part.len() {
                return None;
            }
            let decoded = text(bytes, charset.as_deref(), version)?;
            *item = trimmed(&decoded).to_owned().into();
        }
        (parts.next().is_none() && (seen == COUNT || is_short_allowed && (seen > 1 || literal_backslash))).then_some(result)
    }
}

fn without_quotes(value: &str) -> &str {
    let inner = value.strip_prefix('"').and_then(|value| value.strip_suffix('"'));
    let are_alone = |_: &&str| is_alone(value, 0..1) && is_alone(value, value.len() - 1..value.len());
    inner.filter(are_alone).unwrap_or(value)
}

fn unquoted(value: &str) -> Vec<u8> {
    let digit = |byte: u8| char::from(byte).to_digit(16);
    let mut bytes = Vec::with_capacity(value.len());
    let mut at = 0;
    while let Some(&byte) = value.as_bytes().get(at) {
        let code = match value.as_bytes()[at..] {
            [b'=', high, low, ..] if is_alone(value, at..at + 1) => digit(high).zip(digit(low)),
            _ => None,
        };
        let code = code.filter(|_| is_alone(value, at + 2..at + 3)).map(|(high, low)| (high << 4 | low) as u8);
        bytes.push(code.unwrap_or(byte));
        at += if code.is_some() { 3 } else { 1 };
    }
    bytes
}

fn text(bytes: Vec<u8>, charset: Option<&str>, version: &str) -> Option<String> {
    let known = CHARSETS.into_iter().find(|(_, names)| charset.is_some_and(|charset| names.contains(&charset)));
    if let Some(text) = known.and_then(|(charset, _)| charset.decode(&bytes)) {
        return Some(text);
    }
    match (String::from_utf8(bytes), charset) {
        (Ok(text), _) => Some(text.strip_prefix('\u{FEFF}').map(String::from).unwrap_or(text)),
        (Err(error), None) if starts_with(version, "2") => Charset::MacRoman.decode(error.as_bytes()),
        (Err(_), None | Some("UTF-8" | "UTF8")) => None,
        (Err(error), Some(_)) => Charset::Iso8859_1.decode(error.as_bytes()),
    }
}
