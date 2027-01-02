#![forbid(unsafe_code)]

mod blocks;
pub mod measure;
mod media;
mod text;

use std::borrow::Cow;
use std::collections::{BTreeMap, BTreeSet};

pub use media::*;
pub use text::*;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Fields<'a>(pub Vec<(&'a str, Value<'a>)>);

impl<'a, const N: usize> From<[(&'a str, Value<'a>); N]> for Fields<'a> {
    fn from(fields: [(&'a str, Value<'a>); N]) -> Self {
        Self(fields.into())
    }
}

impl<'a> Fields<'a> {
    fn insert(&mut self, key: &'a str, value: Value<'a>) {
        self.0.push((key, value));
    }

    fn place(&mut self, key: &str) -> Option<&mut Value<'a>> {
        self.0.iter_mut().find(|(name, _)| *name == key).map(|(_, value)| value)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum Value<'a> {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    String(Cow<'a, str>),
    List(Vec<Value<'a>>),
    Record(Fields<'a>),
}

use Value::{Bool, Double, Int, List, Null, Record};

fn string<'a>(value: impl Into<Cow<'a, str>>) -> Value<'a> {
    Value::String(value.into())
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct TooDeep;

pub const MAXIMUM_DEPTH: usize = 128;
pub const MAXIMUM_BYTES: usize = 64 << 20;

fn check_depth(depth: usize) -> Result<(), TooDeep> {
    if depth > MAXIMUM_DEPTH { Err(TooDeep) } else { Ok(()) }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Paragraph {
    Title,
    Subtitle,
    Kicker,
    Header,
    Subheader,
    Heading(i32),
    Body,
    Thinking,
    Footer,
}

impl Paragraph {
    fn name(self) -> &'static str {
        match self {
            Self::Title => "title",
            Self::Subtitle => "subtitle",
            Self::Kicker => "kicker",
            Self::Header => "header",
            Self::Subheader => "subheader",
            Self::Heading(_) => "heading",
            Self::Body => "paragraph",
            Self::Thinking => "thinking",
            Self::Footer => "footer",
        }
    }
}

#[derive(Debug, PartialEq)]
pub struct Article<'a> {
    pub photo: Option<u32>,
    pub title: &'a str,
    pub description: &'a str,
    pub author: Option<&'a str>,
    pub date: Option<i32>,
    pub url: &'a str,
    pub webpage_id: &'a str,
}

#[derive(Debug, PartialEq)]
pub struct Token<'a> {
    pub offset: u32,
    pub length: u32,
    pub kind: &'a str,
}

#[derive(Debug, PartialEq)]
pub enum ItemBody<'a> {
    Text(Text<'a>),
    Blocks(Vec<Block<'a>>),
    Unknown,
}

#[derive(Debug, PartialEq)]
pub struct Item<'a> {
    pub number: &'a str,
    pub checked: Option<bool>,
    pub body: ItemBody<'a>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Caption<'a> {
    pub text: Text<'a>,
    pub credit: Text<'a>,
}

#[derive(Debug, PartialEq)]
pub struct Button<'a> {
    pub text: Text<'a>,
    pub fields: Fields<'a>,
}

#[derive(Debug, PartialEq)]
pub enum Block<'a> {
    Cover(Box<Block<'a>>),
    Text(Paragraph, Text<'a>),
    Author(Text<'a>, i32),
    Formula(u32, &'a str),
    ButtonRow(Vec<Button<'a>>, f64),
    UnsupportedBand,
    Code {
        text: Text<'a>,
        language: &'a str,
        tokens: Option<Vec<Token<'a>>>,
    },
    Divider,
    Anchor(&'a str),
    List {
        items: Vec<Item<'a>>,
        ordered: bool,
    },
    Quote {
        children: Vec<Block<'a>>,
        caption: Text<'a>,
        collapsed: bool,
    },
    PullQuote(Text<'a>, Text<'a>),
    Details {
        title: Text<'a>,
        children: Vec<Block<'a>>,
        expanded: bool,
    },
    Related(Text<'a>, Vec<Article<'a>>),
    Post {
        avatar: Option<u32>,
        author: &'a str,
        date: i32,
        children: Vec<Block<'a>>,
        caption: Caption<'a>,
    },
    Image {
        drawing: u32,
        picture: u32,
        size: Size,
        url: Option<&'a str>,
        webpage_id: &'a str,
        caption: Caption<'a>,
        spoiler: bool,
    },
    Video {
        drawing: u32,
        picture: u32,
        size: Option<Size>,
        file: i64,
        autoplay: bool,
        caption: Caption<'a>,
        spoiler: bool,
    },
    Collage(Vec<Block<'a>>, Caption<'a>),
    Slideshow(Vec<Block<'a>>, Caption<'a>),
    Banner(bool),
    Audio {
        picture: u32,
        file: &'a str,
        music: bool,
        title: &'a str,
        performer: &'a str,
        caption: Caption<'a>,
        document: bool,
    },
    Map {
        drawing: u32,
        latitude: f64,
        longitude: f64,
        size: Size,
        caption: Caption<'a>,
    },
    Embed {
        embed: u32,
        cover: Option<u32>,
        url: Option<&'a str>,
        size: Option<Size>,
        stretch: bool,
        blocked: bool,
        caption: Caption<'a>,
    },
    Table {
        table: u32,
        title: Text<'a>,
        cells: Vec<Text<'a>>,
    },
    Unsupported,
}

#[derive(Default)]
struct Builder<'a> {
    inline: bool,
    formulas: u32,
    blocks: Vec<Value<'a>>,
    lists: Vec<Value<'a>>,
    links: Fields<'a>,
    misnamed: BTreeSet<&'a str>,
    anchors: Fields<'a>,
    tables: Vec<Value<'a>>,
    embeds: Vec<Value<'a>>,
    drawn: Vec<Value<'a>>,
    gallery: Vec<Value<'a>>,
    audio: BTreeMap<&'a str, usize>,
    highlights: Vec<Value<'a>>,
    partial: bool,
    styled_quote: bool,
    block: usize,
    item: usize,
    details: usize,
    disclosure: usize,
    article: usize,
    previous: Option<&'a Text<'a>>,
    anchor_keys: BTreeSet<Cow<'a, str>>,
    link_keys: BTreeSet<Cow<'a, str>>,
    misnamed_keys: BTreeSet<Cow<'a, str>>,
    path: Vec<Value<'a>>,
    path_bytes: usize,
}

pub fn document<'a>(blocks: &'a [Block<'a>]) -> Result<Value<'a>, TooDeep> {
    build(blocks, false)
}

pub fn inline_document<'a>(blocks: &'a [Block<'a>]) -> Result<Value<'a>, TooDeep> {
    build(blocks, true)
}

fn build<'a>(blocks: &'a [Block<'a>], inline: bool) -> Result<Value<'a>, TooDeep> {
    let mut page = Builder { inline, ..Builder::default() };
    page.children(blocks, 0, None, 0)?;
    if page.path_bytes > MAXIMUM_BYTES {
        return Err(TooDeep);
    }
    if page.styled_quote && !page.partial {
        if let Some(Record(first)) = page.blocks.first_mut() {
            first.insert("inlineComplete", Bool(true));
        }
    }
    let audio = page.audio.into_iter().map(|(file, index)| List(vec![string(file), Int(index as i64)]));
    Ok(Record(Fields::from([
        ("anchors", Record(page.anchors)),
        ("audio", List(audio.collect())),
        ("blocks", List(page.blocks)),
        ("drawn", List(page.drawn)),
        ("embeds", List(page.embeds)),
        ("gallery", List(page.gallery)),
        ("highlights", List(page.highlights)),
        ("links", Record(page.links)),
        ("lists", List(page.lists)),
        ("misnamed", List(page.misnamed.into_iter().map(string).collect())),
        ("partial", Bool(page.partial || page.styled_quote)),
        ("tables", List(page.tables)),
    ])))
}
