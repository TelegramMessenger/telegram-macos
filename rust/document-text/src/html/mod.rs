mod css;
mod apple;
mod element;
mod images;
mod list;
mod numbered;
mod office;
mod output;
mod slack;
mod gutters;
mod tags;
mod tasks;
mod selects;
mod tree;
mod word;
mod forms;

use element::{BREAKING, CONTAINER, DROPPED, Element, GRID, HIDDEN, LINE, PART, SPECIAL, VOID};
use output::Output;
use tags::{Found, Tags, decoded};
use tree::Tree;

use crate::{
    Refused, Span,
    letters::contains,
    names::{Place, long_reference, reference},
    utf8,
};
use telegram_emoji_glyphs::is_emoji_sequence;

pub mod style {
    pub const BOLD: u8 = 0x1;
    pub const ITALIC: u8 = 0x2;
    pub const UNDERLINE: u8 = 0x4;
    pub const STRIKETHROUGH: u8 = 0x8;
    pub(super) const LASTING: u8 = 0xf;
    pub(super) const PREFORMATTED: u8 = 0x10;
    pub(super) const NOT_DISPLAYED: u8 = 0x20;
    pub(super) const PRE_LINE: u8 = 0x40;
    pub(super) const INVISIBLE: u8 = 0x80;
    pub(super) const HIDDEN: u8 = NOT_DISPLAYED | INVISIBLE;
}

pub struct Run {
    pub location: u32,
    pub length: u32,
    pub style: u8,
    pub link: Option<Span>,
}

pub struct Html {
    pub text: Vec<u8>,
    pub runs: Vec<Run>,
    pub links: Vec<u8>,
}

struct Limits {
    bytes: usize,
    units: usize,
    runs: usize,
}

const SANITIZED: Limits = Limits { bytes: 2_097_152, units: 400_000, runs: 20_000 };
const WHOLE: Limits = Limits { bytes: 64 << 20, units: 1 << 20, runs: MOST_RUNS };
const MOST_RUNS: usize = 16_384;
const MOST_TAGS: usize = 8_000;
const OBJECT: &[u8] = "\u{fffc}".as_bytes();
const COPIED_LINE_BREAK: &[u8] = b"Apple-interchange-newline";

pub fn read(data: &[u8], is_sanitized: bool, ask: impl FnMut(&[u8]) -> bool) -> Option<Html> {
    let limits = if is_sanitized { &SANITIZED } else { &WHOLE };
    if data.is_empty() || data.len() > limits.bytes {
        return None;
    }
    let bytes = utf8(data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data))?;
    let mut reader = Reader {
        bytes,
        tags: Tags::new(bytes, is_sanitized, ask),
        tree: Tree::new(Output::new(limits, bytes.len())),
        count: 0,
        reversed: None,
        word_level: 1,
        choice: None,
    };
    let html = reader.read().and_then(|()| reader.finish()).ok()?;
    let is_accepted = html.runs.len() <= MOST_RUNS && !(is_sanitized && contains(&html.text, OBJECT));
    is_accepted.then_some(html)
}

fn after_cr(bytes: &[u8], start: usize) -> usize {
    start + 1 + usize::from(bytes.get(start + 1) == Some(&b'\n'))
}

fn is_space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\n' | b'\t' | b'\r' | b'\x0c')
}

fn is_name_byte(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'-' || byte == b':'
}

fn text_end(bytes: &[u8], start: usize, is_pre: bool) -> usize {
    const LANES: usize = 16;
    let is_mark = |byte: u8| (byte == b'<') | (byte == b'&');
    let is_stop = |byte: u8| is_mark(byte) | (byte == b'\r') | (byte == b'\n') | (byte == b'\t') | (byte == b'\x0c');
    let stops = |byte: u8, next: u8| {
        let is_last_space = (byte == b' ') & (is_stop(next) | (next == b' '));
        is_mark(byte) | (!is_pre & (is_stop(byte) | is_last_space))
    };
    let mut end = start;
    while let Some(part) = bytes.get(end..end + LANES + 1) {
        let pairs = part.iter().zip(&part[1..]);
        if pairs.fold(false, |any, (&byte, &next)| any | stops(byte, next)) {
            break;
        }
        end += LANES;
    }
    while let Some(&byte) = bytes.get(end) {
        if stops(byte, bytes.get(end + 1).copied().unwrap_or(b' ')) {
            break;
        }
        end += 1;
    }
    end
}

struct Reader<'a, Ask> {
    bytes: &'a [u8],
    tags: Tags<'a, Ask>,
    tree: Tree<'a, 'static>,
    count: usize,
    reversed: Option<std::collections::BTreeMap<usize, i32>>,
    word_level: usize,
    choice: Option<selects::Choice>,
}

impl<'a, Ask: FnMut(&[u8]) -> bool> Reader<'a, Ask> {
    fn read(&mut self) -> Result<(), Refused> {
        let mut index = 0;
        while let Some(&byte) = self.bytes.get(index) {
            if byte == b'<' && self.tags.can_close {
                if let Some(end) = self.tags.markup_end(index) {
                    index = end;
                    continue;
                }
                if let Some(found) = self.tags.read(index, &mut self.tree.output.links) {
                    index = self.tag(found, index)?;
                    continue;
                }
            }
            index = self.text(byte, index)?;
        }
        Ok(())
    }

    fn tag(&mut self, found: Found<'a>, start: usize) -> Result<usize, Refused> {
        let Found { mut tag, is_closing, end } = found;
        if !is_closing && !tag.has(VOID) {
            let raw = &self.bytes[start..end];
            if let Some(level) = word::level(raw) {
                self.word_level = level;
            }
            if word::is_label(raw)
                && let Some(after) = self.word_label(&tag, end)?
            {
                return Ok(after);
            }
            if let Some(count) = word::tabs(raw)
                && let Some(after) = self.word_tabs(&tag, end, count)?
            {
                return Ok(after);
            }
        }
        let tree = &mut self.tree;
        let element = tag.name.element;
        self.count += 1;
        if self.count > MOST_TAGS {
            return Err(Refused);
        }
        if tag.has(HIDDEN) {
            return Ok(match is_closing || tag.has(VOID) {
                true => end,
                false => self.tags.hidden_end(&tag, end, &mut tree.output.links),
            });
        }
        if tag.has(DROPPED) {
            if let Some(alt) = tag.alt.filter(|_| !tag.is_hidden) {
                match slack::emoji(&self.bytes[start..end]) {
                    Some(emoji) => self.picture(&emoji, &tag)?,
                    None => match images::formula(&self.bytes[start..end], &decoded(alt)) {
                        Some(formula) => self.picture(&formula, &tag)?,
                        None => self.emoji(&decoded(alt), &tag)?,
                    },
                }
            }
            if let Some(is_checked) = tag.checkbox.filter(|_| !tag.is_hidden && !is_closing) {
                self.checkbox(is_checked, &tag)?;
            }
            return Ok(end);
        }
        if !is_closing
            && tag.name.written.eq_ignore_ascii_case(b"textarea")
            && let Some((text, after)) = forms::textarea(self.bytes, end)
        {
            self.literal(&text, &tag)?;
            return Ok(after);
        }
        if element == Element::Br {
            tree.leave_grid()?;
            tree.reopen()?;
            if tag.flags(tree.style.flags) & style::HIDDEN == 0 {
                tree.flush_marker()?;
                let is_copied =
                    self.bytes[start..end].windows(COPIED_LINE_BREAK.len()).any(|part| part == COPIED_LINE_BREAK);
                tree.output.is_started |= tree.style.has(style::PREFORMATTED) && !is_copied;
                tree.output.push_line(!is_copied)?;
            }
            return Ok(end);
        }
        if !is_closing
            && !tag.has(VOID)
            && let Some((filler, after)) = apple::filler(self.bytes, tag.name.written, start, end)
        {
            if tag.flags(tree.style.flags) & style::HIDDEN == 0 {
                if tree.has_unfinished() {
                    tree.reopen()?;
                }
                tree.flush_marker()?;
                tree.output.push(tree.style, filler.text().as_bytes(), true)?;
            }
            return Ok(after);
        }
        if !is_closing
            && element != Element::Br
            && slack::is_paragraph_break(&self.bytes[start..end])
            && tag.flags(tree.style.flags) & style::HIDDEN == 0
        {
            tree.flush_marker()?;
            tree.output.push_line(false)?;
            tree.output.push_line(true)?;
        }
        if is_closing {
            if element == Element::Select {
                self.choice = None;
            }
            if !tag.has(VOID) {
                tree.close(&tag)?;
            }
            return Ok(end);
        }
        if let Some(after) = office::paragraph_mark(self.bytes, tag.name.written, start, end) {
            return Ok(after);
        }
        if element == Element::Div
            && let Some(is_checked) = tasks::box_item(&self.bytes[start..end])
        {
            self.checkbox(is_checked, &tag)?;
            return Ok(self.tags.hidden_end(&tag, end, &mut self.tree.output.links));
        }
        let is_part = tag.has(PART);
        if is_part && !tree.is_inside(|open| open.name.element == Element::Table)
            || element == Element::Select && tree.close_select()?
        {
            return Ok(end);
        }
        tree.prepare(&tag)?;
        if element != Element::Table && !is_part {
            tree.leave_grid()?;
        }
        if !tag.has(SPECIAL) || matches!(element, Element::Button | Element::Select) {
            tree.reopen()?;
        }
        if tag.display == css::Display::InlineFlow && !is_part && element != Element::Table {
            tag.traits &= !BREAKING;
        }
        let aria_box = tasks::aria_box(&self.bytes[start..end]).filter(|_| element != Element::Li);
        tag.traits |= tree.display_traits(&tag);
        if tag.has(BREAKING | LINE) && tag.flags(tree.style.flags) & style::HIDDEN == 0 {
            if matches!(element, Element::Ol | Element::Ul) {
                tree.flush_marker()?;
            }
            tree.output.push_line(false)?;
        }
        if tag.has(VOID) {
            return Ok(end);
        }
        if tag.reversed && tag.ordinal.is_none() {
            let counts = self.reversed.get_or_insert_with(|| list::reversed_counts(self.bytes, start));
            tag.ordinal = counts.get(&start).copied();
        }
        if element == Element::Ul && tasks::is_to_do_list(&self.bytes[start..end]) {
            tag.marker.get_or_insert(list::Marker::None);
        }
        match element {
            Element::Select => self.choice = selects::Choice::new(self.bytes, start, end),
            Element::Option => tag.is_hidden |= self.choice.as_mut().is_some_and(|choice| !choice.shows_next()),
            _ => {}
        }
        tag.indent = slack::indent(element, &self.bytes[start..end]);
        tree.open(tag)?;
        if element == Element::Li
            && let Some((is_checked, level)) = tasks::list_item(&self.bytes[start..end])
        {
            tree.mark_task(is_checked, level);
        }
        if element == Element::Div
            && let Some(is_checked) = tasks::action_item(&self.bytes[start..end])
        {
            self.checkbox(is_checked, &tag)?;
        } else if let Some(is_checked) = aria_box {
            self.checkbox(is_checked, &tag)?;
        }
        Ok(match element {
            Element::Pre => self.after_first_line_end(end),
            _ => end,
        })
    }

    fn word_label(&mut self, tag: &tags::Tag<'a>, start: usize) -> Result<Option<usize>, Refused> {
        let Some((raw, after)) = self.tags.inner_text(tag.name.written, start, word::LONGEST_LABEL * 16) else {
            return Ok(None);
        };
        let Some(label) = word::label(&decoded(&raw), self.word_level) else { return Ok(None) };
        let tree = &mut self.tree;
        if tag.flags(tree.style.flags) & style::HIDDEN != 0 || tree.style.has(style::HIDDEN) {
            return Ok(Some(after));
        }
        if tree.has_unfinished() {
            tree.reopen()?;
        }
        tree.flush_marker()?;
        tree.output.push(tree.style, label.as_bytes(), true)?;
        Ok(Some(after))
    }

    fn word_tabs(&mut self, tag: &tags::Tag<'a>, start: usize, count: usize) -> Result<Option<usize>, Refused> {
        let Some((raw, after)) = self.tags.inner_text(tag.name.written, start, word::LONGEST_LABEL * 16) else {
            return Ok(None);
        };
        if !str::from_utf8(&decoded(&raw)).is_ok_and(word::is_filler) {
            return Ok(None);
        }
        let tree = &mut self.tree;
        if tag.flags(tree.style.flags) & style::HIDDEN != 0 || tree.style.has(style::HIDDEN) {
            return Ok(Some(after));
        }
        if tree.has_unfinished() {
            tree.reopen()?;
        }
        tree.flush_marker()?;
        tree.output.push(tree.style, "\t".repeat(count).as_bytes(), true)?;
        Ok(Some(after))
    }

    fn after_first_line_end(&self, start: usize) -> usize {
        match self.bytes.get(start) {
            Some(b'\n') => start + 1,
            Some(b'\r') => after_cr(self.bytes, start),
            Some(b'&') => match reference(self.bytes, start, Place::Text) {
                Some(('\n', end)) => end,
                _ => start,
            },
            _ => start,
        }
    }

    fn emoji(&mut self, alt: &[u8], tag: &tags::Tag<'_>) -> Result<(), Refused> {
        let Ok(alt) = str::from_utf8(alt) else { return Ok(()) };
        if !is_emoji_sequence(alt) {
            return Ok(());
        }
        self.picture(alt, tag)
    }

    fn picture(&mut self, text: &str, tag: &tags::Tag<'_>) -> Result<(), Refused> {
        let tree = &mut self.tree;
        if tree.last().is_some_and(|tag| tag.has(GRID)) {
            tree.leave_grid()?;
        }
        if tree.has_unfinished() {
            tree.reopen()?;
        }
        if tag.flags(tree.style.flags) & style::HIDDEN != 0 {
            return Ok(());
        }
        tree.flush_marker()?;
        let mut visible = tree.style;
        visible.flags &= !style::INVISIBLE;
        tree.output.push(visible, text.as_bytes(), true)
    }

    fn literal(&mut self, text: &[u8], tag: &tags::Tag<'_>) -> Result<(), Refused> {
        let tree = &mut self.tree;
        if tree.last().is_some_and(|tag| tag.has(GRID)) {
            tree.leave_grid()?;
        }
        if tree.has_unfinished() {
            tree.reopen()?;
        }
        if tag.flags(tree.style.flags) & style::HIDDEN != 0 || text.is_empty() {
            return Ok(());
        }
        tree.flush_marker()?;
        tree.output.push(tree.style, text, true)
    }

    fn checkbox(&mut self, is_checked: bool, tag: &tags::Tag<'_>) -> Result<(), Refused> {
        let tree = &mut self.tree;
        if tree.last().is_some_and(|tag| tag.has(GRID)) {
            tree.leave_grid()?;
        }
        if tree.has_unfinished() {
            tree.reopen()?;
        }
        if tag.flags(tree.style.flags) & style::HIDDEN != 0 {
            return Ok(());
        }
        if tag.checkbox.is_some() && tree.task_label(is_checked) {
            return Ok(());
        }
        tree.flush_marker()?;
        tree.output.push(tree.style, if is_checked { "\u{2611}" } else { "\u{2610}" }.as_bytes(), true)?;
        tree.output.push_space(tree.style);
        Ok(())
    }

    fn text(&mut self, first: u8, start: usize) -> Result<usize, Refused> {
        let tree = &mut self.tree;
        let is_blank = is_space(first);
        let is_in_container = tree.last().is_some_and(|tag| tag.has(CONTAINER));
        let mut is_pre = tree.style.has(style::PREFORMATTED) && !is_in_container;
        if !is_blank && tree.last().is_some_and(|tag| tag.has(GRID)) {
            tree.leave_grid()?;
            is_pre = tree.style.has(style::PREFORMATTED);
        }
        let preserved_break = !is_in_container && tree.style.has(style::PRE_LINE) && matches!(first, b'\r' | b'\n');
        if tree.has_unfinished() && (is_pre || preserved_break || !is_blank) {
            tree.reopen()?;
            is_pre = tree.style.has(style::PREFORMATTED);
        }
        if (is_pre || preserved_break || !is_blank) && !tree.style.has(style::HIDDEN) {
            tree.flush_marker()?;
        }
        let pre_line = !is_pre && !is_in_container && tree.style.has(style::PRE_LINE);
        if pre_line && matches!(first, b'\r' | b'\n') {
            tree.output.push(tree.style, b"\n", true)?;
            return Ok(if first == b'\r' { after_cr(self.bytes, start) } else { start + 1 });
        }
        if first == b'&'
            && let Some((decoded, end)) = long_reference(self.bytes, start)
        {
            if !is_pre && !(pre_line && decoded == "\n") && decoded.bytes().all(is_space) {
                tree.output.push_space(tree.style);
            } else {
                tree.output.push(tree.style, decoded.as_bytes(), true)?;
            }
            return Ok(end);
        }
        if first == b'&'
            && let Some((letter, end)) = reference(self.bytes, start, Place::Text)
        {
            if pre_line && letter == '\n' {
                tree.output.push(tree.style, b"\n", true)?;
            } else if !is_pre && u8::try_from(letter).is_ok_and(is_space) {
                tree.output.push_space(tree.style);
            } else {
                tree.output.push(tree.style, letter.encode_utf8(&mut [0; 4]).as_bytes(), true)?;
            }
            return Ok(end);
        }
        if !is_pre && is_blank {
            tree.output.push_space(tree.style);
            return Ok(if first == b'\r' { after_cr(self.bytes, start) } else { start + 1 });
        }
        let end = text_end(self.bytes, start + 1, tree.style.has(style::PREFORMATTED));
        tree.output.push(tree.style, &self.bytes[start..end], false)?;
        Ok(end)
    }

    fn finish(mut self) -> Result<Html, Refused> {
        self.tree.flush_marker()?;
        let ends_line = self.tree.is_inside(|tag| tag.has(BREAKING));
        self.tree.output.finish(self.tree.style, ends_line)
    }
}
