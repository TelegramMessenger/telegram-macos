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
    full: bool,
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
        let code = if rule == "missing-states" {
            Cow::Borrowed(self.text)
        } else if self.full {
            let mut count = 0usize;
            let mut cut = 0usize;
            let mut at = 0usize;
            let mut truncated = None;
            while at < self.text.len() {
                let end = telegram_characters::cluster_end(self.text, at);
                count += 1;
                if count == 139 {
                    cut = end;
                } else if count > 140 {
                    let mut short = String::with_capacity(cut + 3);
                    short.push_str(&self.text[..cut]);
                    short.push('…');
                    truncated = Some(Cow::Owned(short));
                    break;
                }
                at = end;
            }
            truncated.unwrap_or(Cow::Borrowed(self.text))
        } else if self.text.chars().nth(140).is_some() {
            let mut short: String = self.text.chars().take(139).collect();
            short.push('…');
            Cow::Owned(short)
        } else {
            Cow::Borrowed(self.text)
        };
        Finding { rule, severity, line: self.number, code, problem, fix, guide }
    }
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

fn bounce(text: &str) -> Option<bool> {
    let Some((values, _)) =
        text.split_once("keyframes(scale:").and_then(|(_, s)| s.split_once('[')).and_then(|(_, s)| s.split_once(']'))
    else {
        return Some(false);
    };
    if values.contains("0x") || values.contains("0X") {
        return None;
    }
    let mut values = values.split(',').filter_map(|s| s.trim_matches(space).parse::<f64>().ok());
    if values.next() != Some(1.0) {
        return Some(false);
    }
    let mut high = false;
    let mut last = 0.0;
    for value in values {
        high |= value > 1.0;
        last = value;
    }
    Some(high && last == 1.0)
}

fn token(text: &str) -> Option<(&'static str, &'static str, &'static str)> {
    let has_argument = |prefix: &str| {
        text.match_indices(prefix).any(|(index, _)| {
            let rest = text[index + prefix.len()..].trim_start_matches(space);
            matches!(rest.as_bytes().first(), None | Some(b',' | b')'))
        })
    };
    if has_argument("padding(h: 20") || has_argument("margin(h: 20") {
        Some(("h: 20", "pageInset", "the page and card side inset"))
    } else if has_argument("padding(h: 14") {
        Some(("h: 14", "rowInset", "padding inside a row"))
    } else if has_argument("leading: 34") {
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
        if matches!(s[n..].trim_start_matches(space).as_bytes().first(), None | Some(b',' | b')'))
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
    (body.contains(' ') && !body.contains("\\(") && body.chars().nth(3).is_some()).then_some(body)
}

pub fn findings<'a>(source: &'a str, limit: usize) -> Option<Vec<Finding<'a>>> {
    if source.len() > 2 * 1024 * 1024 || limit > 256 || source.contains("\r\n") || source.contains(['\0', '\u{200b}']) {
        return None;
    }
    let mut scope = Scope::default();
    let mut out = Vec::new();
    let mut counts = [0; 3];
    let mut fed = false;
    let mut first_loop = None;
    let mut handled = false;
    for (index, raw) in source.split('\n').enumerate() {
        if !raw.is_ascii() {
            for (at, c) in raw.char_indices() {
                if telegram_characters::cluster_end(raw, at) != at + c.len_utf8()
                    || (!c.is_ascii() && (c.is_numeric() || matches!(c, 'Ａ'..='Ｆ' | 'ａ'..='ｆ')))
                {
                    return None;
                }
            }
        }
        let text = raw.trim_matches(space);
        let line = Line { number: index + 1, text, full: false };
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
        if bounce(text)? {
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
        if let Some(body) = literal(text) {
            if body.bytes().any(|c| c.is_ascii_alphabetic()) {
                add(line.literal_text(body));
            } else if !body.is_ascii() {
                return None;
            }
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
    Some(out)
}

fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut at = 0;
    std::iter::from_fn(move || {
        if at >= text.len() {
            return None;
        }
        let end = telegram_characters::cluster_end(text, at);
        let piece = &text[at..end];
        at = end;
        Some(piece)
    })
}

fn split_swift_lines(source: &str) -> impl Iterator<Item = &str> {
    let bytes = source.as_bytes();
    let mut start = 0usize;
    let mut done = false;
    std::iter::from_fn(move || {
        if done {
            return None;
        }
        let mut i = start;
        while i < bytes.len() {
            if bytes[i] == b'\n' && (i == 0 || bytes[i - 1] != b'\r') {
                let piece = &source[start..i];
                start = i + 1;
                return Some(piece);
            }
            i += 1;
        }
        done = true;
        Some(&source[start..])
    })
}

fn single_char(cluster: &str) -> Option<char> {
    let mut chars = cluster.chars();
    let first = chars.next()?;
    chars.next().is_none().then_some(first)
}

fn is_swift_hex(cluster: &str) -> bool {
    single_char(cluster)
        .is_some_and(|c| c.is_ascii_hexdigit() || matches!(c, '０'..='９' | 'Ａ'..='Ｆ' | 'ａ'..='ｆ'))
}

fn parse_hex_float(raw: &str) -> Option<f64> {
    let (neg, s) = if let Some(rest) = raw.strip_prefix('-') {
        (true, rest)
    } else if let Some(rest) = raw.strip_prefix('+') {
        (false, rest)
    } else {
        (false, raw)
    };
    let s = s.strip_prefix("0x").or_else(|| s.strip_prefix("0X"))?;
    let (mantissa, exp_part) = match s.find(['p', 'P']) {
        Some(i) => (&s[..i], Some(&s[i + 1..])),
        None => (s, None),
    };
    let (int_part, frac_part) = match mantissa.split_once('.') {
        Some((a, b)) => (a, b),
        None => (mantissa, ""),
    };
    if (int_part.is_empty() && frac_part.is_empty())
        || !int_part.bytes().all(|b| b.is_ascii_hexdigit())
        || !frac_part.bytes().all(|b| b.is_ascii_hexdigit())
    {
        return None;
    }
    let exp: i32 = match exp_part {
        Some(e) => {
            let digits = e.strip_prefix(['+', '-']).unwrap_or(e);
            if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            e.parse::<i32>().unwrap_or(if e.starts_with('-') { -10000 } else { 10000 })
        }
        None => 0,
    };
    let mut value = 0.0f64;
    for b in int_part.bytes() {
        value = value * 16.0 + (b as char).to_digit(16)? as f64;
    }
    let mut scale = 1.0f64 / 16.0;
    for b in frac_part.bytes() {
        value += (b as char).to_digit(16)? as f64 * scale;
        scale /= 16.0;
    }
    if value != 0.0 {
        value *= 2.0f64.powi(exp);
    }
    Some(if neg { -value } else { value })
}

fn parse_swift_double(raw: &str) -> Option<f64> {
    if let Ok(v) = raw.parse::<f64>() {
        Some(v)
    } else {
        parse_hex_float(raw)
    }
}

impl Scope {
    fn enter_full(&mut self, text: &str) -> (bool, bool) {
        let opens_loop = text.starts_with("for ") || text.contains(" for ") && text.contains(" in ");
        let opens_card = text.starts_with("Card {") || text.starts_with("Card(") || text.contains(" Card {");
        let line_loops = self.loops.len() + usize::from(opens_loop);
        let line_cards = self.cards.len() + usize::from(opens_card);
        let mut quoted = false;
        let mut previous = " ";
        for cluster in clusters(text) {
            if cluster == "\"" && previous != "\\" {
                quoted = !quoted;
            }
            previous = cluster;
            if quoted {
                continue;
            }
            if cluster == "{" {
                self.depth += 1;
                if opens_loop && self.loops.len() < line_loops {
                    self.loops.push(self.depth);
                }
                if opens_card && self.cards.len() < line_cards {
                    self.cards.push(self.depth);
                }
            } else if cluster == "}" {
                if self.loops.last() == Some(&self.depth) {
                    self.loops.pop();
                }
                if self.cards.last() == Some(&self.depth) {
                    self.cards.pop();
                }
                self.depth = self.depth.saturating_sub(1);
            }
        }
        (line_loops > 0, line_cards > 1)
    }
}

fn color_full(text: &str) -> Option<&str> {
    for (i, _) in text.match_indices("\"#") {
        let start = i + 2;
        let mut pos = start;
        let mut count = 0usize;
        while pos < text.len() {
            let end = telegram_characters::cluster_end(text, pos);
            if is_swift_hex(&text[pos..end]) {
                count += 1;
                pos = end;
            } else {
                break;
            }
        }
        if matches!(count, 3 | 4 | 6 | 8) && pos < text.len() {
            let next_end = telegram_characters::cluster_end(text, pos);
            if &text[pos..next_end] == "\"" {
                return Some(&text[i + 1..pos]);
            }
        }
    }
    [("rgb(", "rgb(…)"), ("rgba(", "rgba(…)"), ("hex(", "hex(…)"), ("Color(red:", "Colorred:(…)")]
        .into_iter()
        .find_map(|(key, label)| text.contains(key).then_some(label))
}

fn bounce_full(text: &str) -> bool {
    let Some((values, _)) =
        text.split_once("keyframes(scale:").and_then(|(_, s)| s.split_once('[')).and_then(|(_, s)| s.split_once(']'))
    else {
        return false;
    };
    let mut parsed = values.split(',').filter_map(|s| parse_swift_double(s.trim_matches(space)));
    if parsed.next() != Some(1.0) {
        return false;
    }
    let mut high = false;
    let mut last = 0.0;
    let mut count = 1usize;
    for value in parsed {
        high |= value > 1.0;
        last = value;
        count += 1;
    }
    count >= 3 && high && last == 1.0
}

fn spacing_full(text: &str) -> Option<usize> {
    for (index, marker) in text.match_indices("spacing: ") {
        let start = index + marker.len();
        let mut pos = start;
        while pos < text.len() {
            let end = telegram_characters::cluster_end(text, pos);
            if single_char(&text[pos..end]).is_some_and(char::is_numeric) {
                pos = end;
            } else {
                break;
            }
        }
        let after = text[pos..].trim_start_matches(space);
        let whole = if after.is_empty() {
            true
        } else {
            let end = telegram_characters::cluster_end(after, 0);
            matches!(&after[..end], "," | ")")
        };
        if whole
            && let Ok(v) = text[start..pos].parse::<usize>()
            && v <= i64::MAX as usize
            && v > 5
            && !matches!(v, 6 | 8 | 10 | 12 | 14 | 16 | 20 | 30)
        {
            return Some(v);
        }
    }
    None
}

fn duration_full(text: &str) -> Option<&str> {
    for marker in ["animation(duration: ", "withAnimation(", "animation("] {
        if let Some((_, rest)) = text.split_once(marker) {
            let mut pos = 0;
            while pos < rest.len() {
                let end = telegram_characters::cluster_end(rest, pos);
                if single_char(&rest[pos..end]).is_some_and(|c| c.is_numeric() || c == '.') {
                    pos = end;
                } else {
                    break;
                }
            }
            if rest[..pos].parse::<f64>().is_ok_and(|value| value > 0.35 && value < 10.0) {
                return Some(&rest[..pos]);
            }
        }
    }
    None
}

fn literal_full(text: &str) -> Option<&str> {
    let (_, rest) = text.split_once("Text(\"")?;
    let mut pos = 0;
    let mut count = 0usize;
    let mut has_space = false;
    let mut has_letter = false;
    while pos < rest.len() {
        let end = telegram_characters::cluster_end(rest, pos);
        let cluster = &rest[pos..end];
        if cluster == "\"" {
            break;
        }
        count += 1;
        has_space |= cluster == " ";
        has_letter |= cluster.chars().next().is_some_and(char::is_alphabetic);
        pos = end;
    }
    let body = &rest[..pos];
    (count >= 4 && has_space && has_letter && !body.contains("\\(")).then_some(body)
}

fn review_full<'a>(source: &'a str, limit: usize) -> Vec<Finding<'a>> {
    let mut scope = Scope::default();
    let mut out = Vec::new();
    let mut counts = [0usize; 3];
    let mut fed = false;
    let mut first_loop = None;
    let mut handled = false;
    for (index, raw) in split_swift_lines(source).enumerate() {
        let text = raw.trim_matches(space);
        let line = Line { number: index + 1, text, full: true };
        let (in_loop, nested) = scope.enter_full(text);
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
        if let Some(c) = color_full(text) {
            add(line.ad_hoc_color(c));
        }
        if bounce_full(text) {
            add(line.bounce());
        }
        if let Some((a, b, c)) = token(text) {
            add(line.untokenized_spacing(a, b, c));
        }
        if let Some(n) = spacing_full(text) {
            add(line.off_scale_spacing(n));
        }
        if nested && (text.contains("Card {") || text.contains("Card(")) {
            add(line.nested_card());
        }
        if let Some(s) = duration_full(text) {
            add(line.slow_motion(s));
        }
        if let Some(body) = literal_full(text) {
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

pub fn review<'a>(source: &'a str, limit: usize) -> Vec<Finding<'a>> {
    if limit == 0 {
        return Vec::new();
    }
    if let Some(found) = findings(source, limit) {
        return found;
    }
    review_full(source, limit)
}
