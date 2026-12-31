mod autolinks;
mod blocks;
mod delimiters;
pub(crate) mod entities;
mod html;
mod inlines;
mod line;
mod links;
mod output;
mod prepare;
mod table;
mod tags;
mod text;

use std::borrow::Cow;

use blocks::{Blocks, Kind};
use inlines::Inlines;
use output::Output;
use text::{Budget, is_space};

use crate::{
    Refused, Span,
    address::Address,
    scan::{find, has_any},
};
pub use prepare::{Formula, Prepared, prepare};

pub mod style {
    pub const EMPHASIS: u16 = 0x1;
    pub const STRONG: u16 = 0x2;
    pub const CODE: u16 = 0x4;
    pub const STRIKETHROUGH: u16 = 0x20;
    pub const SOFT_BREAK: u16 = 0x40;
    pub const HARD_BREAK: u16 = 0x80;
    pub const HTML: u16 = 0x100;
    pub(super) const HTML_BLOCK: u16 = 0x200;
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ComponentKind {
    Paragraph,
    Heading,
    NumberedList,
    BulletList,
    Item,
    Code,
    Quote,
    ThematicBreak,
    Table,
    HeaderRow,
    Row,
    Cell,
}

pub struct Component {
    pub parent: u32,
    pub value: u32,
    pub hint: Option<Span>,
    pub columns: Span,
    pub kind: ComponentKind,
    pub depth: u8,
}

pub struct Run {
    pub location: u32,
    pub length: u32,
    pub component: u32,
    pub style: u16,
    pub link: Option<Span>,
    pub title: Option<Span>,
}

pub struct Markdown {
    pub text: Vec<u8>,
    pub runs: Vec<Run>,
    pub components: Vec<Component>,
    pub strings: Vec<u8>,
    pub columns: Vec<u8>,
}

const MOST_INPUT: usize = 3 * 2_097_152;

pub fn read(source: &[u8], mut ask: impl FnMut(&[u8]) -> Option<Address>) -> (Option<Markdown>, usize) {
    let bytes = normalized(source);
    let mut budget = Budget::new(bytes.len());
    if source.is_empty() || bytes.len() > MOST_INPUT {
        return (None, 0);
    }
    let markdown = read_blocks(&bytes, &mut ask, &mut budget);
    (markdown.ok().flatten(), budget.steps)
}

pub fn html_blocks(html: &[u8], emit: impl FnMut(&[u8], bool)) {
    html::blocks(html, emit);
}

fn normalized(source: &[u8]) -> Cow<'_, [u8]> {
    const MARK: &[u8] = b"\xef\xbb\xbf";
    if !has_any(source, [0, b'\r']) {
        return Cow::Borrowed(source.strip_prefix(MARK).unwrap_or(source));
    }
    let mut bytes = Vec::with_capacity(source.len());
    let mut previous = 0;
    for &byte in source {
        match byte {
            0 => bytes.extend_from_slice(b"\xef\xbf\xbd"),
            b'\n' if previous == b'\r' => {}
            b'\r' => bytes.push(b'\n'),
            _ => bytes.push(byte),
        }
        previous = byte;
    }
    if bytes.starts_with(MARK) {
        bytes.drain(..MARK.len());
    }
    Cow::Owned(bytes)
}

fn read_blocks(
    bytes: &[u8],
    ask: &mut dyn FnMut(&[u8]) -> Option<Address>,
    budget: &mut Budget,
) -> Result<Option<Markdown>, Refused> {
    let mut document = Blocks::read(bytes, budget)?;
    let columns = std::mem::take(&mut document.columns);
    let mut output = Output::new(bytes.len(), columns, ask);
    let mut inlines = Inlines::default();
    for block in &document.blocks {
        output.begin(block, &document.text);
        if block.is_removed {
            continue;
        }
        let content = block.text(bytes, &document.text);
        match block.kind {
            Kind::ThematicBreak => output.add("\u{2e3b}".as_bytes(), 0, None)?,
            Kind::FencedCode { .. } => output.add(content, 0, None)?,
            Kind::Html(_) => output.add(content, style::HTML_BLOCK, None)?,
            Kind::IndentedCode => output.add(without_blank_end(content), 0, None)?,
            Kind::Paragraph | Kind::Heading(_) | Kind::Cell => {
                inlines.read(content, &mut document.references, budget)?;
                inlines.write(&mut output)?;
            }
            _ => {}
        }
    }
    drop(document);
    Ok(output.finish())
}

fn without_blank_end(content: &[u8]) -> &[u8] {
    let last = content.iter().rposition(|&byte| !is_space(byte)).unwrap_or(0);
    let end = find(content, last, |byte| byte == b'\n').unwrap_or(last);
    &content[..=end]
}
