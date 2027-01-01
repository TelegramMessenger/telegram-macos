#![forbid(unsafe_code)]

use std::cmp::Reverse;
use std::collections::{BTreeSet, BinaryHeap};
use std::ops::Range;

pub mod outgoing;

const CR: u16 = 13;
const LF: u16 = 10;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Style {
    Bold,
    Italic,
    Underline,
    Strikethrough,
    InlineCode,
    Spoiler,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Format {
    Style(Style),
    Link { equality_key: usize },
    Emoji,
    Quote,
    Pre,
    Ignored,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Mark {
    pub range: Range<isize>,
    pub format: Format,
}

impl Mark {
    fn clipped(&self, range: &Range<usize>) -> Range<usize> {
        let start = (self.range.start.max(0) as usize).max(range.start);
        let end = (self.range.end.max(0) as usize).min(range.end);
        start..end
    }
}

#[derive(Debug, Eq, PartialEq)]
pub struct Emoji {
    pub mark: usize,
    pub alt_text: Range<usize>,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Run {
    pub text: Range<usize>,
    pub flags: u8,
    pub link: Option<usize>,
    pub emoji: Option<Emoji>,
}

#[derive(Debug, Eq, PartialEq)]
pub enum Block {
    Quote { text: Range<usize>, mark: usize, children: Range<usize> },
    Code { text: Range<usize>, mark: usize },
    Paragraph { text: Range<usize>, runs: Range<usize> },
}

#[derive(Default, Debug, Eq, PartialEq)]
pub struct Draft {
    pub blocks: Vec<Block>,
    pub runs: Vec<Run>,
}

#[derive(Default)]
struct Spans {
    pending: Vec<(usize, usize, usize)>,
    crossing: BinaryHeap<Reverse<(usize, usize)>>,
}

impl Run {
    pub fn has(&self, style: Style) -> bool {
        self.flags & (1 << style as u8) != 0
    }
}

impl Spans {
    fn split(
        &mut self,
        text: &[u16],
        range: Range<usize>,
        content: Range<usize>,
        mut emit: impl FnMut(Range<usize>, Option<usize>),
    ) {
        let mut cursor = range.start;
        let mut gap = |end: usize, block: Option<(usize, usize)>| {
            let mut rest = cursor..end;
            if cursor != range.start
                && block.is_none()
                && text[rest.clone()] == [CR]
                && text.get(end) == Some(&LF)
            {
                return;
            }
            if cursor != range.start {
                rest.start += match &text[rest.clone()] {
                    [CR, LF, ..] => 2,
                    [LF, ..] => 1,
                    _ => 0,
                };
            }
            let starts_line = cursor == range.start || rest.start != cursor;
            let ends_line = block.is_some() && !rest.is_empty() && text[end - 1] == LF;
            if ends_line {
                rest.end -= 1;
            }
            if !rest.is_empty() || starts_line && (ends_line || block.is_none()) {
                emit(rest, None);
            }
            if let Some((index, stop)) = block {
                emit(end..stop, Some(index));
                cursor = stop;
            }
        };
        let Range { start: first, end: last } = content;
        if first < last {
            while let Some(&(start, index, end)) = self.pending.last() {
                if start > first {
                    break;
                }
                self.pending.pop();
                self.crossing.push(Reverse((index, end)));
            }
            let mut next = first;
            while let Some(&Reverse((index, end))) = self.crossing.peek() {
                if end > first {
                    next = end.min(last);
                    gap(first, Some((index, next)));
                    break;
                }
                self.crossing.pop();
            }
            while let Some(&(start, index, end)) = self.pending.last() {
                if start >= last {
                    break;
                }
                self.pending.pop();
                if end > last {
                    self.crossing.push(Reverse((index, end)));
                }
                if start >= next {
                    next = end.min(last);
                    gap(start, Some((index, next)));
                }
            }
        }
        gap(range.end, None);
    }
}

#[derive(Default)]
struct Styles {
    changes: Vec<(usize, usize, bool)>,
    counts: [usize; 6],
    links: BTreeSet<usize>,
    emojis: BTreeSet<usize>,
}

impl Styles {
    fn advance(&mut self, marks: &[Mark], at: usize) {
        while let Some(&(position, index, add)) = self.changes.last() {
            if position > at {
                break;
            }
            self.changes.pop();
            let set = match marks[index].format {
                Format::Link { .. } => &mut self.links,
                Format::Emoji => &mut self.emojis,
                Format::Style(style) => {
                    let count = &mut self.counts[style as usize];
                    if add {
                        *count += 1;
                    } else {
                        *count -= 1;
                    }
                    continue;
                }
                _ => continue,
            };
            if add {
                set.insert(index);
            } else {
                set.remove(&index);
            }
        }
    }

    fn paragraphs(&mut self, text: &[u16], marks: &[Mark], segment: Range<usize>, draft: &mut Draft) {
        let mut start = segment.start;
        loop {
            let end = text[start..segment.end].iter().position(|&c| c == LF).map_or(segment.end, |n| start + n);
            let begin = draft.runs.len();
            let mut at = start;
            while at < end {
                self.advance(marks, at);
                let stop = self.changes.last().map_or(end, |c| c.0.min(end));
                let mut flags = 0;
                for (bit, count) in self.counts.iter().enumerate() {
                    if *count > 0 {
                        flags |= 1 << bit;
                    }
                }
                let link = self.links.last().copied();
                let emoji = self.emojis.last().map(|&mark| Emoji { mark, alt_text: marks[mark].clipped(&segment) });
                let key = |i: usize| marks[i].format;
                if let Some(prev) = draft.runs.last_mut()
                    && at != start
                    && prev.flags == flags
                    && prev.emoji == emoji
                    && prev.link.map(key) == link.map(key)
                {
                    prev.text.end = stop;
                } else {
                    draft.runs.push(Run { text: at..stop, flags, link, emoji });
                }
                at = stop;
            }
            draft.blocks.push(Block::Paragraph { text: start..end, runs: begin..draft.runs.len() });
            if end == segment.end {
                break;
            }
            start = end + 1;
        }
    }
}

fn trim_newlines(text: &[u16], mut range: Range<usize>) -> Range<usize> {
    while !range.is_empty() && text[range.start] == LF {
        range.start += 1;
    }
    while !range.is_empty() && text[range.end - 1] == LF {
        range.end -= 1;
    }
    range
}

fn newline_runs(text: &[u16]) -> Vec<Range<usize>> {
    let mut runs = Vec::new();
    let mut i = 0;
    while i < text.len() {
        if text[i] == LF {
            let start = i;
            while i < text.len() && text[i] == LF {
                i += 1;
            }
            runs.push(start..i);
        } else {
            i += 1;
        }
    }
    runs
}

pub fn convert(text: &[u16], marks: &[Mark]) -> Draft {
    let mut quotes = Spans::default();
    let mut code = Spans::default();
    let mut styles = Styles::default();
    let content = trim_newlines(text, 0..text.len());
    let mut trim_budget = content.len();
    let mut newlines = None;
    for (index, mark) in marks.iter().enumerate() {
        match mark.format {
            Format::Quote | Format::Pre => {
                let mut r = mark.clipped(&content);
                if r.is_empty() {
                    continue;
                }
                if trim_budget > 0 {
                    let trimmed = trim_newlines(text, r.clone());
                    trim_budget = trim_budget.saturating_sub(r.len() - trimmed.len());
                    r = trimmed;
                } else {
                    let runs = newlines.get_or_insert_with(|| newline_runs(text));
                    if text[r.start] == LF {
                        r.start = runs[runs.partition_point(|n| n.end <= r.start)].end;
                    }
                    if text[r.end - 1] == LF {
                        r.end = runs[runs.partition_point(|n| n.end < r.end)].start;
                    }
                }
                if !r.is_empty() {
                    let spans = if mark.format == Format::Quote { &mut quotes } else { &mut code };
                    spans.pending.push((r.start, index, r.end));
                }
            }
            Format::Ignored => (),
            _ => {
                let r = mark.clipped(&(0..text.len()));
                if !r.is_empty() {
                    styles.changes.push((r.start, index, true));
                    styles.changes.push((r.end, index, false));
                }
            }
        }
    }
    quotes.pending.sort_unstable_by(|a, b| b.cmp(a));
    code.pending.sort_unstable_by(|a, b| b.cmp(a));
    styles.changes.sort_unstable_by(|a, b| b.cmp(a));
    let mut draft = Draft::default();
    quotes.split(text, 0..text.len(), content, |range, quote| {
        let parent = draft.blocks.len();
        if let Some(mark) = quote {
            draft.blocks.push(Block::Quote { text: range.clone(), mark, children: 0..0 });
        }
        let content = trim_newlines(text, range.clone());
        code.split(text, range, content, |text_range, pre| {
            if let Some(mark) = pre {
                draft.blocks.push(Block::Code { text: text_range, mark });
            } else {
                styles.paragraphs(text, marks, text_range, &mut draft);
            }
        });
        let end = draft.blocks.len();
        if quote.is_some()
            && let Block::Quote { children, .. } = &mut draft.blocks[parent]
        {
            *children = parent + 1..end;
        }
    });
    draft
}
