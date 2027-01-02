use std::{collections::BTreeMap, mem::take};

use super::{
    css::Display,
    element::{
        BREAKING, CELL, Element, FORMATTING, GRID, HEADING, ITEMS, LINE, Name, PART, SCOPE, SPECIAL, TABLE_ROW, VOID,
    },
    list::Marker,
    output::{Output, Style},
    style::{HIDDEN, INVISIBLE, NOT_DISPLAYED, PREFORMATTED},
    tags::{Tag, Target},
};
use crate::Refused;

const DEEPEST: usize = 64;
const DEEPEST_LEVEL: usize = 9;
const MOST_UNFINISHED: usize = 16;
const MOST_ALIKE: usize = 3;

#[derive(Default)]
struct RowSpans {
    row: usize,
    occupied: BTreeMap<usize, (usize, usize)>,
}

impl RowSpans {
    fn skip(&self, mut column: usize) -> usize {
        while let Some(&(next, until)) = self.occupied.get(&column) {
            if self.row >= until {
                break;
            }
            column = next;
        }
        column
    }
}

struct Frame<'a> {
    tag: Tag<'a>,
    outside: Style,
    previous_cell_width: usize,
    column: usize,
    spans: Option<Box<RowSpans>>,
    start: usize,
    unfinished: Vec<Tag<'a>>,
    ordinal: Option<i32>,
    quill_counts: Option<Box<[i32; 8]>>,
}

impl<'a> Frame<'a> {
    fn new(tag: Tag<'a>) -> Self {
        Self {
            tag,
            outside: Style::default(),
            previous_cell_width: 0,
            column: 0,
            spans: None,
            start: 0,
            unfinished: Vec::new(),
            ordinal: if tag.reversed { tag.ordinal } else { Some(tag.ordinal.unwrap_or(1)) },
            quill_counts: None,
        }
    }
}

pub(super) struct Tree<'a, 'b> {
    pub output: Output<'b>,
    pub style: Style,
    stack: Vec<Frame<'a>>,
    unfinished: Vec<Tag<'a>>,
    marker: Option<String>,
}

fn is_implied(element: Element) -> bool {
    use Element::{Dd, Dt, Li, Option, P};
    matches!(element, Dd | Dt | Li | Option | P)
}

impl<'a, 'b> Tree<'a, 'b> {
    pub fn new(output: Output<'b>) -> Self {
        Self { output, style: Style::default(), stack: Vec::new(), unfinished: Vec::new(), marker: None }
    }

    pub fn last(&self) -> Option<&Tag<'a>> {
        self.stack.last().map(|frame| &frame.tag)
    }

    pub fn is_inside(&self, accept: impl Fn(&Tag) -> bool) -> bool {
        self.stack.iter().any(|frame| accept(&frame.tag))
    }

    pub fn has_unfinished(&self) -> bool {
        !self.unfinished.is_empty()
    }

    pub fn display_traits(&self, tag: &Tag<'a>) -> u16 {
        let is_item = self.last().is_some_and(|parent| parent.has(ITEMS));
        let (is_line, has_items) = match tag.display {
            Display::Contents => (false, is_item),
            Display::Items { is_line } => (is_line || is_item, true),
            display => (display == Display::Line || is_item, false),
        };
        let breaks =
            is_line && !tag.has(BREAKING | PART | VOID) && !self.is_inside(|open| open.display == Display::InlineTable);
        let line = if breaks { LINE } else { 0 };
        line | if has_items { ITEMS } else { 0 }
    }

    fn find(&self, closes: impl Fn(&Tag) -> bool, stops: impl Fn(&Tag) -> bool) -> Option<usize> {
        let place = self.stack.iter().rposition(|frame| closes(&frame.tag) || stops(&frame.tag))?;
        closes(&self.stack[place].tag).then_some(place)
    }

    fn find_element(&self, element: Element, stop: u16) -> Option<usize> {
        self.find(|tag| tag.name.element == element, |tag| tag.has(stop))
    }

    fn enter(&mut self, entered: Frame<'a>) -> Result<(), Refused> {
        let outside = self.style;
        let tag = entered.tag;
        self.stack.push(Frame { outside, ..entered });
        self.style.flags = tag.flags(outside.flags);
        if let Target::To(link) = tag.target {
            self.style.link = link;
        }
        match self.output.is_same(self.style, outside) {
            true => Ok(()),
            false => self.output.end_run(outside),
        }
    }

    pub fn open(&mut self, tag: Tag<'a>) -> Result<(), Refused> {
        if self.stack.len() >= DEEPEST {
            return Err(Refused);
        }
        self.open_deeper(tag)?;
        if tag.name.element == Element::Li && tag.makes_marker && !self.style.has(NOT_DISPLAYED) {
            self.start_marker(tag);
        }
        Ok(())
    }

    fn start_marker(&mut self, item: Tag<'a>) {
        let is_list = |frame: &Frame<'_>| matches!(frame.tag.name.element, Element::Ol | Element::Ul);
        let lists = self.stack.iter().filter(|frame| is_list(frame));
        let indent = lists.clone().map(|frame| frame.tag.indent).max().unwrap_or(0).max(item.indent);
        let depth = lists.count() + usize::from(indent.max(item.quill_indent));
        let Some(list) = self
            .stack
            .iter_mut()
            .rev()
            .skip(1)
            .take_while(|frame| frame.tag.name.element != Element::Li && !frame.tag.has(CELL))
            .find(|frame| is_list(frame))
        else {
            return;
        };
        let level = usize::from(item.quill_indent);
        let default = match (list.tag.name.element, depth) {
            (Element::Ol, _) => match level % 3 {
                1 => Marker::Alpha(false),
                2 => Marker::Roman(false),
                _ => Marker::Decimal,
            },
            _ if level > 0 => Marker::Disc,
            (_, 1) => Marker::Disc,
            (_, 2) => Marker::Circle,
            _ => Marker::Square,
        };
        let marker = item.marker.or(list.tag.marker).unwrap_or(default);
        if let Some(counts) = &mut list.quill_counts {
            counts[level..].fill(0);
        }
        let ordinal = if level > 0 && list.tag.name.element == Element::Ol {
            let counts = list.quill_counts.get_or_insert_with(Default::default);
            counts[level - 1] += 1;
            Some(counts[level - 1])
        } else {
            let ordinal = item.ordinal.or(list.ordinal);
            list.ordinal = ordinal.map(|number| number.saturating_add(if list.tag.reversed { -1 } else { 1 }));
            ordinal
        };
        if !self.style.has(INVISIBLE) {
            self.marker = marker.label(ordinal, depth.saturating_sub(1) * 2);
        }
    }

    pub fn mark_task(&mut self, is_checked: bool, level: Option<u8>) {
        if !self.style.has(HIDDEN) {
            let depth = level.map(usize::from).unwrap_or_else(|| {
                self.stack.iter().filter(|frame| matches!(frame.tag.name.element, Element::Ol | Element::Ul)).count()
            });
            let indent = depth.min(DEEPEST_LEVEL).saturating_sub(1) * 2;
            let mark = if is_checked { '\u{2611}' } else { '\u{2610}' };
            self.marker = Some(format!("{:indent$}{mark}", ""));
        }
    }

    pub fn task_label(&mut self, is_checked: bool) -> bool {
        let [.., item, label] = self.stack.as_mut_slice() else { return false };
        if self.marker.is_none() || !item.tag.task_item || !label.tag.name.written.eq_ignore_ascii_case(b"label") {
            return false;
        }
        item.tag.task_item = false;
        self.mark_task(is_checked, None);
        true
    }

    pub fn flush_marker(&mut self) -> Result<(), Refused> {
        if let Some(marker) = self.marker.take() {
            let plain = Style::default();
            let styled = !self.output.is_same(self.style, plain);
            self.output.space = None;
            if styled {
                self.output.end_run(self.style)?;
            }
            self.output.push(plain, marker.as_bytes(), true)?;
            if styled {
                self.output.end_run(plain)?;
            }
            self.output.push_space(plain);
        }
        Ok(())
    }

    fn open_deeper(&mut self, tag: Tag<'a>) -> Result<(), Refused> {
        if tag.has(GRID)
            && tag.name.element != Element::Table
            && let Some(group) = self.stack.iter_mut().rev().find(|f| f.tag.has(GRID))
        {
            if tag.name.element == Element::Tr {
                if let Some(spans) = &mut group.spans {
                    spans.row += 1;
                }
            } else {
                group.spans = None;
            }
        }
        let mut frame = Frame::new(tag);
        frame.start = self.output.text.len();
        if tag.has(CELL) {
            frame.unfinished = take(&mut self.unfinished);
        }
        self.enter(frame)
    }

    pub fn leave_grid(&mut self) -> Result<(), Refused> {
        if !self.last().is_some_and(|tag| tag.has(GRID)) {
            return Ok(());
        }
        let Some(table) = self.find_element(Element::Table, 0) else {
            return Ok(());
        };
        self.output.end_run(self.style)?;
        self.enter(Frame::new(Tag::UNNAMED))?;
        self.style = self.stack[table].outside;
        Ok(())
    }

    pub fn reopen(&mut self) -> Result<(), Refused> {
        for tag in take(&mut self.unfinished) {
            if self.stack.len() < DEEPEST {
                self.enter(Frame::new(tag))?;
            }
        }
        Ok(())
    }

    fn unwind(&mut self, place: usize, is_adopting: bool) -> Result<(), Refused> {
        if self.marker.is_some() && self.stack[place..].iter().any(|frame| frame.tag.name.element == Element::Li) {
            self.flush_marker()?;
        }
        let inner = self.style;
        let mut inside = self.stack.split_off(place + 1);
        let Some(closed) = self.stack.pop() else {
            return Ok(());
        };
        let content = inside.first().map_or(inner, |frame| frame.outside);
        let closes_block = closed.tag.display == Display::InlineFlow
            && inside.iter().enumerate().any(|(index, frame)| {
                frame.tag.has(BREAKING | LINE) && !inside.get(index + 1).map_or(inner, |next| next.outside).has(HIDDEN)
            });
        if (closed.tag.has(BREAKING | LINE) || closes_block) && !content.has(HIDDEN) {
            let is_pre = inner.has(PREFORMATTED) || closed.tag.name.element == Element::Pre;
            let is_empty = is_pre && closed.start == self.output.text.len();
            self.output.is_started |= is_empty;
            if closed.tag.has(GRID) {
                self.output.cell_start = None;
            }
            self.output.push_line(is_empty)?;
            if closed.tag.has(GRID) {
                self.output.cell_start = Some(self.output.text.len());
            }
        }
        if closed.tag.has(CELL) {
            self.unfinished = closed.unfinished;
            inside.clear();
        } else if !inside.is_empty() {
            let block = inside.iter().rposition(|frame| is_adopting && frame.tag.has(SPECIAL));
            let rest = inside.split_off(block.map_or(0, |block| block + 1));
            self.keep_unfinished(rest);
            inside.retain(|frame| frame.tag.has(SPECIAL | FORMATTING));
        }
        self.style = closed.outside;
        if !inside.is_empty() {
            self.output.end_run(inner)?;
            return inside.into_iter().try_for_each(|frame| self.enter(frame));
        }
        while self.last().is_some_and(|tag| tag.name.element == Element::Unnamed) {
            self.style = self.stack.pop().map_or(self.style, |frame| frame.outside);
        }
        match self.output.is_same(self.style, inner) {
            true => Ok(()),
            false => self.output.end_run(inner),
        }
    }

    fn keep_unfinished(&mut self, frames: Vec<Frame<'a>>) {
        let mut open = Vec::new();
        for frame in frames {
            if frame.tag.has(CELL) {
                self.unfinished = frame.unfinished;
                break;
            }
            if frame.tag.has(FORMATTING) {
                open.push(frame.tag);
            }
        }
        if open.is_empty() {
            return;
        }
        let count = open.len();
        open.append(&mut self.unfinished);
        self.unfinished = open;
        let alike: Vec<Tag> = self.unfinished[..count].to_vec();
        let extra = self.unfinished.len().saturating_sub(MOST_UNFINISHED);
        self.unfinished.drain(..extra);
        for tag in alike {
            let is_alike = |other: &&Tag| self.is_same_tag(&tag, other);
            if self.unfinished.iter().filter(is_alike).count() > MOST_ALIKE
                && let Some(first) = self.unfinished.iter().position(|other| self.is_same_tag(&tag, other))
            {
                self.unfinished.remove(first);
            }
        }
    }

    fn is_same_tag(&self, first: &Tag, second: &Tag) -> bool {
        let style = |link| Style { flags: 0, link };
        first.name == second.name
            && first.look == second.look
            && first.is_hidden == second.is_hidden
            && match (first.target, second.target) {
                (Target::To(first), Target::To(second)) => self.output.is_same(style(first), style(second)),
                (first, second) => first == second,
            }
    }

    pub fn close(&mut self, tag: &Tag<'a>) -> Result<(), Refused> {
        use Element::{Body, Html, Li, Ol, Table, Tbody, Tr, Ul};
        let element = tag.name.element;
        if element == Body || element == Html {
            return Ok(());
        }
        let is_named = |other: &Tag| other.name == tag.name;
        if tag.has(FORMATTING) {
            if let Some(place) = self.unfinished.iter().rposition(is_named) {
                self.unfinished.remove(place);
                return Ok(());
            }
            return match self.find(is_named, |open| open.has(SCOPE)) {
                Some(place) => self.unwind(place, true),
                None => Ok(()),
            };
        }
        if element == Tbody {
            return self.close_open(
                |open| open.name.element == Tr || open.name.element == Tbody,
                |open| open.name.element == Table,
            );
        }
        let is_table = element == Table || tag.has(PART);
        let stop = if tag.has(SPECIAL) { SCOPE } else { SPECIAL };
        let place = self.find(
            |open| is_named(open) || tag.has(HEADING) && open.has(HEADING),
            |open| match is_table {
                true => open.name.element == Table,
                false => open.has(stop) || element == Li && matches!(open.name.element, Ul | Ol),
            },
        );
        match place {
            Some(place) => self.unwind(place, false),
            None if self.style.has(HIDDEN) || is_table || !tag.has(BREAKING) => Ok(()),
            None => self.output.push_line(false),
        }
    }

    fn close_open(&mut self, closes: impl Fn(&Tag) -> bool, stops: impl Fn(&Tag) -> bool) -> Result<(), Refused> {
        while let Some(place) = self.find(&closes, &stops) {
            self.unwind(place, false)?;
        }
        Ok(())
    }

    fn close_cells(&mut self, closes: impl Fn(&Tag) -> bool) -> Result<(), Refused> {
        self.close_open(closes, |tag| tag.name.element == Element::Table)?;
        match self.stack.iter().rposition(|frame| frame.tag.has(GRID)) {
            Some(grid) if grid + 1 < self.stack.len() => self.unwind(grid + 1, false),
            _ => Ok(()),
        }
    }

    pub fn close_select(&mut self) -> Result<bool, Refused> {
        match self.find_element(Element::Select, SCOPE) {
            Some(place) => self.unwind(place, false).map(|()| true),
            None => Ok(false),
        }
    }

    pub fn prepare(&mut self, tag: &Tag<'a>) -> Result<(), Refused> {
        use Element::{
            A, Address, Button, Caption, Dd, Div, Dt, Hr, Li, Nobr, Optgroup, Option, P, Select, Table, Tbody, Td,
            Tfoot, Th, Thead, Tr,
        };
        let element = tag.name.element;
        let is_in_select = matches!(element, Option | Optgroup | Hr) && self.find_element(Select, SCOPE).is_some();
        let is_other = |open: &Tag| open.has(SPECIAL) && !matches!(open.name.element, Address | Div | P);
        let is_scope = |open: &Tag| open.has(SCOPE);
        let all = |_: &Tag| true;
        if tag.has(BREAKING) && element != Table {
            self.close_open(|open| open.name.element == P, is_scope)?;
            if tag.has(HEADING) {
                return self.close_open(|open| open.has(HEADING), all);
            }
        }
        match element {
            A | Nobr => {
                self.unfinished.retain(|open| open.name.element != element);
                if let Some(place) = self.find_element(element, SCOPE) {
                    return self.unwind(place, true);
                }
                if let Some(place) = self.find_element(element, CELL) {
                    self.stack[place].tag = Tag::UNNAMED;
                }
                Ok(())
            }
            Hr if is_in_select => {
                self.close_open(|open| open.name.element == Optgroup || is_implied(open.name.element), all)
            }
            Table => self.close_open(|open| open.name.element == Table, |open| open.has(CELL)),
            Button => self.close_open(|open| open.name.element == Button, is_scope),
            Li => self.close_open(|open| open.name.element == Li, is_other),
            Dt | Dd => self.close_open(|open| matches!(open.name.element, Dt | Dd), is_other),
            Td | Th => self.start_cell(tag),
            Tr => self.close_cells(|open| matches!(open.name.element, Td | Th | Tr | Caption)),
            Thead | Tbody | Tfoot | Caption => self.close_cells(|open| open.has(PART)),
            Option => self
                .close_open(|open| open.name.element == Option || is_in_select && is_implied(open.name.element), all),
            Optgroup => self.close_open(
                |open| matches!(open.name.element, Option | Optgroup) || is_in_select && is_implied(open.name.element),
                all,
            ),
            _ => Ok(()),
        }
    }

    fn start_cell(&mut self, tag: &Tag<'a>) -> Result<(), Refused> {
        self.close_cells(|open| open.has(CELL))?;
        if self.last().is_some_and(|open| open.has(GRID) && open.name.element != Element::Tr) {
            self.open_deeper(Tag {
                name: Name { element: TABLE_ROW.element, written: b"tr" },
                traits: TABLE_ROW.traits,
                ..Tag::UNNAMED
            })?;
        }
        if self.style.has(HIDDEN) || tag.is_hidden {
            return Ok(());
        }
        let mut frames = self.stack.iter_mut().rev();
        let Some(row) = frames.find(|f| matches!(f.tag.name.element, Element::Tr | Element::Table)) else {
            return Ok(());
        };
        self.output.space = None;
        let width = usize::from(tag.column_span.unwrap_or(1));
        let mut tabs = std::mem::replace(&mut row.previous_cell_width, width);
        if row.tag.name.element == Element::Tr
            && let Some(group) = frames.find(|f| f.tag.has(GRID))
        {
            if let Some(spans) = &group.spans {
                let start = spans.skip(row.column);
                tabs += start - row.column;
                row.column = start;
            }
            if let Some(height) = tag.row_span.filter(|&height| height != 1) {
                let spans = group.spans.get_or_insert_with(Default::default);
                let until = if height == 0 { usize::MAX } else { spans.row + usize::from(height) };
                spans.occupied.insert(row.column, (row.column + width, until));
            }
            row.column += width;
        }
        if tabs > 0 {
            self.output.push_tabs(tabs)?;
        }
        self.output.cell_start = Some(self.output.text.len());
        Ok(())
    }
}
