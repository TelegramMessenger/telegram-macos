use std::ops::Range;

use super::{
    line::{Line, Marker, TAB},
    links::References,
    table,
    tags::{self, End},
    text::{BYTES_PER_ITEM, Budget, push_unescaped, trimmed},
};
use crate::{Refused, Span, scan::find_byte};

const DEEPEST: usize = 128;
const MOST_BLOCKS: usize = 100_000;

#[derive(Clone, Copy)]
pub(super) enum Kind {
    Document,
    Quote,
    List(u8),
    Item { width: u32 },
    Paragraph,
    Heading(u8),
    ThematicBreak,
    Table { columns: Span },
    Row,
    Cell,
    IndentedCode,
    FencedCode { mark: u8, length: u32, indent: u32, info: Span },
    Html(End),
}

pub(super) struct Block {
    pub(super) kind: Kind,
    pub(super) parent: u32,
    pub(super) value: u32,
    children: u32,
    pub(super) content: Span,
    is_past_table: bool,
    pub(super) is_removed: bool,
    is_copied: bool,
}

impl Block {
    pub(super) fn text<'a>(&self, source: &'a [u8], copied: &'a [u8]) -> &'a [u8] {
        let text = if self.is_copied { copied } else { source };
        &text[self.content.range()]
    }

    fn new(kind: Kind, parent: usize) -> Self {
        Self {
            kind,
            parent: parent as u32,
            value: 0,
            children: 0,
            content: Span::default(),
            is_past_table: false,
            is_removed: false,
            is_copied: false,
        }
    }
}

enum Opening {
    Quote,
    ThematicBreak,
    IndentedCode,
    Heading(u8),
    Setext(u8),
    Fence { mark: u8, length: usize },
    Html(End),
    Item(Marker),
    Table(Vec<u8>),
}

pub(super) struct Blocks<'a> {
    source: &'a [u8],
    line_start: usize,
    pub(super) blocks: Vec<Block>,
    pub(super) text: Vec<u8>,
    pub(super) columns: Vec<u8>,
    pub(super) references: References,
    open: Vec<usize>,
    fenced_start: Option<usize>,
    is_draft: bool,
}

impl<'a> Blocks<'a> {
    fn new(source: &'a [u8]) -> Self {
        Self {
            source,
            line_start: 0,
            blocks: vec![Block::new(Kind::Document, 0)],
            text: Vec::new(),
            columns: Vec::new(),
            references: References::new(source.len()),
            open: vec![0],
            fenced_start: None,
            is_draft: false,
        }
    }

    pub(super) fn draft(source: &'a [u8]) -> Self {
        Self { is_draft: true, ..Self::new(source) }
    }

    pub(super) fn read(bytes: &'a [u8], budget: &mut Budget) -> Result<Self, Refused> {
        let mut blocks = Self::new(bytes);
        blocks.text.reserve(bytes.len() + 1);
        blocks.blocks.reserve(bytes.len() / BYTES_PER_ITEM);
        let mut start = 0;
        while start < bytes.len() {
            let end = find_byte(bytes, start, b'\n').unwrap_or(bytes.len());
            blocks.add_line(start..end, budget)?;
            start = end + 1;
        }
        blocks.close(1, budget)?;
        Ok(blocks)
    }

    pub(super) fn add_line(&mut self, range: Range<usize>, budget: &mut Budget) -> Result<Option<usize>, Refused> {
        self.line_start = range.start;
        let bytes = &self.source[range];
        budget.spend(bytes.len() + self.open.len())?;
        let mut line = Line::new(bytes);
        self.fenced_start = None;
        self.read_line(&mut line, budget)?;
        if let Kind::FencedCode { .. } = self.blocks[self.tip()].kind {
            self.fenced_start = Some(line.offset);
        }
        Ok(self.fenced_start)
    }

    pub(super) fn is_in_indented_code(&self) -> bool {
        matches!(self.blocks[self.tip()].kind, Kind::IndentedCode)
    }

    fn tip(&self) -> usize {
        self.open[self.open.len() - 1]
    }

    fn is_paragraph(&self, index: usize) -> bool {
        matches!(self.blocks[index].kind, Kind::Paragraph)
    }

    fn read_line(&mut self, line: &mut Line, budget: &mut Budget) -> Result<(), Refused> {
        let mut depth = 1;
        while depth < self.open.len() {
            match self.continues(self.open[depth], line) {
                Some(true) => depth += 1,
                Some(false) => {
                    self.fenced_start = Some(line.offset);
                    return self.close(depth, budget);
                }
                None => break,
            }
        }
        let tip = self.tip();
        let can_continue = self.is_paragraph(tip);
        let is_lazy = can_continue && depth < self.open.len();
        let mut is_opened = false;
        while !line.is_blank() {
            let keeps_paragraph = can_continue && !is_opened;
            let parent = self.open[depth - 1];
            let Some(opening) = self.opening(line, parent, keeps_paragraph, budget)? else {
                break;
            };
            match opening {
                Opening::Setext(level) => {
                    self.take_references(tip, budget)?;
                    if self.blocks[tip].content.range().is_empty() {
                        break;
                    }
                    self.blocks[tip].kind = Kind::Heading(level);
                    self.open.pop();
                    return Ok(());
                }
                Opening::Table(columns) => return self.start_table(&columns),
                _ => {}
            }
            depth -= usize::from(!self.holds(parent, &opening));
            self.close(depth, budget)?;
            if !self.start(opening, line)? {
                return Ok(());
            }
            depth = self.open.len();
            is_opened = true;
        }
        if is_lazy && !is_opened && !line.is_blank() {
            self.push_rest(line);
            return Ok(());
        }
        if matches!(self.blocks[self.open[depth - 1]].kind, Kind::List(_)) && !line.is_blank() {
            depth -= 1;
        }
        self.close(depth, budget)?;
        self.add_text(line, budget)
    }

    fn holds(&self, index: usize, opening: &Opening) -> bool {
        match (self.blocks[index].kind, opening) {
            (Kind::Paragraph | Kind::Table { .. }, _) => false,
            (Kind::List(character), Opening::Item(marker)) => character == marker.character,
            (Kind::List(_), _) => false,
            _ => true,
        }
    }

    fn continues(&self, index: usize, line: &mut Line) -> Option<bool> {
        let block = &self.blocks[index];
        match block.kind {
            Kind::Paragraph | Kind::Table { .. } | Kind::Html(End::Blank) if line.is_blank() => {
                return None;
            }
            Kind::Document | Kind::List(_) | Kind::Paragraph | Kind::Table { .. } | Kind::Html(_) => {}
            Kind::Quote => {
                if line.is_indented() || line.first() != b'>' {
                    return None;
                }
                line.skip_quote_mark();
            }
            Kind::Item { width } if line.indent() >= width as usize => line.skip(width as usize),
            Kind::Item { .. } => {
                if !line.is_blank() || block.children == 0 {
                    return None;
                }
                line.skip_indent();
            }
            Kind::IndentedCode => {
                if !line.is_indented() && !line.is_blank() {
                    return None;
                }
                line.skip(line.indent().min(TAB));
            }
            Kind::FencedCode { mark, length, indent, .. } => {
                let closing = line.fence(length as usize).filter(|_| !line.is_indented());
                if closing.is_some_and(|(found, end)| found == mark && line.is_blank_from(end)) {
                    return Some(false);
                }
                line.skip(line.indent().min(indent as usize));
            }
            Kind::Heading(_) | Kind::ThematicBreak | Kind::Row | Kind::Cell => return None,
        }
        Some(true)
    }

    fn opening(
        &mut self,
        line: &Line,
        index: usize,
        keeps_paragraph: bool,
        budget: &mut Budget,
    ) -> Result<Option<Opening>, Refused> {
        let is_paragraph = self.is_paragraph(index);
        if let Kind::IndentedCode | Kind::FencedCode { .. } | Kind::Html(_) = self.blocks[index].kind {
            return Ok(None);
        }
        if line.is_indented() {
            return Ok((!keeps_paragraph).then_some(Opening::IndentedCode));
        }
        if line.first() == b'>' {
            return Ok(Some(Opening::Quote));
        }
        if let Some(level) = line.heading_level() {
            return Ok(Some(Opening::Heading(level)));
        }
        if let Some((mark, end)) = line.fence(3)
            && (mark != b'`' || !line.bytes[end..].contains(&mark))
        {
            return Ok(Some(Opening::Fence { mark, length: end - line.text }));
        }
        if let Some(end) = tags::block(line.bytes, line.text, is_paragraph, budget)? {
            return Ok(Some(Opening::Html(end)));
        }
        if is_paragraph && let Some(level) = line.setext_level() {
            return Ok(Some(Opening::Setext(level)));
        }
        if line.is_thematic_break() {
            return Ok(Some(Opening::ThematicBreak));
        }
        if let Some(marker) = line.marker(is_paragraph) {
            return Ok(Some(Opening::Item(marker)));
        }
        let block = &self.blocks[index];
        if !is_paragraph || block.is_past_table {
            return Ok(None);
        }
        let Some(columns) = table::alignments(&line.bytes[line.text..]) else {
            return Ok(None);
        };
        let content = block.text(self.source, &self.text);
        let header = table::push_cells(&content[table::last_line(content)..], &mut Vec::new());
        let is_table = header.len() == columns.len();
        self.blocks[index].is_past_table = !is_table;
        Ok(is_table.then_some(Opening::Table(columns)))
    }

    fn start(&mut self, opening: Opening, line: &mut Line) -> Result<bool, Refused> {
        match opening {
            Opening::Quote => {
                line.skip_quote_mark();
                self.add(Kind::Quote)?;
            }
            Opening::IndentedCode => {
                line.skip(TAB);
                self.add(Kind::IndentedCode)?;
            }
            Opening::Html(end) => self.add(Kind::Html(end))?,
            Opening::Item(marker) => {
                if !matches!(self.blocks[self.tip()].kind, Kind::List(_)) {
                    self.add(Kind::List(marker.character))?;
                    let list = self.tip();
                    self.blocks[list].value = marker.number;
                }
                let width = line.skip_marker(&marker) as u32;
                self.add_numbered(Kind::Item { width })?;
            }
            Opening::Fence { mark, length } => {
                let info = trimmed(line.bytes, line.text + length..line.bytes.len());
                let info = push_unescaped(&mut self.text, line.bytes, info).into();
                self.add(Kind::FencedCode {
                    mark,
                    length: length as u32,
                    indent: (line.text - line.offset) as u32,
                    info,
                })?;
                return Ok(false);
            }
            Opening::ThematicBreak => {
                self.add(Kind::ThematicBreak)?;
                self.open.pop();
                return Ok(false);
            }
            Opening::Heading(level) => {
                self.add(Kind::Heading(level))?;
                self.push(0, line.heading_text(level.into()), false);
                self.open.pop();
                return Ok(false);
            }
            Opening::Setext(_) | Opening::Table(_) => return Ok(false),
        }
        Ok(true)
    }

    fn push_rest(&mut self, line: &Line) {
        let (spaces, start) = line.rest();
        self.push(spaces, start..line.bytes.len(), true);
    }

    fn push(&mut self, spaces: usize, part: Range<usize>, ends_line: bool) {
        let tip = self.tip();
        let block = &self.blocks[tip];
        let content = block.content.range();
        let start = self.line_start + part.start;
        let end = self.line_start + part.end;
        let whole = start..end + usize::from(ends_line);
        let is_next = content.is_empty() || !block.is_copied && content.end == start;
        if is_next && spaces == 0 && whole.end <= self.source.len() {
            let start = if content.is_empty() { start } else { content.start };
            self.blocks[tip].is_copied = false;
            self.blocks[tip].content = (start..whole.end).into();
            return;
        }
        let start = self.copy(tip);
        self.text.extend_from_slice(&b"    "[..spaces]);
        self.text.extend_from_slice(&self.source[whole.start..end]);
        self.text.extend(ends_line.then_some(b'\n'));
        self.blocks[tip].content = (start..self.text.len()).into();
    }

    fn copy(&mut self, index: usize) -> usize {
        let block = &mut self.blocks[index];
        let content = block.content.range();
        if block.is_copied && !content.is_empty() {
            return content.start;
        }
        let start = self.text.len();
        if !content.is_empty() {
            self.text.extend_from_slice(&self.source[content]);
        }
        block.content = (start..self.text.len()).into();
        block.is_copied = true;
        start
    }

    fn add_text(&mut self, line: &Line, budget: &mut Budget) -> Result<(), Refused> {
        match self.blocks[self.tip()].kind {
            Kind::IndentedCode | Kind::FencedCode { .. } => {
                self.push_rest(line);
                return Ok(());
            }
            Kind::Html(end) => {
                self.push_rest(line);
                if end.is_in(&line.bytes[line.offset..], budget)? {
                    self.open.pop();
                }
                return Ok(());
            }
            _ if line.is_blank() => return Ok(()),
            Kind::Paragraph => {
                self.push(0, line.text..line.bytes.len(), true);
                return Ok(());
            }
            Kind::Table { .. } => {
                let cells = table::push_cells(&line.bytes[line.text..], &mut self.text);
                if !cells.is_empty() {
                    return self.add_row(&cells);
                }
                self.open.pop();
            }
            _ => {}
        }
        self.add(Kind::Paragraph)?;
        self.push(0, line.text..line.bytes.len(), true);
        Ok(())
    }

    fn start_table(&mut self, columns: &[u8]) -> Result<(), Refused> {
        let paragraph = self.tip();
        self.open.pop();
        self.copy(paragraph);
        let content = self.blocks[paragraph].content.range();
        let last_line = content.start + table::last_line(&self.text[content.clone()]);
        let header = self.text.split_off(last_line);
        table::unescape_pipes(&mut self.text, content.start);
        self.blocks[paragraph].content = (content.start..self.text.len()).into();
        self.remove_if_empty(paragraph);
        let start = self.columns.len();
        self.columns.extend_from_slice(columns);
        self.add(Kind::Table { columns: (start..self.columns.len()).into() })?;
        let cells = table::push_cells(&header, &mut self.text);
        self.add_row(&cells)
    }

    fn remove_if_empty(&mut self, index: usize) {
        let block = &mut self.blocks[index];
        if block.content.range().is_empty() {
            block.is_removed = true;
            let parent = block.parent as usize;
            self.blocks[parent].children -= 1;
        }
    }

    fn add_row(&mut self, cells: &[Range<usize>]) -> Result<(), Refused> {
        let Kind::Table { columns } = self.blocks[self.tip()].kind else {
            return Ok(());
        };
        self.add_numbered(Kind::Row)?;
        for column in 0..columns.range().len() {
            self.add(Kind::Cell)?;
            let cell = self.tip();
            self.blocks[cell].value = column as u32;
            self.blocks[cell].is_copied = true;
            self.blocks[cell].content = cells.get(column).cloned().unwrap_or_default().into();
            self.open.pop();
        }
        self.open.pop();
        Ok(())
    }

    fn add_numbered(&mut self, kind: Kind) -> Result<(), Refused> {
        let list = self.tip();
        self.add(kind)?;
        let item = self.tip();
        self.blocks[item].value = self.blocks[list].value;
        self.blocks[list].value += 1;
        Ok(())
    }

    fn add(&mut self, kind: Kind) -> Result<(), Refused> {
        if self.blocks.len() > MOST_BLOCKS || self.open.len() > DEEPEST + 1 {
            return Err(Refused);
        }
        if self.is_draft {
            self.text.clear();
        }
        let parent = self.tip();
        self.blocks[parent].children += 1;
        self.open.push(self.blocks.len());
        self.blocks.push(Block::new(kind, parent));
        Ok(())
    }

    fn take_references(&mut self, index: usize, budget: &mut Budget) -> Result<(), Refused> {
        let text = self.blocks[index].text(self.source, &self.text);
        let taken = self.references.take(text, budget)?;
        self.blocks[index].content.start += taken as u32;
        Ok(())
    }

    fn close(&mut self, depth: usize, budget: &mut Budget) -> Result<(), Refused> {
        while self.open.len() > depth {
            let index = self.tip();
            self.open.pop();
            if self.is_paragraph(index) {
                self.take_references(index, budget)?;
                self.remove_if_empty(index);
            }
        }
        Ok(())
    }
}
