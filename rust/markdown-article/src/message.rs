use std::collections::HashMap;
use std::ops::Range;
use std::str;

use telegram_characters::is_same;
use telegram_document_records::limits::{REPLY_BYTES, SHARED_RUNS, SHARED_TEXT_BYTES, SHARED_TEXT_UNITS};
use telegram_document_records::{Block, Component, Preview, is_safe_link};

const MESSAGE: &[u8; 8] = b"DOCMDPR2";
const MARKDOWN: &[u8; 8] = b"DOCMARK\x01";
const STRING_BYTES: usize = 16 << 20;
const HINT_BYTES: usize = 32 << 10;
const COLUMNS: usize = 32;
const DEPTH: u32 = 128;
const NODES: usize = 10_000;

const HAS_LINK: u32 = 1;
const HAS_IMAGE: u32 = 2;
const HAS_TITLE: u32 = 4;
const INLINE_STYLES: u32 = 0x1FF;

const FORMULAS: u32 = 200;
const PLACEHOLDER_BYTES: usize = 32;
const LATEX_BYTES: usize = 16 << 10;
const LATEX_UNITS: usize = 256;
const BLOCK_LATEX_UNITS: usize = 4096;
const ALL_LATEX_UNITS: usize = 20_000;
const PICTURE_BYTES: usize = 16 << 20;
const PICTURE_HEADER: usize = 128;

struct Reader<'a> {
    rest: &'a [u8],
    count: usize,
}

impl<'a> Reader<'a> {
    fn open(bytes: &'a [u8], magic: &[u8; 8]) -> Option<Self> {
        let rest = bytes.strip_prefix(magic)?;
        (bytes.len() <= REPLY_BYTES).then_some(Self { rest, count: bytes.len() })
    }

    fn place(&self) -> usize {
        self.count - self.rest.len()
    }

    fn take<const COUNT: usize>(&mut self) -> Option<[u8; COUNT]> {
        let (bytes, rest) = self.rest.split_first_chunk()?;
        self.rest = rest;
        Some(*bytes)
    }

    fn integer(&mut self) -> Option<u32> {
        self.take().map(u32::from_le_bytes)
    }

    fn number(&mut self) -> Option<f64> {
        self.take().map(f64::from_le_bytes)
    }

    fn flag(&mut self) -> Option<bool> {
        match self.integer()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn content(&mut self, limit: usize) -> Option<&'a [u8]> {
        let count = self.integer()? as usize;
        let (content, rest) = self.rest.split_at_checked(count).filter(|_| count <= limit)?;
        self.rest = rest;
        Some(content)
    }

    fn string(&mut self, limit: usize) -> Option<&'a str> {
        str::from_utf8(self.content(limit)?).ok()
    }
}

#[derive(Clone, Copy, Default)]
struct Part<'a> {
    identity: u32,
    kind: u32,
    value: u32,
    hint: Option<&'a str>,
    count: usize,
    columns: [u8; COLUMNS],
}

impl<'a> Part<'a> {
    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let (identity, kind, value) = (reader.integer()?, reader.integer()?, reader.integer()?);
        let hint = if reader.flag()? { Some(reader.string(HINT_BYTES)?) } else { None };
        let count = reader.integer()? as usize;
        let mut columns = [0; COLUMNS];
        for column in columns.get_mut(..count)? {
            *column = reader.integer()?.try_into().ok()?;
        }
        let part = Self { identity, kind, value, hint, count, columns };
        part.block().is_some().then_some(part)
    }

    fn block(&self) -> Option<Block<'_>> {
        let columns = &self.columns[..self.count];
        Component { identity: self.identity, kind: self.kind, value: self.value, hint: self.hint, columns }.block()
    }

    fn is_same(&self, other: &Self) -> bool {
        let has_same_hint = match (self.hint, other.hint) {
            (Some(hint), Some(other)) => is_same(hint, other),
            (hint, other) => hint == other,
        };
        let numbers = |part: &Self| (part.identity, part.kind, part.value, part.count, part.columns);
        has_same_hint && numbers(self) == numbers(other)
    }
}

#[derive(Clone, Copy, Default)]
struct List {
    first: Option<u32>,
    last: Option<u32>,
}

impl List {
    fn add(&mut self, index: usize) -> Option<usize> {
        let index = Some(index as u32);
        self.first = self.first.or(index);
        std::mem::replace(&mut self.last, index).map(|last| last as usize)
    }
}

#[derive(Default)]
struct Node<'a> {
    part: Part<'a>,
    parent: usize,
    next: Option<u32>,
    children: List,
    runs: List,
}

#[derive(Clone)]
pub(crate) struct Run<'a> {
    pub(crate) range: Range<usize>,
    pub(crate) style: u32,
    pub(crate) link: Option<&'a str>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Picture<'a> {
    pub image: Preview<'a>,
    pub place: usize,
    pub font_size: f64,
    pub ascent: f64,
    pub descent: f64,
}

impl<'a> Picture<'a> {
    fn read(image: &'a [u8], reader: &mut Reader<'a>) -> Option<Self> {
        let image = Preview::read(image)?;
        let place = reader.place() - image.pixels.len();
        let (font_size, ascent, descent) = (reader.number()?, reader.number()?, reader.number()?);
        let picture = Self { image, place, font_size, ascent, descent };
        let is_valid = (1.0..=256.0).contains(&picture.font_size)
            && picture.ascent >= 0.0
            && picture.descent >= 0.0
            && picture.ascent + picture.descent <= image.size[1] + 1.0;
        is_valid.then_some(picture)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Formula<'a> {
    pub placeholder: &'a str,
    pub latex: &'a str,
    pub is_block: bool,
    pub picture: Option<Picture<'a>>,
}

impl<'a> Formula<'a> {
    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let (placeholder, latex) = (reader.string(PLACEHOLDER_BYTES)?, reader.string(LATEX_BYTES)?);
        let (is_block, image) = (reader.flag()?, reader.content(PICTURE_BYTES + PICTURE_HEADER)?);
        let picture = if image.is_empty() { None } else { Some(Picture::read(image, reader)?) };
        let number = placeholder.strip_prefix(START)?.strip_suffix(END)?;
        let is_a_number = !number.is_empty() && number.bytes().all(|byte| byte.is_ascii_digit());
        is_a_number.then_some(Self { placeholder, latex, is_block, picture })
    }
}

pub(crate) const ROOT: usize = 0;
pub(crate) const START: &str = "TGMDMATH";
pub(crate) const END: &str = "TGMD";

#[derive(Default)]
pub struct Message<'a> {
    pub(crate) text: &'a str,
    pub(crate) formulas: Vec<Formula<'a>>,
    names: HashMap<&'a str, u32>,
    nodes: Vec<Node<'a>>,
    places: Vec<u32>,
    runs: Vec<(Run<'a>, Option<u32>)>,
}

impl<'a> Message<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, MESSAGE)?;
        let mut message = Self { nodes: vec![Node::default()], ..Self::default() };
        message.read_markdown(reader.content(REPLY_BYTES)?)?;
        message.read_formulas(&mut reader)?;
        reader.rest.is_empty().then_some(message)
    }

    pub fn formulas(&self) -> &[Formula<'a>] {
        &self.formulas
    }

    fn read_markdown(&mut self, bytes: &'a [u8]) -> Option<()> {
        let mut reader = Reader::open(bytes, MARKDOWN)?;
        self.text = reader.string(SHARED_TEXT_BYTES)?;
        let count = reader.integer()? as usize;
        if count > SHARED_RUNS {
            return None;
        }
        let (mut end, mut units, mut string_bytes) = (0, 0, 0);
        let (mut chain, mut node) = (&bytes[..0], ROOT);
        let mut parts = Vec::new();
        for _ in 0..count {
            let (location, length, flags) = (reader.integer()? as usize, reader.integer()? as usize, reader.integer()?);
            let (start, style) = (end, flags >> 3);
            if location != units || length == 0 || flags & HAS_IMAGE != 0 || style > INLINE_STYLES {
                return None;
            }
            units += length;
            end += bytes_of(&self.text[start..], length)?;
            let mut string = |flag| {
                let string = if flags & flag != 0 { Some(reader.string(SHARED_TEXT_BYTES)?) } else { None };
                string_bytes += string.map_or(0, str::len);
                (string_bytes <= STRING_BYTES).then_some(string)
            };
            let (link, _) = (string(HAS_LINK)?, string(HAS_TITLE)?);
            let last_link = self.runs.last().and_then(|(run, _)| run.link);
            if link.is_some_and(|link| last_link != Some(link) && !is_safe_link(link)) {
                return None;
            }
            if let Some(rest) = reader.rest.strip_prefix(chain).filter(|_| !chain.is_empty()) {
                reader.rest = rest;
            } else {
                let start = reader.rest;
                parts.clear();
                for _ in 0..Some(reader.integer()?).filter(|&count| count <= DEPTH)? {
                    parts.push(Part::read(&mut reader)?);
                }
                chain = &start[..start.len() - reader.rest.len()];
                node = self.place(&parts)?;
            }
            if let Some(last) = self.nodes[node].runs.add(self.runs.len()) {
                self.runs[last].1 = Some(self.runs.len() as u32);
            }
            self.runs.push((Run { range: start..end, style, link }, None));
        }
        (units <= SHARED_TEXT_UNITS && end == self.text.len() && reader.rest.is_empty()).then_some(())
    }

    fn place(&mut self, parts: &[Part<'a>]) -> Option<usize> {
        let mut parent = ROOT;
        for part in parts.iter().rev() {
            let identity = part.identity as usize;
            if self.places.len() <= identity {
                self.places.resize(identity + 1, 0);
            }
            let known = self.places[identity] as usize;
            if known != ROOT {
                let node = &self.nodes[known];
                if node.parent != parent || !node.part.is_same(part) {
                    return None;
                }
                parent = known;
                continue;
            }
            let index = self.nodes.len();
            if index > NODES {
                return None;
            }
            if let Some(last) = self.nodes[parent].children.add(index) {
                self.nodes[last].next = Some(index as u32);
            }
            self.nodes.push(Node { part: *part, parent, ..Node::default() });
            self.places[identity] = index as u32;
            parent = index;
        }
        Some(parent)
    }

    fn read_formulas(&mut self, reader: &mut Reader<'a>) -> Option<()> {
        let (mut all_units, mut picture_bytes) = (0, 0);
        for index in 0..Some(reader.integer()?).filter(|&count| count <= FORMULAS)? {
            let formula = Formula::read(reader)?;
            let units = formula.latex.encode_utf16().count();
            let limit = if formula.is_block { BLOCK_LATEX_UNITS } else { LATEX_UNITS };
            all_units += units;
            picture_bytes += formula.picture.map_or(0, |picture| picture.image.pixels.len());
            let is_within =
                (1..=limit).contains(&units) && all_units <= ALL_LATEX_UNITS && picture_bytes <= PICTURE_BYTES;
            if !is_within || self.names.insert(formula.placeholder, index).is_some() {
                return None;
            }
            self.formulas.push(formula);
        }
        Some(())
    }

    pub(crate) fn formula(&self, placeholder: &str) -> Option<usize> {
        self.names.get(placeholder).map(|&index| index as usize)
    }

    pub(crate) fn children(&self, node: usize) -> impl Iterator<Item = usize> {
        let first = self.nodes[node].children.first;
        std::iter::successors(first, |&node| self.nodes[node as usize].next).map(|node| node as usize)
    }

    pub(crate) fn block(&self, node: usize) -> Option<Block<'_>> {
        self.nodes[node].part.block()
    }

    pub(crate) fn runs(&self, node: usize) -> impl Iterator<Item = Run<'a>> {
        let first = self.nodes[node].runs.first;
        std::iter::successors(first, |&run| self.runs[run as usize].1).map(|run| self.runs[run as usize].0.clone())
    }
}

fn bytes_of(text: &str, units: usize) -> Option<usize> {
    if text.as_bytes().get(..units)?.is_ascii() {
        return Some(units);
    }
    let mut left = units;
    for (at, letter) in text.char_indices() {
        if left == 0 {
            return Some(at);
        }
        left = left.checked_sub(letter.len_utf16())?;
    }
    (left == 0).then_some(text.len())
}
