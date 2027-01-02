use std::borrow::Cow;
use std::ops::Range;

use telegram_document_records::Block as Kind;

use crate::anchors::Anchors;
use crate::article::{Article, Block, Cell, Content, Entry, Item, Label, Piece, Row, Side, Text};
use crate::letters::{is_blank, is_digit, lowercase};
use crate::line::{Alone, Line, Look, each_tag};
use crate::message::{END, Message, ROOT, Run, START};

const DEPTH: u32 = 128;
const BLOCKS: usize = 5_000;
const CELLS: usize = 2_000;
const PICTURES: usize = 100;
const SHOWN_LATEX_BYTES: usize = 400_000;

pub fn article<'a>(message: &Message<'a>, link: impl FnMut(&'a str) -> Option<Cow<'a, str>>) -> Option<Article<'a>> {
    let mut builder = Builder {
        message,
        link,
        last_link: None,
        links: Vec::new(),
        has_formulas: message.text.contains(START),
        pictures: vec![None; message.formulas.len()],
        formulas: Vec::new(),
        latex_bytes: 0,
        cells: 0,
    };
    let mut found = Vec::new();
    builder.add_all(ROOT, 0, &mut found)?;
    let mut anchors = Anchors::default();
    let mut blocks = Vec::with_capacity(found.len());
    for block in found {
        if let Block::Heading { text, .. } = &block {
            blocks.extend(anchors.add(&text.plain()).map(Block::Anchor));
        }
        blocks.push(block);
    }
    let Builder { links, formulas, .. } = builder;
    (1..=BLOCKS).contains(&count(&blocks)).then_some(Article { blocks, links, formulas })
}

fn count(blocks: &[Block]) -> usize {
    let inner = |block: &Block| match block {
        Block::List { items, .. } => items.iter().map(count_item).sum(),
        _ => 0,
    };
    blocks.len() + blocks.iter().map(inner).sum::<usize>()
}

fn count_item(item: &Item) -> usize {
    match &item.entry {
        Entry::Blocks(blocks) => count(blocks),
        Entry::Text(_) => 0,
    }
}

struct Builder<'m, 'a, Link> {
    message: &'m Message<'a>,
    link: Link,
    last_link: Option<(&'a str, Option<u32>)>,
    links: Vec<Cow<'a, str>>,
    has_formulas: bool,
    pictures: Vec<Option<u32>>,
    formulas: Vec<u32>,
    latex_bytes: usize,
    cells: usize,
}

impl<'a, Link: FnMut(&'a str) -> Option<Cow<'a, str>>> Builder<'_, 'a, Link> {
    fn add_all(&mut self, parent: usize, depth: u32, blocks: &mut Vec<Block<'a>>) -> Option<()> {
        is_within(depth)?;
        for node in self.message.children(parent) {
            self.add(node, depth + 1, blocks)?;
        }
        Some(())
    }

    fn add(&mut self, node: usize, depth: u32, blocks: &mut Vec<Block<'a>>) -> Option<()> {
        is_within(depth)?;
        let message = self.message;
        let block = match message.block(node)? {
            Kind::Table(columns) => Block::Table(self.rows(node, columns, depth + 1)?),
            Kind::Header(level) => Block::Heading { level: level as u8, text: self.text(message.runs(node))?.0 },
            Kind::Paragraph => match self.text(message.runs(node))? {
                (_, Some(formula)) => match self.content(formula)? {
                    Content::Formula(picture) => Block::Formula(picture),
                    Content::Words(latex) => Block::Paragraph(Text { pieces: vec![Piece::plain(latex)] }),
                },
                (text, None) => Block::Paragraph(text),
            },
            Kind::Code(hint) => {
                let mut runs = message.runs(node).collect();
                drop_the_last_newline(message.text, &mut runs);
                let language = hint.map(|hint| lowercase(hint.trim_matches(is_blank)));
                let text = self.text(runs)?.0;
                Block::Code { language: language.filter(|language| !language.is_empty()), text }
            }
            Kind::Divider => Block::Divider,
            Kind::Quote => {
                let mut quoted = Vec::new();
                for child in message.children(node) {
                    self.add(child, depth + 1, &mut quoted)?;
                }
                Block::Quote(quoted)
            }
            kind @ (Kind::OrderedList | Kind::UnorderedList) => {
                let is_ordered = kind == Kind::OrderedList;
                Block::List { is_ordered, items: self.items(node, is_ordered, depth + 1)? }
            }
            Kind::ListItem(_) | Kind::HeaderRow | Kind::Row(_) | Kind::Cell(_) => {
                return self.add_all(node, depth + 1, blocks);
            }
        };
        let is_empty = match &block {
            Block::Heading { text, .. } | Block::Paragraph(text) | Block::Code { text, .. } => text.pieces.is_empty(),
            Block::Quote(blocks) => blocks.is_empty(),
            Block::List { items, .. } => items.is_empty(),
            Block::Table(rows) => rows.is_empty(),
            Block::Anchor(_) | Block::Divider | Block::Formula(_) => false,
        };
        if !is_empty {
            blocks.push(block);
        }
        Some(())
    }

    fn items(&mut self, list: usize, is_ordered: bool, depth: u32) -> Option<Vec<Item<'a>>> {
        is_within(depth)?;
        let message = self.message;
        let mut items = Vec::new();
        for node in message.children(list) {
            let Some(Kind::ListItem(number)) = message.block(node) else { continue };
            let mut blocks = Vec::new();
            self.add_all(node, depth + 1, &mut blocks)?;
            let label = match take_task(&mut blocks) {
                Some(is_done) => Label::Task { is_done },
                None if is_ordered => Label::Number(number),
                None => Label::None,
            };
            let entry = match &mut blocks[..] {
                [] if label == Label::None => continue,
                [] => Entry::Text(Text { pieces: vec![Piece::plain(" ")] }),
                [Block::Paragraph(text)] if label != Label::None && text.is_blank() => {
                    Entry::Text(Text { pieces: vec![Piece::plain(" ")] })
                }
                [Block::Paragraph(text)] => Entry::Text(std::mem::take(text)),
                _ => Entry::Blocks(blocks),
            };
            items.push(Item { label, entry });
        }
        Some(items)
    }

    fn rows(&mut self, table: usize, columns: &[u8], depth: u32) -> Option<Vec<Row<'a>>> {
        is_within(depth)?;
        let message = self.message;
        let mut rows = Vec::new();
        let mut next = None;
        for node in message.children(table) {
            let index = match message.block(node) {
                Some(Kind::HeaderRow) => None,
                Some(Kind::Row(index)) => Some(index as usize),
                _ => continue,
            };
            let missing = index.zip(next).map_or(0, |(at, expected)| at.saturating_sub(expected));
            next = index.map(|at| at + 1);
            let cells = self.cells(node, columns, depth + 1)?;
            if missing > 0 && !columns.is_empty() {
                if missing > (CELLS - self.cells) / columns.len() {
                    return None;
                }
                self.cells += missing * columns.len();
                let blank = columns.iter().map(|column| empty_cell(Some(column))).collect();
                rows.resize(rows.len() + missing, Row { is_header: false, cells: blank });
            }
            if !cells.is_empty() {
                rows.push(Row { is_header: index.is_none(), cells });
            }
        }
        Some(rows)
    }

    fn cells(&mut self, row: usize, columns: &[u8], depth: u32) -> Option<Vec<Cell<'a>>> {
        is_within(depth)?;
        let message = self.message;
        let empty = |column| empty_cell(columns.get(column));
        let mut cells = Vec::with_capacity(columns.len());
        let mut next = 0;
        for node in message.children(row) {
            let Some(Kind::Cell(column)) = message.block(node) else { continue };
            let column = column as usize;
            cells.extend((next..column).map(empty));
            let mut text = self.text(message.runs(node))?.0;
            text.draw_a_box();
            cells.push(Cell { text, ..empty(column) });
            next = next.max(column + 1);
        }
        cells.extend((next..columns.len()).map(empty));
        self.cells += cells.len();
        (self.cells <= CELLS).then_some(cells)
    }

    fn text(&mut self, runs: impl IntoIterator<Item = Run<'a>>) -> Option<(Text<'a>, Option<usize>)> {
        let message = self.message;
        let mut line = Line::new(message.text);
        for run in runs.into_iter().flat_map(|run| each_tag(message.text, run)) {
            if line.obeys(&run)? {
                continue;
            }
            let look = Look { style: run.style, link: self.linked(run.link) };
            let mut rest = run.range;
            while !rest.is_empty() {
                let part = if self.has_formulas { part(message.text, rest.clone()) } else { rest.clone() };
                rest.start = part.end;
                let formula = message.formula(&message.text[part.clone()]);
                let content = match formula {
                    Some(formula) => self.content(formula)?,
                    None => Content::Words(message.text[part.clone()].into()),
                };
                line.add(content, part, formula, look);
            }
        }
        let formula = match line.alone {
            Alone::Formula(formula) if message.formulas[formula].is_block => Some(formula),
            _ => None,
        };
        Some((line.text, formula))
    }

    fn linked(&mut self, link: Option<&'a str>) -> Option<u32> {
        let link = link?;
        if let Some((_, index)) = self.last_link.filter(|(last, _)| *last == link) {
            return index;
        }
        let shown = (self.link)(link);
        let index = shown.is_some().then_some(self.links.len() as u32);
        self.links.extend(shown);
        self.last_link = Some((link, index));
        index
    }

    fn content(&mut self, index: usize) -> Option<Content<'a>> {
        let formula = self.message.formulas[index];
        if formula.picture.is_none() {
            self.latex_bytes += formula.latex.len();
            return (self.latex_bytes <= SHOWN_LATEX_BYTES).then_some(Content::Words(formula.latex.into()));
        }
        let picture = self.pictures[index].unwrap_or(self.formulas.len() as u32);
        if self.pictures[index].is_none() {
            self.pictures[index] = Some(picture);
            self.formulas.push(index as u32);
        }
        (self.formulas.len() <= PICTURES).then_some(Content::Formula(picture))
    }
}

fn empty_cell(column: Option<&u8>) -> Cell<'static> {
    let side = match column {
        Some(1) => Side::Center,
        Some(2) => Side::Right,
        _ => Side::Left,
    };
    Cell { side, ..Cell::default() }
}

fn is_within(depth: u32) -> Option<()> {
    (depth <= DEPTH).then_some(())
}

fn take_task(blocks: &mut Vec<Block>) -> Option<bool> {
    let count = blocks.len();
    let Some(Block::Paragraph(text)) = blocks.first_mut() else { return None };
    if let [example] = &text.pieces[..]
        && example.style & crate::article::style::FIXED != 0
        && matches!(example.words().as_bytes().get(3), Some(b' ' | b'\t'))
    {
        return None;
    }
    if let [code, following, ..] = &text.pieces[..]
        && code.style & crate::article::style::FIXED != 0
        && code.words().len() == 3
        && following.style & crate::article::style::FIXED == 0
        && !following.words().trim_start().is_empty()
    {
        return None;
    }
    let is_done = text.take_task()?;
    if count > 1 && text.is_blank() {
        blocks.remove(0);
    }
    Some(is_done)
}

fn drop_the_last_newline(all: &str, runs: &mut Vec<Run>) {
    for end in ["\n", "\r"] {
        let Some(last) = runs.last_mut().filter(|run| all[run.range.clone()].ends_with(end)) else { return };
        last.range.end -= 1;
        runs.pop_if(|run| run.range.is_empty());
    }
}

fn part(all: &str, range: Range<usize>) -> Range<usize> {
    let mut start = range.start;
    while let Some(place) = all[start..range.end].find(START) {
        start += place;
        let digits = &all[start + START.len()..range.end];
        let rest = digits.trim_start_matches(is_digit);
        if rest.len() < digits.len() && rest.starts_with(END) {
            let end = range.end - rest.len() + END.len();
            return if start == range.start { start..end } else { range.start..start };
        }
        start += START.len();
    }
    range
}
