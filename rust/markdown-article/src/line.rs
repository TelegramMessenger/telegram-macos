use std::borrow::Cow;
use std::ops::Range;

use telegram_characters::joins_the_last;

use crate::article::{Content, Piece, Tag, Text, style as face};
use crate::letters::{is_all_blank, is_blank, lowercase};
use crate::message::Run;

const TAGS: usize = 32;

pub(crate) mod style {
    pub(crate) const EMPHASIS: u32 = 0x1;
    pub(crate) const STRONG: u32 = 0x2;
    pub(crate) const CODE: u32 = 0x4;
    pub(crate) const STRIKETHROUGH: u32 = 0x20;
    pub(crate) const SOFT_BREAK: u32 = 0x40;
    pub(crate) const HARD_BREAK: u32 = 0x80;
    pub(crate) const HTML: u32 = 0x100;
}

pub(crate) enum Directive {
    Open(Tag),
    Close(Tag),
    Break,
}

impl Directive {
    pub(crate) fn read(text: &str) -> Option<Self> {
        let text = lowercase(text.trim_matches(is_blank));
        let name = text.strip_prefix('<')?.strip_suffix('>')?;
        if matches!(name, "br" | "br/" | "br /") {
            return Some(Self::Break);
        }
        let (name, is_closed) = name.strip_prefix('/').map_or((name, false), |name| (name, true));
        let tag = match name {
            "u" => Tag::Underline,
            "sub" => Tag::Subscript,
            "sup" => Tag::Superscript,
            "mark" => Tag::Marked,
            _ => return None,
        };
        Some(if is_closed { Self::Close(tag) } else { Self::Open(tag) })
    }
}

fn markup_end(text: &str) -> Option<usize> {
    for (open, close) in [("<!--", "-->"), ("<![CDATA[", "]]>"), ("<?", "?>")] {
        if text.get(..open.len()).is_some_and(|prefix| prefix.eq_ignore_ascii_case(open)) {
            return text.find(close).map(|at| at + close.len());
        }
    }
    let mut quote = None;
    for (at, byte) in text.bytes().enumerate() {
        match (quote, byte) {
            (None, b'>') => return Some(at + 1),
            (None, b'\'' | b'"') => quote = Some(byte),
            (Some(end), _) if byte == end => quote = None,
            _ => {}
        }
    }
    None
}

pub(crate) fn each_tag<'a>(all: &'a str, run: Run<'a>) -> impl Iterator<Item = Run<'a>> {
    let has_tags = run.style & style::HTML != 0 && all[run.range.clone()].contains("><");
    let mut next = Some(run.range.start);
    std::iter::from_fn(move || {
        let start = next?;
        let end = run.range.end;
        next = if has_tags {
            markup_end(&all[start..end]).map(|length| start + length).filter(|&at| all[at..end].starts_with('<'))
        } else {
            None
        };
        Some(Run { range: start..next.unwrap_or(end), ..run })
    })
}

pub(crate) fn styles(run: u32) -> u8 {
    let styles = [
        (style::STRONG, face::BOLD),
        (style::EMPHASIS, face::ITALIC),
        (style::STRIKETHROUGH, face::STRIKETHROUGH),
        (style::CODE, face::FIXED),
    ];
    styles.into_iter().filter(|(bit, _)| run & bit != 0).fold(0, |all, (_, style)| all | style)
}

#[derive(Clone, Copy)]
pub(crate) struct Look {
    pub(crate) style: u32,
    pub(crate) link: Option<u32>,
}

pub(crate) enum Alone {
    Nothing,
    Formula(usize),
    Others,
}

pub(crate) struct Line<'a> {
    pub(crate) text: Text<'a>,
    pub(crate) alone: Alone,
    all: &'a str,
    last: Option<Range<usize>>,
    tags: Vec<Tag>,
    is_after_a_break: bool,
}

impl<'a> Line<'a> {
    pub(crate) fn new(all: &'a str) -> Self {
        let (text, tags) = (Text::default(), Vec::new());
        Self { text, alone: Alone::Nothing, all, last: None, tags, is_after_a_break: false }
    }

    pub(crate) fn obeys(&mut self, run: &Run) -> Option<bool> {
        let text = &self.all[run.range.clone()];
        let directive = if run.style & style::HTML != 0 { Directive::read(text) } else { None };
        match directive {
            None => {
                let is_after_a_break = std::mem::take(&mut self.is_after_a_break);
                return Some(is_after_a_break && run.style & style::SOFT_BREAK != 0 && text == " ");
            }
            Some(Directive::Break) => {
                self.is_after_a_break = true;
                self.push(Piece { tags: self.tags.clone(), ..Piece::plain("\n") }, None);
            }
            Some(Directive::Open(tag)) => self.tags.push(tag),
            Some(Directive::Close(tag)) => {
                if let Some(last) = self.tags.iter().rposition(|open| *open == tag) {
                    self.tags.remove(last);
                }
            }
        }
        (self.tags.len() <= TAGS).then_some(true)
    }

    pub(crate) fn add(&mut self, content: Content<'a>, range: Range<usize>, formula: Option<usize>, look: Look) {
        let is_a_break = look.style & style::HARD_BREAK != 0;
        self.alone = match (&self.alone, formula) {
            (Alone::Nothing, Some(formula)) => Alone::Formula(formula),
            (_, None) if is_a_break || is_all_blank(&self.all[range.clone()]) => {
                std::mem::replace(&mut self.alone, Alone::Nothing)
            }
            _ => Alone::Others,
        };
        let piece = if is_a_break {
            Piece::plain("\n")
        } else {
            Piece { content, style: styles(look.style), ..Piece::plain("") }
        };
        let is_from_the_text = formula.is_none() && (!is_a_break || self.all[range.clone()] == *"\n");
        self.push(Piece { link: look.link, tags: self.tags.clone(), ..piece }, is_from_the_text.then_some(range));
    }

    fn push(&mut self, piece: Piece<'a>, range: Option<Range<usize>>) {
        let last = self.text.pieces.last_mut().filter(|last| last.is_plain() && piece.is_plain());
        let (Some(Piece { content: Content::Words(last), .. }), Content::Words(words)) = (last, &piece.content) else {
            self.text.pieces.push(piece);
            self.last = range;
            return;
        };
        self.last = match (self.last.take(), range) {
            (Some(before), Some(after)) if before.end == after.start => Some(before.start..after.end),
            _ => None,
        };
        match self.last.clone() {
            Some(range) => *last = self.all[range].into(),
            None => last.to_mut().push_str(words),
        }
    }
}

fn mark_at_the_start(mut letters: impl Iterator<Item = char>) -> Option<(usize, bool)> {
    let mark = [letters.next()?, letters.next()?];
    let (length, is_done, next) = match (mark, letters.next()) {
        (['[', ']'], next) => (2, false, next),
        (['[', ' '], Some(']')) => (3, false, letters.next()),
        (['[', 'x' | 'X'], Some(']')) => (3, true, letters.next()),
        _ => return None,
    };
    next.is_none_or(char::is_whitespace).then_some((length, is_done))
}

impl<'a> Text<'a> {
    pub(crate) fn is_blank(&self) -> bool {
        self.pieces.iter().all(|piece| matches!(&piece.content, Content::Words(words) if is_all_blank(words)))
    }

    fn letters(&self) -> impl Iterator<Item = char> + Clone {
        self.pieces.iter().flat_map(|piece| match &piece.content {
            Content::Words(words) => words.chars(),
            Content::Formula(_) => "\u{fffc}".chars(),
        })
    }

    pub(crate) fn take_task(&mut self) -> Option<bool> {
        let mut letters = self.letters();
        let (length, is_done) = mark_at_the_start(letters.clone()).filter(|(length, _)| *length == 3)?;
        let count = match (letters.nth(length), letters.next()) {
            (None, _) => length,
            (Some('\r'), Some('\n')) => length + 2,
            (Some(separator), next) => {
                let control = separator.is_control() || matches!(separator, '\u{2028}' | '\u{2029}');
                if !control && next.is_some_and(joins_the_last) {
                    return None;
                }
                length + separator.len_utf8()
            }
        };
        drop(letters);
        self.drop_first(count);
        Some(is_done)
    }

    fn drop_first(&mut self, count: usize) {
        let mut left = count;
        let is_dropped = |piece: &Piece| {
            let length = piece.words().len();
            let is_whole = left > 0 && length <= left;
            left -= if is_whole { length } else { 0 };
            is_whole
        };
        let whole = self.pieces.iter().map(is_dropped).take_while(|&is_whole| is_whole).count();
        self.pieces.drain(..whole);
        if let Some(Piece { content: Content::Words(words), .. }) = self.pieces.first_mut().filter(|_| left > 0) {
            *words = match words {
                Cow::Borrowed(words) => words[left..].into(),
                Cow::Owned(words) => words.split_off(left).into(),
            };
        }
    }

    pub(crate) fn draw_a_box(&mut self) {
        let is_marked = mark_at_the_start(self.letters()).is_some();
        let Some(piece) = self.pieces.first_mut().filter(|_| is_marked) else { return };
        let is_open = |tag: &Tag| matches!(tag, Tag::Underline | Tag::Marked);
        if piece.link.is_some() || piece.style & face::FIXED != 0 || !piece.tags.iter().all(is_open) {
            return;
        }
        let Some((length, is_done)) = mark_at_the_start(piece.words().chars()) else { return };
        let mark = if is_done { '\u{2611}' } else { '\u{2610}' };
        piece.content = Content::Words(format!("{mark}{}", &piece.words()[length..]).into());
    }
}
