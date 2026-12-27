use std::borrow::Cow;

pub mod style {
    pub const BOLD: u8 = 1;
    pub const ITALIC: u8 = 2;
    pub const STRIKETHROUGH: u8 = 4;
    pub const FIXED: u8 = 8;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tag {
    Underline,
    Subscript,
    Superscript,
    Marked,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Content<'a> {
    Words(Cow<'a, str>),
    Formula(u32),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Piece<'a> {
    pub content: Content<'a>,
    pub style: u8,
    pub link: Option<u32>,
    pub tags: Vec<Tag>,
}

impl<'a> Piece<'a> {
    pub(crate) fn plain(words: impl Into<Cow<'a, str>>) -> Self {
        Self { content: Content::Words(words.into()), style: 0, link: None, tags: Vec::new() }
    }

    pub(crate) fn words(&self) -> &str {
        match &self.content {
            Content::Words(words) => words,
            Content::Formula(_) => "",
        }
    }

    pub(crate) fn is_plain(&self) -> bool {
        matches!(self.content, Content::Words(_)) && self.style == 0 && self.link.is_none() && self.tags.is_empty()
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Text<'a> {
    pub pieces: Vec<Piece<'a>>,
}

impl Text<'_> {
    pub fn plain(&self) -> Cow<'_, str> {
        match &self.pieces[..] {
            [piece] => piece.words().into(),
            pieces => pieces.iter().map(Piece::words).collect::<String>().into(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Label {
    None,
    Number(u32),
    Task { is_done: bool },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Entry<'a> {
    Text(Text<'a>),
    Blocks(Vec<Block<'a>>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item<'a> {
    pub label: Label,
    pub entry: Entry<'a>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Side {
    #[default]
    Left,
    Center,
    Right,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Cell<'a> {
    pub text: Text<'a>,
    pub side: Side,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Row<'a> {
    pub is_header: bool,
    pub cells: Vec<Cell<'a>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Block<'a> {
    Anchor(String),
    Heading { level: u8, text: Text<'a> },
    Paragraph(Text<'a>),
    Code { language: Option<String>, text: Text<'a> },
    Divider,
    Quote(Vec<Block<'a>>),
    List { is_ordered: bool, items: Vec<Item<'a>> },
    Table(Vec<Row<'a>>),
    Formula(u32),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Article<'a> {
    pub blocks: Vec<Block<'a>>,
    pub links: Vec<Cow<'a, str>>,
    pub formulas: Vec<u32>,
}

impl Article<'_> {
    pub fn title(&self) -> Option<Cow<'_, str>> {
        self.blocks.iter().find_map(|block| match block {
            Block::Heading { level: 1, text } => Some(text.plain()).filter(|title| !title.is_empty()),
            _ => None,
        })
    }

    pub fn first_words(&self) -> Option<Cow<'_, str>> {
        first_words(&self.blocks)
    }
}

fn first_words<'b>(blocks: &'b [Block<'_>]) -> Option<Cow<'b, str>> {
    let words = |text: &'b Text<'_>| Some(text.plain()).filter(|words| !words.is_empty());
    blocks.iter().find_map(|block| match block {
        Block::Paragraph(text) => words(text),
        Block::List { items, .. } => items.iter().find_map(|item| match &item.entry {
            Entry::Text(text) => words(text),
            Entry::Blocks(blocks) => first_words(blocks),
        }),
        _ => None,
    })
}
