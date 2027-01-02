#![forbid(unsafe_code)]

use std::ops::Range;
use telegram_characters::{cluster_end, joins_the_next};

#[derive(Clone, Copy, Debug, Default)]
pub struct Run<'a> {
    pub text: &'a str,
    pub bold: bool,
    pub italic: bool,
    pub monospaced: bool,
    pub underline: bool,
    pub strikethrough: bool,
    pub link: Option<&'a str>,
    pub attachment: Option<usize>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Style<'a> {
    Bold,
    Italic,
    Code,
    Strikethrough,
    Underline,
    Url(&'a str),
}

#[derive(Debug, Eq, PartialEq)]
pub struct PastedText<'a> {
    pub text: String,
    pub styles: Vec<(Range<usize>, Style<'a>)>,
    pub attachments: Vec<usize>,
}

pub fn paste<'a>(runs: &[Run<'a>]) -> PastedText<'a> {
    let newline = |c| matches!(c, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
    let mut text = String::with_capacity(runs.iter().map(|r| r.text.len()).sum());
    for run in runs {
        text.push_str(run.text);
    }
    text.truncate(text.trim_end_matches(newline).len());
    let lower = text.len() - text.trim_start_matches(newline).len();
    text.drain(..lower);

    let mut styles = Vec::new();
    let mut links = Vec::new();
    let mut attachments = Vec::new();
    let mut offset = 0usize;
    let mut spans = runs
        .iter()
        .filter_map(|run| {
            let start = offset.saturating_sub(lower);
            offset += run.text.len();
            let end = offset.saturating_sub(lower).min(text.len());
            (start < end).then_some((run, start..end))
        })
        .peekable();

    let mut units = 0;
    let mut decoded = Vec::new();
    let mut link_start = None;
    while let Some((run, bytes)) = spans.next() {
        attachments.extend(run.attachment);
        let start = units;
        units += utf16_length(&text[bytes.clone()]);
        let range = start..units;
        if let Some(url) = run.link {
            if spans.peek().is_some_and(|(part, _)| part.link == Some(url)) {
                link_start.get_or_insert((bytes.start, start));
            } else {
                let (first_byte, first_unit) = link_start.take().unwrap_or((bytes.start, start));
                if !repeats_label(&text[first_byte..bytes.end], url, &mut decoded) {
                    links.push((first_unit..units, Style::Url(url)));
                }
            }
        }
        if run.monospaced {
            if run.link.is_none() {
                styles.push((range.clone(), Style::Code));
            }
        } else {
            if run.bold {
                styles.push((range.clone(), Style::Bold));
            }
            if run.italic {
                styles.push((range.clone(), Style::Italic));
            }
        }
        if run.strikethrough {
            styles.push((range.clone(), Style::Strikethrough));
        }
        if run.underline && run.link.is_none() {
            styles.push((range, Style::Underline));
        }
    }
    styles.extend(links);
    PastedText { text, styles, attachments }
}

fn utf16_length(text: &str) -> usize {
    let units = |byte: u8| u8::from(byte & 0xc0 != 0x80) + u8::from(byte >= 0xf0);
    text.as_bytes().chunks(128).map(|chunk| usize::from(chunk.iter().fold(0, |sum, &byte| sum + units(byte)))).sum()
}

fn repeats_label(label: &str, url: &str, decoded: &mut Vec<u8>) -> bool {
    let label = label.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
    if label.is_empty() || url.is_empty() {
        return false;
    }
    let target =
        if url.as_bytes().get(..7).is_some_and(|s| s.eq_ignore_ascii_case(b"mailto:")) && cluster_end(url, 6) == 7 {
            &url[7..]
        } else {
            url
        };
    let matches = |bytes: &[u8]| {
        let same = |value: &[u8]| {
            value == label.as_bytes()
                || value.strip_suffix(b"/") == Some(label.as_bytes()) && !target.contains(['?', '#'])
        };
        if same(bytes) {
            return true;
        }
        let Some(rest) = bytes.strip_prefix(b"http://").or_else(|| bytes.strip_prefix(b"https://")) else {
            return false;
        };
        same(rest)
            && !label.match_indices("://").any(|(i, _)| {
                !label[..i].chars().next_back().is_some_and(joins_the_next) && cluster_end(label, i + 2) == i + 3
            })
    };
    if matches(target.as_bytes()) {
        return true;
    }
    let Some(first) = target.find('%') else { return false };
    let min_decoded_len = first + (target.len() - first).div_ceil(3);
    if min_decoded_len > label.len() + "https://".len() + 1 {
        return false;
    }
    let before_hash = !target[..first].contains('#');
    let mut in_query = before_hash && target[..first].contains('?');
    let mut in_path = before_hash && !in_query;
    let http_path = in_path
        && url.split_once("://").is_some_and(|(scheme, rest)| {
            (scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http"))
                && rest.split_once('/').is_some_and(|(host, _)| !host.is_empty() && !host.contains('%'))
        });
    decoded.clear();
    decoded.extend_from_slice(&target.as_bytes()[..first]);
    let mut bytes = target.bytes().skip(first);
    while let Some(byte) = bytes.next() {
        let value = if byte == b'%' {
            let mut digit = || (bytes.next()? as char).to_digit(16);
            let (Some(high), Some(low)) = (digit(), digit()) else { return false };
            let value = (high * 16 + low) as u8;
            if value == b'#'
                || in_path && (value == b'?' || http_path && value == b'/')
                || in_query && matches!(value, b'&' | b'+')
            {
                return false;
            }
            value
        } else {
            if byte == b'#' {
                in_query = false;
                in_path = false;
            } else if byte == b'?' && in_path {
                in_query = true;
                in_path = false;
            }
            byte
        };
        decoded.push(value);
        if in_path
            && http_path
            && let [.., b'%', high, low] = decoded.as_slice()
            && high.is_ascii_hexdigit()
            && low.is_ascii_hexdigit()
        {
            return false;
        }
    }
    matches(decoded) && !label.contains(char::is_whitespace)
}

#[cfg(test)]
mod tests {
    use super::repeats_label;

    #[test]
    fn decoded_url_at_the_longest_matching_length() {
        let mut decoded = Vec::new();
        assert!(!repeats_label("é", "https://%C3%A9%2Fx", &mut decoded));
        assert_eq!(decoded.capacity(), 0);
        assert!(repeats_label("é", "https://%C3%A9%2F", &mut decoded));
        assert!(repeats_label("é", "%68%74%74%70%73%3A%2F%2F%C3%A9%2F", &mut decoded));
    }
}
