use super::{LIMIT, Links, MOST, page::horizontal, unescape};
use crate::letters::{contains, is_word, utf16_length};
use std::borrow::Cow;
use telegram_characters::canonical;

#[derive(Clone, Copy)]
pub struct Labels<'a> {
    pub image_with_alt: &'a str,
    pub image: &'a str,
}

pub(super) fn sanitize<'a>(input: &'a str, labels: Labels<'_>, links: &mut impl Links) -> Option<Cow<'a, str>> {
    if labels.image.len() > 4096 || labels.image_with_alt.len() > 4096 {
        return None;
    }
    let mut text = Cow::Borrowed(input);
    for marker in ["<", "![", "]("] {
        if text.contains(marker)
            && let Some(changed) = replace(&text, marker, labels, links)?
        {
            text = Cow::Owned(changed);
        }
    }
    Some(text)
}

fn mask(s: &str) -> Cow<'_, str> {
    let mut next = '\0';
    let mut written = '\0';
    let mut title = false;
    let mut after_quote = false;
    let mut opens: Option<i32> = None;
    let mut bytes = None;
    for (i, c) in s.char_indices().rev() {
        let closes = written == ')' || written == '"' && title;
        if c.is_whitespace() {
            opens = closes.then_some(i32::MIN);
            next = c;
            continue;
        }
        let prev = i.checked_sub(1).map(|p| s.as_bytes()[p]);
        match c {
            '"' => {
                title = after_quote;
                after_quote = written == ')'
            }
            '(' => {
                if prev == Some(b']') && !next.is_whitespace() && opens.is_none_or(|n| n > 2) {
                    bytes.get_or_insert_with(|| s.as_bytes().to_vec())[i] = b'x'
                }
                if prev != Some(b'\\') {
                    opens = opens.map(|n| n + 1)
                }
            }
            ')' => opens = Some(i32::MIN),
            '>' => {
                opens = if next == ')' || next.is_whitespace() && closes {
                    Some(i32::MIN)
                } else if prev == Some(b'\\') && opens.is_some() {
                    Some(0)
                } else {
                    None
                }
            }
            _ => {}
        }
        next = c;
        written = c;
    }
    match bytes {
        Some(bytes) => Cow::Owned(String::from_utf8(bytes).unwrap()),
        None => Cow::Borrowed(s),
    }
}

fn atoms(mut s: &str, depth: usize) -> Option<&str> {
    for n in 0..99 {
        if s.starts_with(')') {
            return (depth != 0 || n != 0).then_some(s);
        }
        if let Some(tail) = s.strip_prefix('(') {
            if depth == 2 {
                return None;
            }
            s = atoms(tail, depth + 1)?.strip_prefix(')')?;
        } else if let Some(tail) = s.strip_prefix('\\') {
            let c = tail.chars().next()?;
            if c.is_whitespace() {
                return None;
            }
            s = &tail[c.len_utf8()..];
        } else {
            let end = s.find(|c: char| matches!(c, '(' | ')' | '\\' | '>') || c.is_whitespace()).unwrap_or(s.len());
            if end == 0 {
                return (depth == 0 && n > 0).then_some(s);
            }
            s = &s[end..];
        }
    }
    Some(s)
}

fn finish(s: &str) -> Option<&str> {
    let rest = s.strip_prefix('>').unwrap_or(s);
    let trimmed = rest.trim_start();
    if trimmed.len() < rest.len()
        && let Some(title) = trimmed.strip_prefix('"')
    {
        return title[title.find('"')? + 1..].trim_start().strip_prefix(')');
    }
    trimmed.strip_prefix(')')
}

fn target(s: &str) -> Option<(usize, usize, &str)> {
    let s = s.strip_prefix('(')?.trim_start();
    for start in [s.strip_prefix('<'), Some(s)].into_iter().flatten() {
        if let Some(tail) = atoms(start, 0)
            && let Some(after) = finish(tail)
        {
            return Some((start.len(), start.len() - tail.len(), after));
        }
        if let Some(n) = start.find(|c: char| matches!(c, ')' | '>') || c.is_whitespace())
            && n != 0
            && let Some(after) = finish(&start[n..])
        {
            return Some((start.len(), n, after));
        }
    }
    None
}

fn lowercased(text: &str) -> String {
    text.chars().flat_map(char::to_lowercase).collect()
}

fn has_host(label: &str, host: &str) -> bool {
    if host.is_empty() {
        return false;
    }
    let name = lowercased(label);
    let host = lowercased(host);
    let name = canonical(&name);
    let host = canonical(&host);
    contains(name.as_bytes(), host.as_bytes())
}

fn replace(s: &str, mark: &str, labels: Labels<'_>, links: &mut impl Links) -> Option<Option<String>> {
    let tag = mark == "<";
    let image = mark == "![";
    let text = if tag { Cow::Borrowed(s) } else { mask(s) };
    let mut result = String::new();
    let mut copied = 0;
    let mut count = 0;
    let mut remaining = LIMIT;
    let mut i = 0;
    let mut no_fence = false;
    while i < text.len() {
        let rest = &text[i..];
        if let Some(code) = rest.strip_prefix('`') {
            if let Some(after) = rest.strip_prefix("```") {
                if !no_fence && let Some(end) = after.find("```") {
                    i += 6 + end;
                    continue;
                }
                no_fence = true;
                if super::starts_line(&text[..i]) {
                    break;
                }
            }
            if let Some(n) = code.find(['`', '\n'])
                && n > 0
                && rest.as_bytes()[n + 1] == b'`'
            {
                i += n + 2;
                continue;
            }
        }
        let start = i;
        i += rest.chars().next()?.len_utf8();
        let replacement = if tag {
            if !super::prefix(rest, "<img") || rest[4..].starts_with(is_word) {
                continue;
            }
            let Some(n) = rest[4..].find(['<', '>']) else { break };
            if rest.as_bytes()[4 + n] != b'>' {
                continue;
            }
            i = start + 5 + n;
            String::new()
        } else {
            let after = if image {
                let Some(after) = rest.strip_prefix("![") else { continue };
                after
            } else {
                if !rest.starts_with('[') || start > 0 && text.as_bytes()[start - 1] == b'!' {
                    continue;
                }
                &rest[1..]
            };
            let Some(n) = after.find(['[', ']']) else { continue };
            if !image && n == 0 || after.as_bytes()[n] != b']' {
                continue;
            }
            let Some((suffix, len, tail)) = target(&after[n + 1..]) else { continue };
            let from = s.len() - after.len();
            let label = &s[from..from + n];
            let address_start = s.len() - suffix;
            let host = links.host(&unescape(&s[address_start..address_start + len]));
            i = s.len() - tail.len();
            if image {
                let alt = label.trim_matches(horizontal);
                if let Some(host) = host {
                    let template = if alt.is_empty() { labels.image } else { labels.image_with_alt };
                    let mut out = String::new();
                    for (n, part) in template.split("{alt}").enumerate() {
                        if n > 0 {
                            out.push_str(alt)
                        }
                        for (m, chunk) in part.split("{host}").enumerate() {
                            if m > 0 {
                                out.push_str(&host)
                            }
                            out.push_str(chunk);
                            if out.len() > 4 * remaining {
                                return None;
                            }
                        }
                    }
                    out
                } else {
                    alt.to_owned()
                }
            } else if let Some(host) = host
                && !has_host(label, &host)
            {
                format!("{label} ({host})")
            } else {
                label.to_owned()
            }
        };
        count += 1;
        if count > MOST {
            return None;
        }
        let unchanged = &s[copied..start];
        remaining = remaining.checked_sub(utf16_length(unchanged.as_bytes()) + utf16_length(replacement.as_bytes()))?;
        result.push_str(unchanged);
        result.push_str(&replacement);
        copied = i;
    }
    if count == 0 {
        return Some(None);
    }
    if utf16_length(&s.as_bytes()[copied..]) > remaining {
        return None;
    }
    result.push_str(&s[copied..]);
    Some(Some(result))
}
