use super::{LIMIT, MOST, page::horizontal, unescape};
use crate::letters::{is_silent, is_word, utf16_length};
use std::borrow::Cow;
use telegram_characters::{canonical, cluster_end};

#[derive(Clone, Copy)]
pub struct Labels<'a> {
    pub image_with_alt: &'a str,
    pub image: &'a str,
}

pub fn sanitize<'a>(
    input: &'a str,
    labels: Labels<'_>,
    mut host: impl FnMut(&str) -> Option<String>,
) -> Option<Cow<'a, str>> {
    if labels.image.len() > 4096 || labels.image_with_alt.len() > 4096 || utf16_length(input.as_bytes()) > LIMIT {
        return None;
    }
    let mut text = Cow::Borrowed(input);
    for marker in ["<", "![", "]("] {
        if text.contains(marker)
            && let Some(changed) = replace(&text, &hide(&text, marker), marker, labels, &mut host)?
        {
            text = Cow::Owned(changed);
        }
    }
    Some(text)
}

pub fn mask(s: &str) -> Cow<'_, str> {
    mask_backwards(s, s.char_indices().rev())
}

fn mask_backwards(s: &str, chars: impl Iterator<Item = (usize, char)>) -> Cow<'_, str> {
    let mut next = '\0';
    let mut written = '\0';
    let mut title = false;
    let mut after_quote = false;
    let mut opens: Option<i32> = None;
    let mut bytes = None;
    for (i, c) in chars {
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

#[test]
fn unclosed_links_take_one_reverse_pass() {
    for part in ["[a](", "[a](b", "[a](<", "[a](()", "[a](\\>", "[a](b \"", "](", "[a](b\\)", " ", "😀"] {
        for count in [500, 1000, 2000] {
            let input = format!("[a]({}", part.repeat(count));
            let mut visits = 0;
            let masked = mask_backwards(&input, input.char_indices().rev().inspect(|_| visits += 1));
            assert_eq!(visits, input.chars().count());
            assert_eq!(masked.len(), input.len());
        }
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
    let mut edges = vec![0];
    let mut end = 0;
    while end < name.len() {
        end = cluster_end(&name, end);
        edges.push(end);
    }
    edges.iter().any(|&start| {
        name[start..].starts_with(&*host)
            && !name[..start].ends_with('\u{11a3a}')
            && edges.binary_search(&(start + host.len())).is_ok()
    })
}

fn hide<'a>(s: &'a str, mark: &str) -> Cow<'a, str> {
    if mark == "<" { Cow::Borrowed(s) } else { mask(s) }
}

fn replace(
    s: &str,
    text: &str,
    mark: &str,
    labels: Labels<'_>,
    host: &mut impl FnMut(&str) -> Option<String>,
) -> Option<Option<String>> {
    let tag = mark == "<";
    let image = mark == "![";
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
            if !super::prefix(rest, "<img") || rest[4..].starts_with(|c| is_word(c) || is_silent(c)) {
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
            let host = host(&unescape(&s[address_start..address_start + len]));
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

#[test]
fn hiding_unclosed_links_changes_no_other_link() {
    let parts = "[a](¦![b](¦](¦(¦)¦)¦\\>¦\\)¦\\(¦<¦>¦\"¦ \"t\"¦http://a.b¦```¦ ¦\t¦\n¦\r¦\r\n¦a¦1¦x^2¦\\¦`¦é¦\u{301}¦\u{fe0f}\
        ¦\u{a0}¦\u{2028}¦\u{2029}¦\u{85}¦👨‍👩‍👧¦🙂¦٣¦ß¦\0¦\u{200d}";
    let parts: Vec<_> = parts.split('¦').collect();
    let labels = Labels { image_with_alt: "{alt} {host}", image: "{host}" };
    let mut state = 2994_u64;
    let mut below = |limit: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state >> 33) as usize % limit
    };
    let mut found = 0;
    let mut check = |text: &str| {
        for mark in ["![", "]("] {
            let links = |searched: &str| replace(text, searched, mark, labels, &mut |address| Some(address.into()));
            let expected = links(text);
            assert_eq!(links(&mask(text)), expected, "{text:?}");
            found += usize::from(expected.flatten().is_some());
        }
    };
    for index in 0..30_000 {
        let count = 1 + below(if index % 10 == 0 { 200 } else { 12 });
        check(&(0..count).map(|_| parts[below(parts.len())]).collect::<String>());
    }
    for end in ["\n", "\r\n", "\r"] {
        let document =
            "# Title\n\n```\n$$\n```\n[A](https://a.org/(b) \"c\") ![](http://d.org)\n![B](\nhttp://b.org\n)\n";
        let mut letters: Vec<char> = document.replace('\n', end).chars().collect();
        for _ in 0..200 {
            check(&letters.iter().collect::<String>());
            let (first, second) = (below(letters.len()), below(letters.len()));
            letters.swap(first, second);
        }
    }
    assert!(found > 1_000, "{found}");
}
