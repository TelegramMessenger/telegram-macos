#![forbid(unsafe_code)]

mod blocks;
mod media;
mod text;

use std::collections::{BTreeMap, BTreeSet};

pub use media::*;
pub use text::*;

pub type Fields = BTreeMap<&'static str, Value>;

#[derive(Debug, Clone, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    Int(i64),
    Double(f64),
    String(String),
    List(Vec<Value>),
    Record(Fields),
}

use Value::{Bool, Double, Int, List, Null, Record};

fn string(value: impl ToString) -> Value {
    Value::String(value.to_string())
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Refusal {
    Nesting,
    InvalidSize,
}

fn check_depth(depth: usize) -> Result<(), Refusal> {
    if depth > 128 { Err(Refusal::Nesting) } else { Ok(()) }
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
            Self::Footer => "footer",
        }
    }
}

pub struct Article<'a> {
    pub title: Option<&'a str>,
    pub description: Option<&'a str>,
    pub author: Option<&'a str>,
    pub date: Option<i32>,
    pub url: &'a str,
    pub webpage_id: &'a str,
    pub photo: Option<&'a str>,
}

pub struct Token<'a> {
    pub offset: i64,
    pub length: i64,
    pub kind: &'a str,
}

pub enum ItemBody<'a> {
    Text(Text<'a>),
    Blocks(Vec<Block<'a>>),
    Unknown,
}

pub struct Item<'a> {
    pub number: Option<&'a str>,
    pub checked: Option<bool>,
    pub body: ItemBody<'a>,
}

#[derive(Default)]
pub struct Caption<'a> {
    pub text: Text<'a>,
    pub credit: Text<'a>,
}

pub enum Block<'a> {
    Cover(Box<Block<'a>>),
    Text(Paragraph, Text<'a>),
    Author(Text<'a>, i32),
    Code {
        text: Text<'a>,
        language: &'a str,
        tokens: Option<&'a [Token<'a>]>,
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
        avatar: Option<&'a str>,
        author: &'a str,
        date: i32,
        children: Vec<Block<'a>>,
        caption: Caption<'a>,
    },
    Image {
        id: &'a str,
        caption: Caption<'a>,
        url: Option<&'a str>,
        webpage: Option<&'a str>,
    },
    Video {
        id: &'a str,
        caption: Caption<'a>,
        autoplay: bool,
    },
    Collage(Vec<Block<'a>>, Caption<'a>),
    Slideshow(Vec<Block<'a>>, Caption<'a>),
    Audio(&'a str, Caption<'a>),
    Map {
        latitude: f64,
        longitude: f64,
        zoom: i32,
        size: Size,
        caption: Caption<'a>,
    },
    Embed {
        url: Option<&'a str>,
        html: Option<&'a str>,
        size: Option<Size>,
        caption: Caption<'a>,
        stretch: bool,
        scrolling: bool,
        cover: Option<&'a str>,
    },
    Table {
        title: Text<'a>,
        cells: Vec<Vec<Option<Text<'a>>>>,
        bordered: bool,
        striped: bool,
    },
    Unsupported,
}

#[derive(Default)]
pub struct Source<'a> {
    pub blocks: Vec<Value>,
    pub lists: Vec<Value>,
    pub links: BTreeMap<String, String>,
    pub misnamed_links: BTreeSet<String>,
    pub anchors: BTreeMap<String, (usize, bool)>,
    pub tables: BTreeMap<usize, &'a Block<'a>>,
    pub embeds: BTreeMap<String, &'a Block<'a>>,
    pub drawn: BTreeMap<String, Drawing<'a>>,
    pub gallery: Vec<&'a Block<'a>>,
    pub audio: BTreeMap<String, usize>,
    pub highlights: Vec<(&'a str, &'a str)>,
    pub partial: bool,
}

struct Builder<'a> {
    source: Source<'a>,
    media: &'a BTreeMap<&'a str, Media<'a>>,
    blocked: bool,
    block: usize,
    item: usize,
    details: usize,
    article: usize,
    previous: &'a str,
    anchor_keys: BTreeSet<std::borrow::Cow<'a, str>>,
    link_keys: BTreeSet<String>,
    misnamed_keys: BTreeSet<String>,
    path: Vec<Value>,
}

pub fn document<'a>(
    blocks: &'a [Block<'a>],
    media: &'a BTreeMap<&'a str, Media<'a>>,
    block_embeds: bool,
) -> Result<Source<'a>, Refusal> {
    let mut builder = Builder {
        source: Source::default(),
        media,
        blocked: block_embeds,
        block: 0,
        item: 0,
        details: 0,
        article: 0,
        previous: "",
        anchor_keys: BTreeSet::new(),
        link_keys: BTreeSet::new(),
        misnamed_keys: BTreeSet::new(),
        path: vec![],
    };
    builder.children(blocks, 0, None, 0)?;
    Ok(builder.source)
}
