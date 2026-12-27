use crate::clusters::sorts_within;
use std::ops::Range;
use telegram_characters::{cluster_end, joins_the_next};

#[derive(Debug, Eq, PartialEq)]
pub struct ArticleFormula {
    pub run: usize,
    pub range: Range<usize>,
    pub latex: Range<usize>,
}

pub fn article_formulas(runs: &[&str]) -> Vec<ArticleFormula> {
    let mut formulas = Vec::new();
    for (run, &text) in runs.iter().enumerate() {
        if !text.as_bytes().contains(&b'$') && !text.as_bytes().contains(&b'\\') {
            continue;
        }
        let mut exhausted = [false; 3];
        let mut i = 0;
        while let Some(skip) = text.as_bytes()[i..].iter().position(|b| matches!(b, b'$' | b'\\')) {
            i += skip;
            let next = after(text, i);
            if skip > 0 && !text.as_bytes()[i - 1].is_ascii() && text[..i].ends_with(joins_the_next) {
                i = next;
                continue;
            }
            let rest = &text[next..];
            let (close, start, slot) = match &text[i..next] {
                "\\" if starts(rest, "$") => {
                    i = next + 1;
                    continue;
                }
                "\\" if starts(rest, "[") => ("\\]", next + 1, 0),
                "\\" if starts(rest, "(") => ("\\)", next + 1, 1),
                "$" if starts(rest, "$") => ("$$", next + 1, 2),
                "$" => ("$", next, 2),
                _ => {
                    i = next;
                    continue;
                }
            };
            let open = i;
            i = next;
            let inline = close == "$";
            if !inline && exhausted[slot] {
                continue;
            }
            let Some(end) = closer(text, start, close) else {
                if !inline {
                    exhausted[slot] = true;
                }
                continue;
            };
            let finish = end + close.len();
            let body = &text[start..end];
            if body.is_empty() || inline && !inline_math(body, &text[finish..]) {
                continue;
            }
            let blank = |c: char| {
                c == '\u{200b}'
                    || c.is_whitespace() && !(inline && matches!(c, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}'))
            };
            let left = body.trim_start_matches(blank);
            let from = end - left.len();
            let latex = from..from + left.trim_end_matches(blank).len();
            if !latex.is_empty() {
                formulas.push(ArticleFormula { run, range: open..finish, latex });
                i = finish;
            }
        }
    }
    formulas
}

fn after(text: &str, at: usize) -> usize {
    let bytes = text.as_bytes();
    if bytes[at].is_ascii() && bytes[at] != b'\r' && bytes.get(at + 1).is_none_or(u8::is_ascii) {
        at + 1
    } else {
        cluster_end(text, at)
    }
}

fn starts(text: &str, mark: &str) -> bool {
    text.starts_with(mark) && after(text, mark.len() - 1) == mark.len()
}

fn closer(text: &str, mut at: usize, close: &str) -> Option<usize> {
    while at < text.len() {
        if starts(&text[at..], close) {
            return Some(at);
        }
        let next = after(text, at);
        match &text[at..next] {
            "\\" if close.starts_with('$') && next < text.len() => at = after(text, next),
            "\n" if close == "$" => break,
            _ => at = next,
        }
    }
    None
}

fn inline_math(body: &str, rest: &str) -> bool {
    let digit = |s: &str| !s.is_empty() && sorts_within(&s[..after(s, 0)], '0', '9');
    if digit(body) && digit(rest) || body.starts_with(char::is_whitespace) {
        return false;
    }
    let mut count = 0;
    let mut symbol = false;
    let mut start = 0;
    while start < body.len() {
        let end = after(body, start);
        count += 1;
        if count > 200 || end == body.len() && body[start..].starts_with(char::is_whitespace) {
            return false;
        }
        symbol |= matches!(&body[start..end], "\\" | "^" | "_" | "{" | "}" | "=");
        start = end;
    }
    count <= 3 || symbol
}
