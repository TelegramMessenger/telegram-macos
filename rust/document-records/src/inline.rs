use crate::bytes::{Reader, Writer};
use crate::limits::{LINK_BYTES, REPLY_BYTES, SHARED_RUNS, SHARED_TEXT_BYTES, SHARED_TEXT_UNITS};
use crate::links::is_safe_link;
use crate::records::{Record, Records, take};
use crate::units::Place;

const MAGIC: &[u8; 8] = b"DOCINLN\x01";
const LEAST_ENTITY: usize = 12;
const LANGUAGE_BYTES: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Style<'a> {
    Bold,
    Italic,
    Code,
    Strikethrough,
    Spoiler,
    Quote { is_collapsed: bool },
    Link(&'a str),
    Block { language: Option<&'a str> },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Entity<'a> {
    pub location: u32,
    pub length: u32,
    pub style: Style<'a>,
}

impl<'a> Entity<'a> {
    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let (location, length) = (reader.integer()?, reader.integer()?);
        let style = match reader.integer()? {
            0 => Style::Bold,
            1 => Style::Italic,
            2 => Style::Code,
            3 => Style::Strikethrough,
            4 => Style::Spoiler,
            5 => Style::Quote { is_collapsed: false },
            6 => Style::Quote { is_collapsed: true },
            7 => Style::Link(reader.string(LINK_BYTES)?),
            8 => Style::Block { language: None },
            9 => Style::Block { language: Some(reader.string(LANGUAGE_BYTES)?) },
            _ => return None,
        };
        Some(Self { location, length, style })
    }

    fn write(&self, writer: &mut Writer) {
        writer.integer(self.location);
        writer.integer(self.length);
        let (kind, text) = match self.style {
            Style::Bold => (0, None),
            Style::Italic => (1, None),
            Style::Code => (2, None),
            Style::Strikethrough => (3, None),
            Style::Spoiler => (4, None),
            Style::Quote { is_collapsed } => (5 + u32::from(is_collapsed), None),
            Style::Link(link) => (7, Some(link)),
            Style::Block { language } => (8 + u32::from(language.is_some()), language),
        };
        writer.integer(kind);
        text.iter().for_each(|text| writer.string(text));
    }

    fn follows(&self, place: &mut Place) -> bool {
        let has_valid_style = match self.style {
            Style::Link(link) => is_safe_link(link),
            Style::Block { language: Some(language) } => language.len() <= LANGUAGE_BYTES,
            _ => true,
        };
        let start = self.location as usize;
        has_valid_style
            && self.length > 0
            && place.is_before(start)
            && place.reach(start)
            && place.reach(start + self.length as usize)
    }
}

impl<'a> Record<'a> for Entity<'a> {
    fn next_from(bytes: &mut &'a [u8]) -> Option<Self> {
        take(bytes, Self::read)
    }
}

pub type Entities<'a> = Records<'a, Entity<'a>>;

#[derive(Clone, Debug)]
pub struct Inline<'a> {
    text: &'a str,
    entities: Entities<'a>,
    wants_page: bool,
}

fn place_in(text: &str) -> Option<Place<'_>> {
    let place = Place::new(text);
    let is_valid = text.len() <= SHARED_TEXT_BYTES && place.total() <= SHARED_TEXT_UNITS && !text.contains('\u{FFFC}');
    is_valid.then_some(place)
}

impl<'a> Inline<'a> {
    pub fn new(text: &'a str, entities: &'a [Entity<'a>], wants_page: bool) -> Option<Self> {
        let mut place = place_in(text)?;
        let is_valid = entities.len() <= SHARED_RUNS && entities.iter().all(|entity| entity.follows(&mut place));
        is_valid.then(|| Self { text, entities: Records::list(entities), wants_page })
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, MAGIC, REPLY_BYTES)?;
        let (wants_page, text) = (reader.flag()?, reader.string(SHARED_TEXT_BYTES)?);
        let mut place = place_in(text)?;
        let entities =
            Records::read(&mut reader, SHARED_RUNS, LEAST_ENTITY, |entity: &Entity| entity.follows(&mut place))?;
        reader.close(Self { text, entities, wants_page })
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        let mut writer = Writer::new(MAGIC, 12 + self.text.len() + self.entities.len() * LEAST_ENTITY);
        writer.flag(self.wants_page);
        writer.string(self.text);
        writer.integer(self.entities.len() as u32);
        self.entities().for_each(|entity| entity.write(&mut writer));
        writer.finish(REPLY_BYTES)
    }

    pub fn text(&self) -> &'a str {
        self.text
    }

    pub fn entities(&self) -> Entities<'a> {
        self.entities.clone()
    }

    pub fn wants_page(&self) -> bool {
        self.wants_page
    }

    pub fn is_locked_down(&self) -> bool {
        !self.wants_page && !self.entities().any(|entity| matches!(entity.style, Style::Link(_)))
    }
}
