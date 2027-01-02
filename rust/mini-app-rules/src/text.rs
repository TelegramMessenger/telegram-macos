use telegram_characters::{canonical, cluster_end, joins_the_last};

pub fn starts_with(value: &str, prefix: &str) -> bool {
    let value = canonical(value);
    if !value.starts_with(prefix) {
        return false;
    }
    let mut end = 0;
    while end < prefix.len() {
        end = cluster_end(&value, end);
    }
    end == prefix.len()
}

pub fn contains(value: &str, wanted: char) -> bool {
    let mut found = value.match_indices(wanted);
    found.any(|(at, _)| value[at + wanted.len_utf8()..].chars().next().is_none_or(|next| !joins_the_last(next)))
}

pub fn lowercased(value: &str) -> String {
    if value.is_ascii() {
        return value.to_ascii_lowercase();
    }
    value.chars().flat_map(char::to_lowercase).collect()
}

pub fn json_string(value: &str) -> String {
    quoted(value, false)
}

pub fn script_string(value: &str) -> String {
    quoted(value, true)
}

pub(crate) fn push_script_string(out: &mut String, value: &str) {
    quote_into(out, value, true);
}

fn quoted(value: &str, serialized: bool) -> String {
    let mut out = String::with_capacity(value.len() + 2);
    quote_into(&mut out, value, serialized);
    out
}

fn quote_into(out: &mut String, value: &str, serialized: bool) {
    const BLOCK: usize = 16;
    let may_need_escape = |byte: u8| (byte < 0x20) | (byte == b'"') | (byte == b'\\') | (byte == b'/') | (byte == 0xe2);
    let is_clean = |block: &&[u8; BLOCK]| !block.iter().fold(false, |any, &byte| any | may_need_escape(byte));
    out.reserve(value.len() + 2);
    out.push('"');
    let mut at = 0;
    while at < value.len() {
        let mut clean = at + BLOCK * value.as_bytes()[at..].as_chunks::<BLOCK>().0.iter().take_while(is_clean).count();
        while !value.is_char_boundary(clean) {
            clean -= 1;
        }
        out.push_str(&value[at..clean]);
        let blocks = value.as_bytes()[clean..].as_chunks::<BLOCK>().0;
        let dense = blocks.iter().take_while(|block| !is_clean(block)).count();
        at = value.len().min(clean + BLOCK * dense.max(1));
        while !value.is_char_boundary(at) {
            at += 1;
        }
        for character in value[clean..at].chars() {
            match character {
                '"' => out.push_str("\\\""),
                '\\' => out.push_str("\\\\"),
                '/' if serialized => out.push_str("\\/"),
                '\u{8}' => out.push_str("\\b"),
                '\u{c}' => out.push_str("\\f"),
                '\n' => out.push_str("\\n"),
                '\r' => out.push_str("\\r"),
                '\t' => out.push_str("\\t"),
                '\u{2028}' if !serialized => out.push_str("\\u2028"),
                '\u{2029}' if !serialized => out.push_str("\\u2029"),
                '\0'..='\u{1f}' => out.push_str(&format!("\\u{:04x}", u32::from(character))),
                _ => out.push(character),
            }
        }
    }
    out.push('"');
}

pub fn ends_with(value: &str, suffix: &str) -> bool {
    ends_with_any(value, &[suffix])
}

/// Whether `value` ends with one of `suffixes`, each starting at a cluster boundary; the text is put
/// in canonical form once, not once for each suffix.
pub fn ends_with_any(value: &str, suffixes: &[&str]) -> bool {
    let value = canonical(value);
    suffixes.iter().any(|suffix| {
        let Some(rest) = value.strip_suffix(suffix) else {
            return false;
        };
        let mut end = 0;
        while end < rest.len() {
            end = cluster_end(&value, end);
        }
        end == rest.len()
    })
}

pub fn clusters(value: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let from = start;
        if from >= value.len() {
            return None;
        }
        start = cluster_end(value, from);
        value.get(from..start)
    })
}

fn is_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

fn is_space_or_newline(character: char) -> bool {
    is_space(character) || matches!(character, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

pub fn without_spaces(value: &str) -> &str {
    value.trim_matches(is_space)
}

pub fn trimmed(value: &str) -> &str {
    value.trim_matches(is_space_or_newline)
}

pub fn has_space_or_newline(value: &str) -> bool {
    value.contains(is_space_or_newline)
}

pub fn has_control(value: &str) -> bool {
    value.bytes().any(|byte| byte < 0x20 || byte == 0x7f)
}
