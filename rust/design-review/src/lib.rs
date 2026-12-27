#![forbid(unsafe_code)]

mod messages;
use std::borrow::Cow;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub enum Severity {
    Error,
    Warning,
    Info,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Finding<'a> {
    pub rule: &'static str,
    pub severity: Severity,
    pub line: usize,
    pub code: Cow<'a, str>,
    pub problem: Cow<'static, str>,
    pub fix: Cow<'static, str>,
    pub guide: &'static str,
}

#[derive(Clone, Copy)]
struct Line<'a> {
    number: usize,
    text: &'a str,
}

impl<'a> Line<'a> {
    fn finding(
        self,
        rule: &'static str,
        severity: Severity,
        problem: Cow<'static, str>,
        fix: Cow<'static, str>,
        guide: &'static str,
    ) -> Finding<'a> {
        let code = if rule != "missing-states" {
            truncate_clusters(self.text, 140)
        } else {
            Cow::Borrowed(self.text)
        };
        Finding { rule, severity, line: self.number, code, problem, fix, guide }
    }
}

fn truncate_clusters(text: &str, max_clusters: usize) -> Cow<'_, str> {
    if text.is_ascii() {
        if text.len() > max_clusters {
            let mut short = String::with_capacity(max_clusters + 3);
            short.push_str(&text[..max_clusters - 1]);
            short.push('…');
            return Cow::Owned(short);
        }
        return Cow::Borrowed(text);
    }
    let mut index = 0;
    let mut count = 0;
    let mut cut = 0;
    while index < text.len() {
        let next = telegram_characters::cluster_end(text, index);
        count += 1;
        if count == max_clusters - 1 {
            cut = next;
        }
        if count > max_clusters {
            let mut short = String::with_capacity(cut + 3);
            short.push_str(&text[..cut]);
            short.push('…');
            return Cow::Owned(short);
        }
        index = next;
    }
    Cow::Borrowed(text)
}

fn has_more_than_clusters(text: &str, threshold: usize) -> bool {
    if text.is_ascii() {
        return text.len() > threshold;
    }
    let mut index = 0;
    let mut count = 0;
    while index < text.len() {
        index = telegram_characters::cluster_end(text, index);
        count += 1;
        if count > threshold {
            return true;
        }
    }
    false
}

#[derive(Default)]
struct Scope {
    depth: usize,
    loops: Vec<usize>,
    cards: Vec<usize>,
}

impl Scope {
    fn enter(&mut self, text: &str) -> (bool, bool) {
        let opens_loop = text.starts_with("for ") || text.contains(" for ") && text.contains(" in ");
        let opens_card = text.starts_with("Card {") || text.starts_with("Card(") || text.contains(" Card {");
        let line_loops = self.loops.len() + usize::from(opens_loop);
        let line_cards = self.cards.len() + usize::from(opens_card);
        let mut quoted = false;
        let mut previous = 0;
        for byte in text.bytes() {
            match byte {
                b'"' if previous != b'\\' => quoted = !quoted,
                b'{' if !quoted => {
                    self.depth += 1;
                    if opens_loop && self.loops.len() < line_loops {
                        self.loops.push(self.depth);
                    }
                    if opens_card && self.cards.len() < line_cards {
                        self.cards.push(self.depth);
                    }
                }
                b'}' if !quoted => {
                    if self.loops.last() == Some(&self.depth) {
                        self.loops.pop();
                    }
                    if self.cards.last() == Some(&self.depth) {
                        self.cards.pop();
                    }
                    self.depth = self.depth.saturating_sub(1);
                }
                _ => (),
            }
            previous = byte;
        }
        (line_loops > 0, line_cards > 1)
    }
}

fn space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200a}' | '\u{202f}' | '\u{205f}' | '\u{3000}')
}

fn color(text: &str) -> Option<&str> {
    for (i, _) in text.match_indices("\"#") {
        let rest = &text[i + 1..];
        let n = rest[1..].bytes().take_while(u8::is_ascii_hexdigit).count();
        if matches!(n, 3 | 4 | 6 | 8) && rest.as_bytes().get(n + 1) == Some(&b'"') {
            return Some(&rest[..=n]);
        }
    }
    [("rgb(", "rgb(…)"), ("rgba(", "rgba(…)"), ("hex(", "hex(…)"), ("Color(red:", "Colorred:(…)")]
        .into_iter()
        .find_map(|(key, label)| text.contains(key).then_some(label))
}

fn bounce(text: &str) -> bool {
    let Some((values, _)) =
        text.split_once("keyframes(scale:").and_then(|(_, s)| s.split_once('[')).and_then(|(_, s)| s.split_once(']'))
    else {
        return false;
    };
    let mut values = values.split(',').filter_map(|s| s.trim_matches(space).parse::<f64>().ok());
    if values.next() != Some(1.0) {
        return false;
    }
    let mut high = false;
    let mut last = 0.0;
    for value in values {
        high |= value > 1.0;
        last = value;
    }
    high && last == 1.0
}

fn token(text: &str) -> Option<(&'static str, &'static str, &'static str)> {
    if text.contains("padding(h: 20") || text.contains("margin(h: 20") {
        Some(("h: 20", "pageInset", "the page and card side inset"))
    } else if text.contains("padding(h: 14") {
        Some(("h: 14", "rowInset", "padding inside a row"))
    } else if text.contains("leading: 34") {
        Some(("leading: 34", "headerInset", "where header and footer text starts"))
    } else if text.contains("Spacer().frame(height: 20)") {
        Some(("Spacer().frame(height: 20)", "SectionGap()", "the gap between sections"))
    } else if text.contains(".background(.card)") && text.contains("cornerRadius(20)") {
        Some(("cornerRadius(20)", "cardCornerRadius", "the corner radius of a card"))
    } else if text.contains("padding(h: rowInset)") && text.contains("frame(height: 40)") {
        Some(("height: 40", "listRowHeight", "the height of a standard row"))
    } else {
        None
    }
}

fn spacing(text: &str) -> Option<usize> {
    for (index, marker) in text.match_indices("spacing: ") {
        let s = &text[index + marker.len()..];
        let n = s.bytes().take_while(u8::is_ascii_digit).count();
        if matches!(s.as_bytes().get(n), None | Some(b',' | b')'))
            && let Ok(v) = s[..n].parse::<usize>()
            && v <= i64::MAX as usize
            && v > 5
            && !matches!(v, 6 | 8 | 10 | 12 | 14 | 16 | 20 | 30)
        {
            return Some(v);
        }
    }
    None
}

fn duration(text: &str) -> Option<&str> {
    for marker in ["animation(duration: ", "withAnimation(", "animation("] {
        if let Some((_, rest)) = text.split_once(marker) {
            let n = rest.bytes().take_while(|b| b.is_ascii_digit() || *b == b'.').count();
            if rest[..n].parse::<f64>().is_ok_and(|value| value > 0.35 && value < 10.0) {
                return Some(&rest[..n]);
            }
        }
    }
    None
}

fn literal(text: &str) -> Option<&str> {
    let body = text.split_once("Text(\"")?.1.split('"').next()?;
    (body.contains(' ') && !body.contains("\\(") && has_more_than_clusters(body, 3)).then_some(body)
}

fn swift_lines(source: &str) -> impl Iterator<Item = &str> {
    let bytes = source.as_bytes();
    let mut start = 0;
    let mut done = false;
    std::iter::from_fn(move || {
        if done {
            return None;
        }
        let mut cursor = start;
        while cursor < bytes.len() {
            if bytes[cursor] == b'\n' && (cursor == 0 || bytes[cursor - 1] != b'\r') {
                let line = &source[start..cursor];
                start = cursor + 1;
                return Some(line);
            }
            cursor += 1;
        }
        done = true;
        Some(&source[start..])
    })
}

pub fn findings<'a>(source: &'a str, limit: usize) -> Vec<Finding<'a>> {
    if limit == 0 {
        return Vec::new();
    }
    let mut scope = Scope::default();
    let mut out = Vec::new();
    let mut counts = [0; 3];
    let mut fed = false;
    let mut first_loop = None;
    let mut handled = false;
    for (index, raw) in swift_lines(source).enumerate() {
        let text = raw.trim_matches(space);
        let line = Line { number: index + 1, text };
        let (in_loop, nested) = scope.enter(text);
        fed |= text.starts_with("state ") && text.contains(" from ");
        if first_loop.is_none() && text.starts_with("for ") {
            first_loop = Some(line);
        }
        handled = handled
            || [
                "EmptyState",
                "LoadingState",
                "Spinner(",
                "LoadingRow",
                "RowLoading",
                "Skeleton",
                "isEmpty",
                ") == 0",
                "loading",
            ]
            .iter()
            .any(|s| text.contains(s));
        let mut add = |f: Finding<'a>| {
            let n = &mut counts[f.severity as usize];
            if *n < limit {
                *n += 1;
                out.push(f);
            }
        };
        if in_loop && text.contains(".animation(") {
            add(line.row_animation());
        }
        if text.contains("mask(image:")
            && (text.contains("fillWidth()")
                || text.contains("fillHeight()")
                || text.split_once(".mask(image:").is_some_and(|(_, s)| s.contains(".frame(")))
        {
            add(line.stretched_mask());
        }
        if let Some(c) = color(text) {
            add(line.ad_hoc_color(c));
        }
        if bounce(text) {
            add(line.bounce());
        }
        if let Some((a, b, c)) = token(text) {
            add(line.untokenized_spacing(a, b, c));
        }
        if let Some(n) = spacing(text) {
            add(line.off_scale_spacing(n));
        }
        if nested && (text.contains("Card {") || text.contains("Card(")) {
            add(line.nested_card());
        }
        if let Some(s) = duration(text) {
            add(line.slow_motion(s));
        }
        if let Some(body) = literal(text)
            && body.chars().any(char::is_alphabetic)
        {
            add(line.literal_text(body));
        }
    }
    if fed
        && !handled
        && let Some(line) = first_loop
    {
        out.push(line.missing_states());
    }
    out.sort_by_key(|f| (f.severity, f.line));
    out.truncate(limit);
    out
}
