use std::{borrow::Cow, ops::Range};

use telegram_characters::{joins_the_last, joins_the_next};

use super::{
    blocks::Blocks,
    links,
    text::{Budget, is_blank},
};
use crate::{
    Order, Refused,
    letters::{self, is_alone, letter_at, letter_before, utf16_length},
    scan::{find, find_byte, has_any},
    utf8, utf16,
};

const LARGEST: usize = 2_097_152;
const LONGEST_LINE: usize = 32_768;
const DEEPEST_QUOTE: usize = 64;
const LARGEST_INDENT: usize = 96;
const MOST_TAGS: usize = 8_000;
const DEEPEST_TAG: usize = 64;
const MOST_FORMULAS: usize = 200;
const MOST_FORMULA_UNITS: usize = 20_000;
const LONGEST_INLINE_FORMULA: usize = 256;
const LONGEST_BLOCK_FORMULA: usize = 4_096;

pub struct Formula {
    pub latex: Vec<u8>,
    pub is_block: bool,
}

pub struct Prepared<'a> {
    pub text: Cow<'a, [u8]>,
    pub formulas: Vec<Formula>,
}

pub fn prepare(data: &[u8]) -> Option<Prepared<'_>> {
    if data.len() > LARGEST {
        return None;
    }
    let decoded = decode(data)?;
    let text = match has_any(&decoded, [b'\r'; 2]) {
        true => Cow::Owned(joined_line_ends(&decoded)),
        false => decoded,
    };
    let lines = Lines::read(&text).ok()?;
    if !has_formula_mark(&text) {
        return Some(Prepared { text, formulas: Vec::new() });
    }
    let mut formulas = Formulas::default();
    let replaced = formulas.replace(&text, &lines);
    Some(Prepared {
        text: match formulas.accepted.is_empty() {
            true => text,
            false => Cow::Owned(replaced),
        },
        formulas: formulas.accepted,
    })
}

fn decode(data: &[u8]) -> Option<Cow<'_, [u8]>> {
    if let Some(text) = utf8(data) {
        return Some(Cow::Borrowed(text));
    }
    let order = match data {
        [0xff, 0xfe, ..] => Order::Little,
        [0xfe, 0xff, ..] => Order::Big,
        _ => return None,
    };
    utf16(data, order).map(Cow::Owned)
}

fn joined_line_ends(text: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(text.len());
    for (index, &byte) in text.iter().enumerate() {
        let ends_line = byte == b'\r' && text.get(index + 1) == Some(&b'\n');
        if !ends_line || letter_at(text, index + 2).is_some_and(letters::attaches) {
            output.push(byte);
        }
    }
    output
}

fn has_formula_mark(text: &[u8]) -> bool {
    has_any(text, *b"$\\")
}

struct Lines {
    ends: Vec<usize>,
    is_fenced: Vec<bool>,
    is_indented_code: Vec<bool>,
}

impl Lines {
    fn read(text: &[u8]) -> Result<Self, Refused> {
        let mut budget = Budget::new(text.len());
        let has_indented_code = may_have_indented_code(text);
        let mut blocks = (may_have_fence(text) || has_indented_code).then(|| Blocks::draft(text));
        let mark = if text.starts_with(b"\xef\xbb\xbf") { 3 } else { 0 };
        let mut tags = Tags::default();
        let mut lines = Self { ends: Vec::new(), is_fenced: Vec::new(), is_indented_code: Vec::new() };
        let mut start = 0;
        loop {
            let end = line_end(text, start);
            let range = start..end.unwrap_or(text.len());
            let line = &text[range.clone()];
            if line.len() > LONGEST_LINE && utf16_length(line) > LONGEST_LINE {
                return Err(Refused);
            }
            let fenced_start = match &mut blocks {
                Some(blocks) => blocks.add_line(range.start.max(mark)..range.end, &mut budget)?,
                None => None,
            };
            check_prefix(&line[..fenced_start.unwrap_or(line.len())])?;
            if fenced_start.is_none() {
                tags.read(line)?;
            }
            lines.is_fenced.push(fenced_start.is_some());
            lines.is_indented_code.push(has_indented_code && blocks.as_ref().is_some_and(Blocks::is_in_indented_code));
            let Some(end) = end else {
                lines.ends.push(text.len());
                return Ok(lines);
            };
            start = end + 1;
            lines.ends.push(start);
        }
    }

    fn count(&self) -> usize {
        self.ends.len()
    }

    fn range(&self, line: usize) -> Range<usize> {
        let start = line.checked_sub(1).map_or(0, |previous| self.ends[previous]);
        start..self.ends[line]
    }
}

fn line_end(text: &[u8], start: usize) -> Option<usize> {
    let mut from = start;
    loop {
        let end = find_byte(text, from, b'\n')?;
        if end == start || text[end - 1] != b'\r' {
            return Some(end);
        }
        from = end + 1;
    }
}

fn may_have_fence(text: &[u8]) -> bool {
    const LANES: usize = 64;
    let is_fence =
        |first: u8, second: u8, third: u8| (first == second) & (second == third) & ((first == b'`') | (first == b'~'));
    text.windows(LANES + 2).step_by(LANES).any(|part| {
        let marks = part.iter().zip(&part[1..]).zip(&part[2..]);
        marks.fold(false, |any, ((&first, &second), &third)| any | is_fence(first, second, third))
    }) || text[text.len().saturating_sub(LANES + 2)..].windows(3).any(|part| is_fence(part[0], part[1], part[2]))
}

fn may_have_indented_code(text: &[u8]) -> bool {
    has_formula_mark(text)
        && !has_any(text, [b'\r'; 2])
        && (has_any(text, [b'\t'; 2]) || text.windows(4).any(|part| part == b"    "))
}

fn check_prefix(line: &[u8]) -> Result<(), Refused> {
    let mut depth = 0;
    let mut indent = 0;
    for (index, &byte) in line.iter().enumerate() {
        match byte {
            b' ' if depth == 0 => indent += 1,
            b'\t' if depth == 0 => indent += 4,
            b' ' | b'\t' => {}
            b'>' => depth += 1,
            _ => {
                let joins = index > 0 && letter_at(line, index).is_some_and(joins_the_last);
                match line.get(index.wrapping_sub(1)) {
                    Some(b'>') if joins => depth -= 1,
                    Some(b' ') if joins && depth == 0 => indent -= 1,
                    _ => {}
                }
                break;
            }
        }
    }
    if depth > DEEPEST_QUOTE || indent > LARGEST_INDENT {
        return Err(Refused);
    }
    Ok(())
}

#[derive(Default)]
struct Tags {
    count: usize,
    depth: usize,
}

impl Tags {
    fn read(&mut self, line: &[u8]) -> Result<(), Refused> {
        let mut start = 0;
        while let Some(open) = find_byte(line, start, b'<') {
            let is_closing = line.get(open + 1) == Some(&b'/');
            let first = open + 1 + usize::from(is_closing);
            start = first;
            if !line.get(first).is_some_and(u8::is_ascii_alphabetic) {
                continue;
            }
            let is_name = |byte: u8| byte.is_ascii_alphanumeric() || byte == b':' || byte == b'-';
            let mut end = find(line, first, |byte| !is_name(byte)).unwrap_or(line.len());
            start = end;
            while end > first && !ends_word(line, end) {
                end -= 1;
            }
            if end == first {
                continue;
            }
            let Some(close) = find_byte(line, end, b'>') else {
                break;
            };
            start = close + 1;
            self.count += 1;
            if self.count > MOST_TAGS {
                return Err(Refused);
            }
            if is_closing {
                self.depth = self.depth.saturating_sub(1);
            } else if line[close - 1] != b'/' && !is_void(&line[first..end]) {
                self.depth += 1;
                if self.depth > DEEPEST_TAG {
                    return Err(Refused);
                }
            }
        }
        Ok(())
    }
}

fn is_void(name: &[u8]) -> bool {
    ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
        .iter()
        .any(|void| name.eq_ignore_ascii_case(void.as_bytes()))
}

fn ends_word(line: &[u8], index: usize) -> bool {
    let is_word = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
    let before = is_word(line[index - 1]);
    match letter_at(line, index) {
        None => before,
        Some(letter) => match u8::try_from(letter) {
            Ok(byte) if byte.is_ascii() => is_word(byte) != before,
            _ => !letters::is_silent(letter) && letters::is_word(letter) != before,
        },
    }
}

fn is_mark(text: &[u8], index: usize, mark: &[u8]) -> bool {
    text[index..].starts_with(mark) && (index..index + mark.len()).all(|index| is_alone(text, index))
}

fn after_tick(text: &[u8], index: usize) -> Option<usize> {
    const EQUAL_TICK: &[u8] = "\u{1fef}".as_bytes();
    let end = match text.get(index)? {
        b'`' => index + 1,
        0xe1 if text[index..].starts_with(EQUAL_TICK) => index + EQUAL_TICK.len(),
        _ => return None,
    };
    let is_joined =
        letter_at(text, end).is_some_and(joins_the_last) || letter_before(text, index).is_some_and(joins_the_next);
    (!is_joined).then_some(end)
}

fn find_unescaped(text: &[u8], start: usize, mark: &[u8]) -> Option<usize> {
    let mut index = start;
    let mut is_escaped = false;
    while index < text.len() {
        if is_mark(text, index, mark) {
            if !is_escaped {
                return Some(index);
            }
            index += mark.len();
            is_escaped = false;
        } else {
            is_escaped = text[index] == b'\\' && !is_escaped && is_alone(text, index);
            index += 1;
        }
    }
    None
}

fn tick_run(text: &[u8], mut index: usize) -> (usize, usize) {
    let mut ticks = 0;
    while let Some(end) = after_tick(text, index) {
        index = end;
        ticks += 1;
    }
    (ticks, index)
}

fn last_tick_runs(text: &[u8]) -> Vec<(usize, usize)> {
    let mut last: Vec<(usize, usize)> = Vec::new();
    let mut index = 0;
    while index < text.len() {
        let (ticks, end) = tick_run(text, index);
        if ticks > 0 {
            match last.iter_mut().find(|(count, _)| *count == ticks) {
                Some((_, start)) => *start = index,
                None => last.push((ticks, index)),
            }
        }
        index = end.max(index + 1);
    }
    last
}

fn cuts_code_span(text: &[u8], body: &Range<usize>, last: &mut Option<Vec<(usize, usize)>>) -> bool {
    if body.len() > 3 * LONGEST_INLINE_FORMULA || is_wrapped_in_ticks(&text[body.clone()]) {
        return false;
    }
    let mut index = body.start;
    while index < body.end {
        if text[index] == b'\\' {
            index += 2;
            continue;
        }
        let (ticks, end) = tick_run(text, index);
        if ticks > 0 {
            let last = last.get_or_insert_with(|| last_tick_runs(text));
            if last.iter().any(|&(count, start)| count == ticks && start > index) {
                return true;
            }
        }
        index = end.max(index + 1);
    }
    false
}

fn is_wrapped_in_ticks(body: &[u8]) -> bool {
    matches!(body, [b'`', inner @ .., b'`'] if !inner.contains(&b'`'))
}

fn is_space_before(text: &[u8], end: usize) -> bool {
    let mut end = end;
    let mut is_joined = false;
    while let Some(letter) = letter_before(text, end) {
        end -= letter.len_utf8();
        if joins_the_last(letter) {
            is_joined = true;
            continue;
        }
        let stands_alone = matches!(letter, '\t'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
        return letter.is_whitespace()
            && match stands_alone {
                true => !is_joined,
                false => !letter_before(text, end).is_some_and(joins_the_next),
            };
    }
    false
}

fn is_digit(text: &[u8], index: usize) -> bool {
    match text.get(index) {
        Some(b'0'..=b'8') => true,
        Some(b'9') => is_alone(text, index),
        _ => false,
    }
}

fn is_blank_text(text: &[u8]) -> bool {
    letters::letters(text).all(letters::is_blank)
}

fn without_blank_ends(text: &[u8]) -> &[u8] {
    let mut start = 0;
    while let Some(letter) = letter_at(text, start).filter(|&letter| letters::is_blank(letter)) {
        start += letter.len_utf8();
    }
    let mut end = text.len();
    while end > start
        && let Some(letter) = letter_before(text, end).filter(|&letter| letters::is_blank(letter))
    {
        end -= letter.len_utf8();
    }
    &text[start..end]
}

fn split_ending(line: &[u8]) -> (&[u8], &[u8]) {
    let has_ending = line.ends_with(b"\n") && !line.ends_with(b"\r\n");
    line.split_at(line.len() - usize::from(has_ending))
}

struct Closer {
    line: usize,
    end: usize,
    start: usize,
    following: Vec<Option<usize>>,
}

struct BlockFormula {
    indent: usize,
    latex: Range<usize>,
    quoted: Option<Vec<u8>>,
    ending: Range<usize>,
    next_line: usize,
}

#[derive(Default)]
struct Formulas {
    accepted: Vec<Formula>,
    units: usize,
    dollars: Option<Closer>,
    brackets: Option<Closer>,
    hidden: Vec<Range<usize>>,
    line_start: usize,
}

impl Formulas {
    fn replace(&mut self, text: &[u8], lines: &Lines) -> Vec<u8> {
        let mut output = Vec::with_capacity(text.len());
        let mut index = 0;
        self.hidden = hidden_ranges(text, lines);
        while index < lines.count() {
            let range = lines.range(index);
            let line = &text[range.clone()];
            index += 1;
            if lines.is_fenced[index - 1] || lines.is_indented_code[index - 1] || !has_formula_mark(line) {
                output.extend_from_slice(line);
                continue;
            }
            if self.accepted.len() < MOST_FORMULAS
                && let Some(formula) = self.block_formula(text, lines, index - 1)
                && !self.is_hidden(range.start + formula.indent)
                && !self.is_hidden(formula.ending.start - 1)
                && self.accept(formula.quoted.as_deref().unwrap_or(&text[formula.latex]), true)
            {
                output.extend_from_slice(&line[..formula.indent]);
                self.push_placeholder(&mut output);
                output.extend_from_slice(&text[formula.ending]);
                index = formula.next_line;
                continue;
            }
            self.line_start = range.start;
            self.replace_inline(line, &mut output);
        }
        output
    }

    fn is_hidden(&self, place: usize) -> bool {
        let next = self.hidden.partition_point(|range| range.end <= place);
        self.hidden.get(next).is_some_and(|range| range.start <= place)
    }

    fn push_placeholder(&self, output: &mut Vec<u8>) {
        let name = format!("TGMDMATH{}TGMD", self.accepted.len() - 1);
        output.extend_from_slice(name.as_bytes());
    }

    fn accept(&mut self, latex: &[u8], is_block: bool) -> bool {
        let written = without_blank_ends(latex);
        let latex = if is_block { written } else { latex };
        let longest = match is_block {
            true => LONGEST_BLOCK_FORMULA,
            false => LONGEST_INLINE_FORMULA,
        };
        if written.is_empty() || latex.len() > 3 * longest || self.accepted.len() == MOST_FORMULAS {
            return false;
        }
        let units = utf16_length(latex);
        if units > longest || self.units + units > MOST_FORMULA_UNITS {
            return false;
        }
        self.units += units;
        self.accepted.push(Formula { latex: latex.to_vec(), is_block });
        true
    }

    fn replace_inline(&mut self, line: &[u8], output: &mut Vec<u8>) {
        let (text, ending) = split_ending(line);
        let mut copied = 0;
        let mut index = 0;
        let mut code = None;
        let mut is_escaped = false;
        let mut closer: Option<usize> = None;
        let mut is_closed = true;
        let mut address: Option<usize> = None;
        let mut is_kept = false;
        let mut explicit_link = false;
        let reference = links::label(text, quote_prefix(text, usize::MAX).1)
            .filter(|label| !label.is_empty() && text.get(label.end + 1) == Some(&b':'))
            .map(|label| links::after_spaces(text, label.end + 2));
        let mut last_ticks = None;
        while let Some(&byte) = text.get(index) {
            if byte == b'`' && self.is_hidden(self.line_start + index) {
                index += 1;
                continue;
            }
            let mut ticks = 0;
            while let Some(end) = after_tick(text, index) {
                index = end;
                ticks += 1;
            }
            if ticks > 0 {
                code = if code == Some(ticks) { None } else { Some(ticks) };
                is_escaped = false;
                address = None;
                continue;
            }
            let next = index + 1;
            match byte {
                b':' if address.is_none() && text[next..].starts_with(b"//") => {
                    address = Some(0);
                    let scheme = text[..index].iter().rev().take_while(|byte| byte.is_ascii_alphabetic()).count();
                    let before = &text[..index - scheme];
                    explicit_link = before.ends_with(b"<")
                        || before.trim_ascii_end().ends_with(b"](")
                        || reference == Some(before.len());
                    is_kept = explicit_link;
                }
                b'(' | b'[' => address = address.map(|depth| depth + 1),
                b')' | b']' => address = address.and_then(|depth| depth.checked_sub(1)),
                0x80.. if explicit_link => {}
                b' ' | b'\t' | b'\r' | b'\n' | b'<' | b'>' | b'"' | b'|' | 0x80.. => address = None,
                _ => {}
            }
            if !matches!(byte, b'\\' | b'$') || !is_alone(text, index) {
                is_escaped = false;
                index = next;
                continue;
            }
            let opens = code.is_none() && !is_escaped && next < text.len() && !self.is_hidden(self.line_start + index);
            is_escaped = byte == b'\\' && !is_escaped;
            let found = if !opens {
                None
            } else if byte == b'$' {
                is_kept &= address.is_some();
                let double = address.is_none().then(|| find_double_dollars(text, next)).flatten();
                let found = if is_kept { None } else { double.or_else(|| find_dollars(text, next)) };
                is_kept |= address.is_some()
                    && matches!(text[..index].last(), Some(b'?' | b'&' | b'/' | b'='))
                    && !found.as_ref().is_some_and(|&(_, end)| ends_address(&text[end..]));
                found.filter(|&(_, end)| !is_kept && !self.is_hidden(self.line_start + end - 1))
            } else if is_mark(text, next, b"(") {
                let body = next + 1;
                if is_closed && closer.is_none_or(|closer| closer < body) {
                    closer = find_unescaped(text, body, b"\\)");
                    is_closed = closer.is_some();
                }
                closer.filter(|&end| !self.is_hidden(self.line_start + end)).map(|end| (body..end, end + 2))
            } else {
                None
            };
            index = next;
            let found = found.map(|(body, end)| match &text[body.clone()] {
                [b'`', inner @ .., b'`'] if byte == b'$' && !inner.is_empty() && !inner.contains(&b'`') => {
                    (body.start + 1..body.end - 1, end)
                }
                _ => (body, end),
            });
            if let Some((body, end)) = found
                && !cuts_code_span(text, &body, &mut last_ticks)
                && self.accept(&text[body], false)
            {
                output.extend_from_slice(&text[copied..next - 1]);
                self.push_placeholder(output);
                copied = end;
                index = end;
                is_escaped = false;
            }
        }
        output.extend_from_slice(&text[copied..]);
        output.extend_from_slice(ending);
    }

    fn block_formula(&mut self, text: &[u8], lines: &Lines, start: usize) -> Option<BlockFormula> {
        let range = lines.range(start);
        let (content, ending) = split_ending(&text[range.clone()]);
        let blanks = content.iter().take_while(|&&byte| is_blank(byte)).count();
        let (depth, quote) = quote_prefix(content, usize::MAX);
        let indent = if depth > 0 { quote } else { blanks + list_markers(&content[blanks..]) };
        let (mark, closer): (&[u8], _) = if content[indent..].starts_with(b"$$") {
            (b"$$", &mut self.dollars)
        } else {
            (b"\\]", &mut self.brackets)
        };
        let opening: &[u8] = if mark == b"$$" { mark } else { b"\\[" };
        if !content[indent..].starts_with(opening) || !(indent..indent + 2).all(|index| is_alone(content, index)) {
            return None;
        }
        let body = indent + 2;
        let latex_start = range.start + body;
        if depth > 0 && find_unescaped(content, body, mark).is_some() {
            return None;
        }
        if let Some(close) = find_unescaped(content, body, mark) {
            if indent > blanks {
                return None;
            }
            return is_blank_text(&content[close + 2..]).then(|| BlockFormula {
                indent,
                latex: latex_start..range.start + close,
                quoted: None,
                ending: range.end - ending.len()..range.end,
                next_line: start + 1,
            });
        }
        if depth > 0 {
            return quoted_formula(text, lines, start, mark, depth, indent);
        }
        let longest = LONGEST_BLOCK_FORMULA.min(MOST_FORMULA_UNITS - self.units);
        if closer.as_ref().is_none_or(|closer| closer.line <= start) {
            *closer = Some(find_closer(text, lines, start, mark, longest));
        }
        let closer = closer.as_ref()?;
        let following = closer.following.get(start - closer.start).copied().flatten()?;
        if following > longest || (indent > blanks && !is_inside_item(text, lines, start + 1..closer.line + 1, indent)) {
            return None;
        }
        let last = lines.range(closer.line);
        let (_, ending) = split_ending(&text[last.clone()]);
        Some(BlockFormula {
            indent,
            latex: latex_start..closer.end,
            quoted: None,
            ending: last.end - ending.len()..last.end,
            next_line: closer.line + 1,
        })
    }
}

fn list_markers(text: &[u8]) -> usize {
    let mut length = 0;
    loop {
        let rest = &text[length..];
        let digits = rest.iter().take(10).take_while(|byte| byte.is_ascii_digit()).count();
        let marker = match rest.get(digits) {
            Some(b'.' | b')') if (1..10).contains(&digits) => digits + 1,
            Some(b'-' | b'*' | b'+') if digits == 0 => 1,
            _ => return length,
        };
        let blanks = rest[marker..].iter().take_while(|&&byte| is_blank(byte)).count();
        if blanks == 0 {
            return length;
        }
        length += marker + blanks;
    }
}

fn is_inside_item(text: &[u8], lines: &Lines, range: Range<usize>, indent: usize) -> bool {
    range.into_iter().all(|line| {
        let (content, _) = split_ending(&text[lines.range(line)]);
        let blanks = content.iter().take_while(|&&byte| is_blank(byte)).count();
        blanks >= indent || blanks == content.len()
    })
}

fn quote_prefix(line: &[u8], most: usize) -> (usize, usize) {
    let blanks = |from: usize| from + line[from..].iter().take_while(|&&byte| is_blank(byte)).count();
    let mut depth = 0;
    let mut end = blanks(0);
    while depth < most && line.get(end) == Some(&b'>') {
        depth += 1;
        end = blanks(end + 1);
    }
    (depth, end)
}

fn starts_block(rest: &[u8]) -> bool {
    let digits = rest.iter().take_while(|byte| byte.is_ascii_digit()).count();
    match rest {
        [b'#' | b'<', ..] | [b'`', b'`', b'`', ..] | [b'~', b'~', b'~', ..] => true,
        [b'-' | b'+' | b'*', b' ' | b'\t', ..] => true,
        _ => digits > 0 && matches!(rest[digits..], [b'.' | b')', b' ' | b'\t', ..]),
    }
}

fn quoted_formula(
    text: &[u8],
    lines: &Lines,
    start: usize,
    mark: &[u8],
    depth: usize,
    indent: usize,
) -> Option<BlockFormula> {
    let first = lines.range(start);
    let (content, ending) = split_ending(&text[first.clone()]);
    let mut latex = content[indent + 2..].to_vec();
    latex.extend_from_slice(ending);
    let mut is_blank_before = false;
    for line in start + 1..lines.count() {
        let range = lines.range(line);
        let (content, ending) = split_ending(&text[range.clone()]);
        let (found, prefix) = quote_prefix(content, depth);
        let rest = &content[prefix..];
        let is_blank_line = is_blank_text(rest);
        let is_outside = found < depth && (is_blank_line || is_blank_before || starts_block(rest));
        if lines.is_fenced[line] || is_outside || rest.starts_with(b"\\[") || latex.len() > 3 * LONGEST_BLOCK_FORMULA {
            return None;
        }
        is_blank_before = is_blank_line;
        if let Some(close) = find_unescaped(rest, 0, mark) {
            if !is_blank_text(&rest[close + mark.len()..]) {
                return None;
            }
            latex.extend_from_slice(&rest[..close]);
            return Some(BlockFormula {
                indent,
                latex: 0..0,
                quoted: Some(latex),
                ending: range.end - ending.len()..range.end,
                next_line: line + 1,
            });
        }
        latex.extend_from_slice(rest);
        latex.extend_from_slice(ending);
    }
    None
}

fn hidden_ranges(text: &[u8], lines: &Lines) -> Vec<Range<usize>> {
    let mut hidden = Vec::new();
    if !text.iter().any(|&byte| byte == b'`' || byte == b'<') {
        return hidden;
    }
    let mut chunk = Chunk::default();
    let mut unclosed = [0; 3];
    let mut from = 0;
    let mut blocks = Formulas::default();
    for line in 0..lines.count() {
        let range = lines.range(line);
        if lines.is_fenced[line] || lines.is_indented_code[line] {
            continue;
        }
        let first = range.start + quote_prefix(&text[range.clone()], usize::MAX).1;
        if from <= range.start
            && has_formula_mark(&text[range.clone()])
            && let Some(formula) = blocks.block_formula(text, lines, line)
            && formula.quoted.as_deref().unwrap_or(&text[formula.latex.clone()]).contains(&b'`')
        {
            from = formula.ending.start;
            continue;
        }
        let (content, _) = split_ending(&text[range.clone()]);
        let has_ticks = content.contains(&b'`');
        let mut closer = None;
        let mut last_ticks = None;
        let mut index = from.max(range.start);
        while index < range.end {
            let byte = text[index];
            if has_ticks
                && matches!(byte, b'$' | b'\\')
                && let Some(end) = formula_with_ticks(content, index - range.start, &mut closer, &mut last_ticks)
            {
                index = range.start + end;
                continue;
            }
            if byte == b'\\' {
                index += 2;
                continue;
            }
            if byte != b'`' && byte != b'<' {
                index += 1;
                continue;
            }
            if chunk.end <= index {
                chunk = Chunk::read(text, lines, line);
            }
            let end = if byte == b'`' {
                let length = text[index..].iter().take_while(|&&byte| byte == b'`').count();
                let next = chunk.ticks.partition_point(|&run| run <= (length, index));
                let close = chunk.ticks.get(next).filter(|run| run.0 == length);
                let end = close.map(|&(_, start)| start + length);
                if let Some(end) = end {
                    let body = &text[index + length..end - length];
                    let nested = body.iter().position(|&byte| byte == b'`')
                        .is_some_and(|at| is_alone(text, index + length + at));
                    if body.contains(&b'\n') || nested {
                        hidden.push(index..end);
                    }
                }
                end.unwrap_or(index + length)
            } else {
                let rest = &text[index + 1..];
                let element = if rest.starts_with(b"!--") {
                    Some((0, &b"-->"[..]))
                } else {
                    [&b"pre"[..], b"code"]
                        .iter()
                        .position(|name| opens_element(rest, name))
                        .map(|found| (1 + found, if found == 0 { &b"</pre"[..] } else { &b"</code"[..] }))
                };
                let mut end = index + 1;
                if let Some((kind, closing)) = element {
                    let is_block = index == first && kind != 2;
                    let last = if is_block { text.len() } else { chunk.end };
                    if last > unclosed[kind] {
                        let close = text[index + 2..last]
                            .windows(closing.len())
                            .position(|part| part.eq_ignore_ascii_case(closing));
                        match close {
                            Some(close) => {
                                end = index + 2 + close + closing.len();
                                hidden.push(index..end);
                            }
                            None => unclosed[kind] = last,
                        }
                    }
                }
                end
            };
            index = end;
        }
        from = index;
    }
    hidden
}

fn formula_with_ticks(
    line: &[u8],
    at: usize,
    closer: &mut Option<Option<usize>>,
    last_ticks: &mut Option<Vec<(usize, usize)>>,
) -> Option<usize> {
    if !is_alone(line, at) {
        return None;
    }
    let next = at + 1;
    let (body, end) = match line.get(at)? {
        b'$' if !is_digit(line, next) => find_double_dollars(line, next).or_else(|| find_dollars(line, next))?,
        b'\\' if is_mark(line, next, b"(") => {
            if closer.is_none_or(|found| found.is_some_and(|found| found < at + 2)) {
                *closer = Some(find_unescaped(line, at + 2, b"\\)"));
            }
            let close = (*closer)??;
            (at + 2..close, close + 2)
        }
        _ => return None,
    };
    let latex = &line[body.clone()];
    let is_formula = latex.len() <= 3 * LONGEST_INLINE_FORMULA
        && latex.contains(&b'`')
        && utf16_length(latex) <= LONGEST_INLINE_FORMULA
        && !cuts_code_span(line, &body, last_ticks);
    is_formula.then_some(end)
}

fn opens_element(rest: &[u8], name: &[u8]) -> bool {
    rest.get(..name.len()).is_some_and(|found| found.eq_ignore_ascii_case(name))
        && matches!(rest.get(name.len()), None | Some(b'>' | b'/' | b' ' | b'\t' | b'\r' | b'\n'))
}

#[derive(Default)]
struct Chunk {
    end: usize,
    ticks: Vec<(usize, usize)>,
}

impl Chunk {
    fn read(text: &[u8], lines: &Lines, start: usize) -> Self {
        let first = lines.range(start);
        let (depth, prefix) = quote_prefix(&text[first.clone()], usize::MAX);
        let mut end = first.end;
        if text.get(first.start + prefix) != Some(&b'#') {
            for line in start + 1..lines.count() {
                let range = lines.range(line);
                let (found, prefix) = quote_prefix(&text[range.clone()], usize::MAX);
                if lines.is_fenced[line] || found > depth || ends_paragraph(&text[range.start + prefix..range.end]) {
                    break;
                }
                end = range.end;
            }
        }
        let mut ticks = Vec::new();
        let mut index = first.start;
        while index < end {
            let length = text[index..end].iter().take_while(|&&byte| byte == b'`').count();
            if length > 0 {
                ticks.push((length, index));
            }
            index += length.max(1);
        }
        ticks.sort_unstable();
        Self { end, ticks }
    }
}

fn ends_paragraph(rest: &[u8]) -> bool {
    let is_rule = matches!(rest.first(), Some(b'-' | b'=' | b'*' | b'_'))
        && rest.iter().all(|&byte| byte == rest[0] || byte.is_ascii_whitespace());
    let digits = rest.iter().take_while(|byte| byte.is_ascii_digit()).count();
    is_blank_text(rest)
        || is_rule
        || matches!(rest, [b'#' | b'|', ..] | [b'`', b'`', b'`', ..] | [b'~', b'~', b'~', ..])
        || matches!(rest, [b'-' | b'+' | b'*', b' ' | b'\t', ..])
        || digits > 0 && matches!(rest[digits..], [b'.' | b')', b' ' | b'\t', ..])
}

fn ends_address(rest: &[u8]) -> bool {
    let rest = match rest {
        [b'.' | b',' | b';' | b':' | b'!' | b'?', rest @ ..] => rest,
        _ => rest,
    };
    matches!(rest.first(), None | Some(b' ' | b'\t' | b'|' | b'`' | 0x80..))
}

fn find_dollars(text: &[u8], start: usize) -> Option<(Range<usize>, usize)> {
    let first = letter_at(text, start)?;
    if first.is_whitespace() || is_mark(text, start, b"$") {
        return None;
    }
    let close = find_unescaped(text, start, b"$")?;
    let is_price = is_digit(text, start) && is_digit(text, close + 1);
    (!is_price && !is_space_before(text, close)).then_some((start..close, close + 1))
}

fn find_double_dollars(text: &[u8], second: usize) -> Option<(Range<usize>, usize)> {
    if !is_mark(text, second, b"$") {
        return None;
    }
    let (body, end) = find_dollars(text, second + 1)?;
    is_mark(text, end, b"$").then_some((body, end + 1))
}

fn find_closer(text: &[u8], lines: &Lines, start: usize, mark: &[u8], longest: usize) -> Closer {
    let mut closer = Closer { line: lines.count(), end: 0, start, following: Vec::new() };
    for line in start + 1..lines.count() {
        let range = lines.range(line);
        let (content, _) = split_ending(&text[range.clone()]);
        let close = match lines.is_fenced[line] {
            true => None,
            false => match find_unescaped(content, 0, mark) {
                None => continue,
                close => close.filter(|&close| is_blank_text(&content[close + mark.len()..])),
            },
        };
        closer.line = line;
        if let Some(close) = close {
            closer.end = range.start + close;
            closer.following = following(text, lines, start..line, closer.end, longest);
        }
        break;
    }
    closer
}

fn following(text: &[u8], lines: &Lines, range: Range<usize>, end: usize, longest: usize) -> Vec<Option<usize>> {
    let mut following = vec![None; range.len() + 1];
    let mut length = 0;
    let mut gap = 0;
    for line in (range.start..=range.end).rev() {
        if length > longest {
            break;
        }
        let place = lines.range(line);
        let part = &text[place.start..place.end.min(end)];
        let written = without_blank_ends(part);
        if written.is_empty() {
            if length > 0 {
                gap += utf16_length(part);
            }
            continue;
        }
        following[line - range.start] = Some(length);
        let blank: usize =
            letters::letters(part).take_while(|&letter| letters::is_blank(letter)).map(char::len_utf8).sum();
        length += gap
            + match length {
                0 => utf16_length(written),
                _ => utf16_length(&part[blank..]),
            };
        gap = utf16_length(&part[..blank]);
    }
    following
}
