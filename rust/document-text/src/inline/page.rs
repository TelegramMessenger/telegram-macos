use crate::letters::{is_alone, is_blank, is_decimal};

pub(super) fn contains_mark(text: &str, mark: &[u8]) -> bool {
    let bytes = text.as_bytes();
    bytes.windows(mark.len()).enumerate().any(|(i, part)| {
        part == mark && (i..i + mark.len()).all(|at| is_alone(bytes, at))
    })
}

pub(super) fn horizontal(c: char) -> bool {
    is_blank(c) && !matches!(c, '\n' | '\r' | '\x0b' | '\x0c' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

fn has_content(s: &str) -> bool {
    s.strip_prefix(' ').is_some_and(|text| !text.is_empty() && !text.starts_with(is_blank))
}

fn list_item(line: &str) -> bool {
    let s = line.trim_start_matches(is_blank);
    if let Some(rest) = s.strip_prefix(['-', '*', '+']) {
        return has_content(rest);
    }
    let rest = s.trim_start_matches(is_decimal);
    rest.len() < s.len() && rest.strip_prefix(['.', ')']).is_some_and(has_content)
}

fn separator(line: &str) -> bool {
    let line = line.trim();
    let line = line.strip_prefix('|').unwrap_or(line);
    let line = line.strip_suffix('|').unwrap_or(line);
    let mut columns = 0;
    for cell in line.split('|') {
        let s = cell.trim();
        let s = s.strip_prefix(':').unwrap_or(s);
        let s = s.strip_suffix(':').unwrap_or(s);
        if s.len() < 3 || !s.bytes().all(|b| b == b'-') {
            return false;
        }
        columns += 1;
    }
    columns >= 2
}

pub fn has_formula(line: &str) -> bool {
    let mut paren = None;
    let mut open = false;
    let mut marked = false;
    let mut prev = '\0';
    let mut chars = line.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        let next = chars.peek().map(|&(_, c)| c);
        match c {
            '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}' => paren = None,
            '\\' => {
                if next == Some(')') && paren.is_some_and(|j| i > j + 2) {
                    return true;
                }
                if next == Some('(') && paren.is_none() && prev != '\\' {
                    paren = Some(i)
                }
                if next.is_some_and(|c| c.is_ascii_alphabetic()) {
                    marked = true
                }
            }
            '^' | '_' | '{' | '}' => marked = true,
            '$' => {
                if open && marked && !prev.is_whitespace() && next != Some('$') {
                    return true;
                }
                open = !matches!(prev, '\\' | '$') && next.is_some_and(|c| !c.is_whitespace());
                marked = false
            }
            _ => {}
        }
        prev = c;
    }
    false
}

pub fn inline_formula(line: &str) -> bool {
    if !line.contains('$') && !(line.contains('\\') && line.contains('(')) {
        return false;
    }
    if !line.contains('`') {
        return has_formula(line);
    }
    let mut rest = line;
    let mut plain = String::new();
    while let Some(i) = rest.find('`') {
        plain.push_str(&rest[..i]);
        let after = rest[i..].trim_start_matches('`');
        if let Some(close) = after.find('`') {
            rest = after[close..].trim_start_matches('`');
        } else {
            if rest.len() - i - after.len() == 1 {
                plain.push('`')
            }
            rest = after;
            break;
        }
    }
    plain.push_str(rest);
    has_formula(&plain)
}

pub fn wants_page(input: &str) -> bool {
    let mut fence = false;
    let mut lists = 0;
    let mut pipe = false;
    let mut start = 0;
    let b = input.as_bytes();
    if !b.iter().any(|&c| matches!(c, b'\n' | b'#' | b'$' | b'\\')) {
        return false;
    }
    while start < b.len() {
        let mut end = start;
        while end < b.len() && (b[end] != 10 || end > start && b[end - 1] == 13) {
            end += 1
        }
        let line = &input[start..end];
        start = end + 1;
        let first = line.bytes().find(|&c| c > 32).unwrap_or_default();
        let block = matches!(first,b'`'|b'#'|b'-'|b'*'|b'+'|b'0'..=b'9'|128..=255);
        if !block && fence {
            continue;
        }
        let trimmed = line.trim_start_matches(horizontal);
        if trimmed.starts_with("```") {
            fence = !fence;
            continue;
        }
        if fence {
            continue;
        }
        let math = line.contains(['$', '\\']);
        if !block && !math && !line.contains('|') {
            pipe = false;
            continue;
        }
        let title = line.trim_start_matches('#');
        if (1..=6).contains(&(line.len() - title.len())) && has_content(title)
            || math && (contains_mark(line, b"$$") || trimmed.starts_with("\\[") || inline_formula(line))
        {
            return true;
        }
        if list_item(line) {
            lists += 1;
            if lists >= 2 {
                return true;
            }
        }
        if pipe && line.contains('|') && contains_mark(line, b"---") && separator(line) {
            return true;
        }
        pipe = contains_mark(line, b"|");
    }
    false
}
