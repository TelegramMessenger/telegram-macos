use super::style::{BOLD, ITALIC, PREFORMATTED, PRE_LINE, STRIKETHROUGH, UNDERLINE};

const LONGEST_KNOWN_NAME: usize = 14;

#[derive(Clone, Copy, Eq, PartialEq)]
pub(super) enum Element {
    Unnamed,
    Other,
    A,
    Address,
    Body,
    Br,
    Button,
    Caption,
    Dd,
    Div,
    Dt,
    Head,
    Hr,
    Html,
    Li,
    Nobr,
    Ol,
    Optgroup,
    Option,
    P,
    Pre,
    Select,
    Table,
    Tbody,
    Td,
    Tfoot,
    Th,
    Thead,
    Tr,
    Ul,
}

#[derive(Clone, Copy)]
pub(super) struct Name<'a> {
    pub element: Element,
    pub written: &'a [u8],
}

impl PartialEq for Name<'_> {
    fn eq(&self, other: &Self) -> bool {
        self.element == other.element
            && (self.element != Element::Other || self.written.eq_ignore_ascii_case(other.written))
    }
}

pub(super) const BREAKING: u16 = 1;
pub(super) const HIDDEN: u16 = 1 << 1;
pub(super) const DROPPED: u16 = 1 << 2;
pub(super) const VOID: u16 = 1 << 3;
pub(super) const ENDING: u16 = 1 << 4;
pub(super) const FORMATTING: u16 = 1 << 5;
pub(super) const CELL: u16 = 1 << 6;
pub(super) const SCOPE: u16 = 1 << 7;
pub(super) const SPECIAL: u16 = 1 << 8;
pub(super) const GRID: u16 = 1 << 9;
pub(super) const PART: u16 = 1 << 10;
pub(super) const HEADING: u16 = 1 << 11;
pub(super) const CONTAINER: u16 = 1 << 12;
pub(super) const IN_HEAD: u16 = 1 << 13;
pub(super) const LINE: u16 = 1 << 14;
pub(super) const ITEMS: u16 = 1 << 15;

const BLOCK: u16 = BREAKING | SPECIAL;
const ROW: u16 = BLOCK | ENDING | GRID | PART | CONTAINER;

#[derive(Clone, Copy, Eq, PartialEq)]
pub(super) struct Look {
    known: u8,
    on: u8,
}

impl Look {
    pub const NONE: Self = Self { known: 0, on: 0 };

    const fn with(on: u8) -> Self {
        Self { known: on, on }
    }

    const fn without(off: u8) -> Self {
        Self { known: off, on: 0 }
    }

    pub fn set(&mut self, flag: u8, value: Option<bool>) {
        self.known = self.known & !flag | if value.is_some() { flag } else { 0 };
        self.on = self.on & !flag | if value == Some(true) { flag } else { 0 };
    }

    pub fn then(self, later: Self) -> Self {
        Self { known: self.known | later.known, on: self.on & !later.known | later.on }
    }

    pub fn only(self, flags: u8) -> Self {
        Self { known: self.known & flags, on: self.on & flags }
    }

    pub fn change(self, flags: u8) -> u8 {
        flags & !self.known | self.on
    }
}

#[derive(Clone, Copy)]
pub(super) struct Kind {
    pub element: Element,
    pub traits: u16,
    pub look: Look,
}

#[rustfmt::skip]
pub(super) fn kind(name: &[u8]) -> Kind {
    use Element::*;
    let mut lowercase = [0; LONGEST_KNOWN_NAME];
    let lowercase = match lowercase.get_mut(..name.len()) {
        Some(lowercase) => {
            lowercase.copy_from_slice(name);
            lowercase.make_ascii_lowercase();
            &*lowercase
        }
        None => b"",
    };
    let plain = Look::NONE;
    let (element, traits, look) = match lowercase {
        b"a" => (A, FORMATTING, plain),
        b"nobr" => (Nobr, FORMATTING, plain),
        b"b" | b"strong" => (Other, FORMATTING, Look::with(BOLD)),
        b"i" | b"em" => (Other, FORMATTING, Look::with(ITALIC)),
        b"u" => (Other, FORMATTING, Look::with(UNDERLINE)),
        b"s" | b"strike" => (Other, FORMATTING, Look::with(STRIKETHROUGH)),
        b"big" | b"code" | b"font" | b"small" | b"tt" => (Other, FORMATTING, plain),
        b"cite" | b"var" => (Other, 0, Look::with(ITALIC)),
        b"ins" => (Other, 0, Look::with(UNDERLINE)),
        b"del" => (Other, 0, Look::with(STRIKETHROUGH)),
        b"p" => (P, BLOCK, plain),
        b"div" => (Div, BLOCK, plain),
        b"address" => (Address, BLOCK, plain),
        b"pre" => (Pre, BLOCK, Look::with(PREFORMATTED)),
        b"br" => (Br, BLOCK | VOID, plain),
        b"hr" => (Hr, BLOCK | VOID, plain),
        b"h1" | b"h2" | b"h3" | b"h4" | b"h5" | b"h6" => (Other, BLOCK | HEADING, plain),
        b"article" | b"aside" | b"blockquote" | b"center" | b"details" | b"dialog" | b"dl" | b"fieldset"
        | b"figcaption" | b"figure" | b"footer" | b"form" | b"header" | b"legend" | b"main" | b"nav"
        | b"section" | b"summary" => (Other, BLOCK, plain),
        b"dir" | b"menu" => (Other, BLOCK | CONTAINER, plain),
        b"ol" => (Ol, BLOCK | CONTAINER, plain),
        b"ul" => (Ul, BLOCK | CONTAINER, plain),
        b"li" => (Li, BLOCK | ENDING, plain),
        b"dt" => (Dt, BLOCK | ENDING, plain),
        b"dd" => (Dd, BLOCK | ENDING, plain),
        b"option" => (Option, ENDING, plain),
        b"optgroup" => (Optgroup, ENDING, plain),
        b"select" => (Select, SCOPE | SPECIAL, Look::without(BOLD | ITALIC)),
        b"button" => (Button, SCOPE | SPECIAL, Look::without(BOLD | ITALIC)),
        b"table" => (Table, BLOCK | SCOPE | GRID | CONTAINER, Look::without(BOLD | ITALIC | PREFORMATTED | PRE_LINE)),
        b"thead" => (Thead, ROW, plain),
        b"tbody" => (Tbody, ROW, plain),
        b"tfoot" => (Tfoot, ROW, plain),
        b"tr" => (Tr, ROW, plain),
        b"td" => (Td, SPECIAL | SCOPE | CELL | ENDING | PART, plain),
        b"th" => (Th, SPECIAL | SCOPE | CELL | ENDING | PART, plain),
        b"caption" => (Caption, BLOCK | SCOPE | CELL | ENDING | PART, plain),
        b"html" => (Html, SPECIAL, plain),
        b"body" => (Body, SPECIAL, plain),
        b"head" => (Head, HIDDEN | IN_HEAD, plain),
        b"script" | b"style" | b"noscript" | b"template" | b"title" => (Other, HIDDEN | IN_HEAD, plain),
        b"iframe" | b"object" | b"svg" | b"canvas" | b"video" | b"audio" => (Other, HIDDEN, plain),
        b"embed" => (Other, HIDDEN | VOID, plain),
        b"annotation" | b"annotation-xml" => (Other, HIDDEN, plain),
        b"rp" | b"datalist" => (Other, HIDDEN, plain),
        b"link" | b"meta" | b"base" => (Other, DROPPED | IN_HEAD, plain),
        b"en-todo" => (Other, DROPPED, plain),
        b"img" | b"image" | b"source" | b"track" | b"input" | b"frame" | b"frameset" | b"applet" | b"param"
        | b"area" | b"map" | b"picture" | b"portal" => (Other, DROPPED, plain),
        b"basefont" | b"bgsound" => (Other, IN_HEAD, plain),
        b"col" | b"wbr" => (Other, VOID, plain),
        _ => (Other, 0, plain),
    };
    Kind { element, traits, look }
}

pub(super) const TABLE_ROW: Kind = Kind { element: Element::Tr, traits: ROW, look: Look::NONE };
