use crate::bytes::{Reader, Writer};
use crate::limits::{INPUT_BYTES, LINK_BYTES, REPLY_BYTES, RUNS, SHARED_RUNS, SHARED_TEXT_UNITS, TEXT_UNITS};
use crate::links::is_safe_link;
use crate::pictures::Preview;
use crate::records::{Record, Records, take};
use crate::signs::holds_alone;
use crate::units::{Place, is_within};
use telegram_characters::extends_the_last;

const MAGIC: &[u8; 8] = b"DOCTEXT\x03";
const LEAST_RUN: usize = 12;
const FONT_NAME_BYTES: usize = 256;
const FILE_NAME_BYTES: usize = 1024;
const STYLES: u32 = 8191;
const PLACE_OF_A_FILE: &str = "\u{FFFC}";

fn may_hold_a_place(text: &str) -> bool {
    let lead = PLACE_OF_A_FILE.as_bytes()[0];
    text.as_bytes().chunks(64).any(|block| block.iter().fold(false, |found, &byte| found | (byte == lead)))
}

mod flag {
    pub(super) const FONT_NAME: u32 = 1;
    pub(super) const FONT_SIZE: u32 = 2;
    pub(super) const BOLD: u32 = 4;
    pub(super) const ITALIC: u32 = 8;
    pub(super) const UNDERLINE: u32 = 16;
    pub(super) const STRIKETHROUGH: u32 = 32;
    pub(super) const FOREGROUND: u32 = 64;
    pub(super) const BACKGROUND: u32 = 128;
    pub(super) const LINK: u32 = 256;
    pub(super) const ALIGNMENT: u32 = 512;
    pub(super) const ATTACHMENT: u32 = 1024;
    pub(super) const PREVIEW: u32 = 2048;
    pub(super) const MONOSPACED: u32 = 4096;
}

fn has_a_file(text: &str) -> bool {
    may_hold_a_place(text)
        && text
            .match_indices(PLACE_OF_A_FILE)
            .any(|(start, place)| !text[start + place.len()..].starts_with(extends_the_last))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Attachment<'a> {
    pub data: &'a [u8],
    pub filename: &'a str,
    pub preview: Option<Preview<'a>>,
}

impl Attachment<'_> {
    fn bytes(&self) -> usize {
        self.data.len().saturating_add(self.preview.map_or(0, |preview| preview.pixels.len()))
    }

    fn is_valid(&self) -> bool {
        let name = self.filename;
        self.preview.is_none_or(|preview| preview.is_valid())
            && self.bytes() <= INPUT_BYTES
            && !matches!(name, "" | "." | "..")
            && name.len() <= FILE_NAME_BYTES
            && !name.contains('\0')
            && !["/", "\\", ":"].into_iter().any(|mark| holds_alone(name, mark))
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Run<'a> {
    pub location: u32,
    pub length: u32,
    pub bold: bool,
    pub italic: bool,
    pub monospaced: bool,
    pub font_name: Option<&'a str>,
    pub font_size: Option<f64>,
    pub underline: Option<u32>,
    pub strikethrough: Option<u32>,
    pub foreground: Option<[f64; 4]>,
    pub background: Option<[f64; 4]>,
    pub link: Option<&'a str>,
    pub alignment: Option<u32>,
    pub attachment: Option<Attachment<'a>>,
}

impl<'a> Run<'a> {
    fn end(&self) -> usize {
        self.location as usize + self.length as usize
    }

    fn has_valid_styles(&self) -> bool {
        let is_line = |style: Option<u32>| style.is_none_or(|style| style <= 0xFFFF);
        let is_color =
            |color: Option<[f64; 4]>| color.is_none_or(|parts| parts.iter().all(|part| (0.0..=1.0).contains(part)));
        self.font_name.is_none_or(|name| name.len() <= FONT_NAME_BYTES)
            && self.font_size.is_none_or(|size| (1.0..=512.0).contains(&size))
            && self.link.is_none_or(|link| link.len() <= LINK_BYTES)
            && self.alignment.is_none_or(|alignment| alignment <= 4)
            && is_line(self.underline)
            && is_line(self.strikethrough)
            && is_color(self.foreground)
            && is_color(self.background)
    }

    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let (location, length, flags) = (reader.integer()?, reader.integer()?, reader.integer()?);
        let has = |flag| flags & flag != 0;
        if flags > STYLES || (has(flag::PREVIEW) && !has(flag::ATTACHMENT)) {
            return None;
        }
        let mut run = Self {
            location,
            length,
            bold: has(flag::BOLD),
            italic: has(flag::ITALIC),
            monospaced: has(flag::MONOSPACED),
            ..Self::default()
        };
        if has(flag::FONT_NAME) {
            run.font_name = Some(reader.string(FONT_NAME_BYTES)?);
        }
        if has(flag::FONT_SIZE) {
            run.font_size = Some(reader.number()?);
        }
        if has(flag::UNDERLINE) {
            run.underline = Some(reader.integer()?);
        }
        if has(flag::STRIKETHROUGH) {
            run.strikethrough = Some(reader.integer()?);
        }
        if has(flag::FOREGROUND) {
            run.foreground = Some(reader.numbers()?);
        }
        if has(flag::BACKGROUND) {
            run.background = Some(reader.numbers()?);
        }
        if has(flag::LINK) {
            run.link = Some(reader.string(LINK_BYTES)?);
        }
        if has(flag::ALIGNMENT) {
            run.alignment = Some(reader.integer()?);
        }
        if has(flag::ATTACHMENT) {
            let (filename, data) = (reader.string(FILE_NAME_BYTES)?, reader.content(INPUT_BYTES)?);
            let preview = if has(flag::PREVIEW) { Some(Preview::part(reader, INPUT_BYTES)?) } else { None };
            run.attachment = Some(Attachment { data, filename, preview });
        }
        Some(run)
    }

    fn write(&self, writer: &mut Writer) {
        let preview = self.attachment.and_then(|attachment| attachment.preview);
        let flags = [
            (self.font_name.is_some(), flag::FONT_NAME),
            (self.font_size.is_some(), flag::FONT_SIZE),
            (self.bold, flag::BOLD),
            (self.italic, flag::ITALIC),
            (self.underline.is_some(), flag::UNDERLINE),
            (self.strikethrough.is_some(), flag::STRIKETHROUGH),
            (self.foreground.is_some(), flag::FOREGROUND),
            (self.background.is_some(), flag::BACKGROUND),
            (self.link.is_some(), flag::LINK),
            (self.alignment.is_some(), flag::ALIGNMENT),
            (self.attachment.is_some(), flag::ATTACHMENT),
            (preview.is_some(), flag::PREVIEW),
            (self.monospaced, flag::MONOSPACED),
        ];
        writer.integer(self.location);
        writer.integer(self.length);
        writer.integer(flags.iter().fold(0, |flags, &(is_set, flag)| if is_set { flags | flag } else { flags }));
        self.font_name.iter().for_each(|name| writer.string(name));
        self.font_size.iter().for_each(|&size| writer.numbers(&[size]));
        self.underline.iter().for_each(|&style| writer.integer(style));
        self.strikethrough.iter().for_each(|&style| writer.integer(style));
        self.foreground.iter().for_each(|color| writer.numbers(color));
        self.background.iter().for_each(|color| writer.numbers(color));
        self.link.iter().for_each(|link| writer.string(link));
        self.alignment.iter().for_each(|&alignment| writer.integer(alignment));
        if let Some(attachment) = self.attachment {
            writer.string(attachment.filename);
            writer.content(attachment.data);
        }
        preview.iter().for_each(|preview| preview.append(writer));
    }

    fn written_bytes(&self) -> usize {
        let text = |text: Option<&str>| text.map_or(0, |text| 4 + text.len());
        let word = |is_there: bool, size: usize| if is_there { size } else { 0 };
        let attachment = self.attachment.map_or(0, |attachment| {
            8 + attachment.filename.len() + attachment.bytes() + word(attachment.preview.is_some(), 28)
        });
        LEAST_RUN
            + text(self.font_name)
            + word(self.font_size.is_some(), 8)
            + word(self.underline.is_some(), 4)
            + word(self.strikethrough.is_some(), 4)
            + word(self.foreground.is_some(), 32)
            + word(self.background.is_some(), 32)
            + text(self.link)
            + word(self.alignment.is_some(), 4)
            + attachment
    }
}

impl<'a> Record<'a> for Run<'a> {
    fn next_from(bytes: &mut &'a [u8]) -> Option<Self> {
        take(bytes, Self::read)
    }
}

struct Order<'a> {
    place: Place<'a>,
    end: usize,
    attached: usize,
}

impl<'a> Order<'a> {
    fn new(text: &'a str) -> Option<Self> {
        let place = Place::new(text);
        (place.total() <= TEXT_UNITS).then_some(Self { place, end: 0, attached: 0 })
    }

    fn accepts(&mut self, run: &Run) -> bool {
        let (start, end) = (run.location as usize, run.end());
        if start < self.end || run.length == 0 || !self.place.reach(start) || !run.has_valid_styles() {
            return false;
        }
        if let Some(attachment) = run.attachment {
            self.attached = self.attached.saturating_add(attachment.bytes());
            let stands_for_a_file = run.length == 1 && self.place.rest().starts_with(PLACE_OF_A_FILE);
            if !stands_for_a_file || !attachment.is_valid() || self.attached > INPUT_BYTES {
                return false;
            }
        }
        self.end = end;
        self.place.reach(end)
    }
}

pub type Runs<'a> = Records<'a, Run<'a>>;

#[derive(Clone, Debug)]
pub struct Text<'a> {
    text: &'a str,
    runs: Runs<'a>,
}

impl<'a> Text<'a> {
    pub fn new(text: &'a str, runs: &'a [Run<'a>]) -> Option<Self> {
        let mut order = Order::new(text)?;
        let is_valid = runs.len() <= RUNS && runs.iter().all(|run| order.accepts(run));
        is_valid.then(|| Self { text, runs: Records::list(runs) })
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, MAGIC, REPLY_BYTES)?;
        let text = reader.string(TEXT_UNITS * 4)?;
        let mut order = Order::new(text)?;
        let runs = Records::read(&mut reader, RUNS, LEAST_RUN, |run: &Run| order.accepts(run))?;
        reader.close(Self { text, runs })
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        let size = self.runs().fold(8 + self.text.len(), |size, run| size.saturating_add(run.written_bytes()));
        if size > REPLY_BYTES - MAGIC.len() {
            return None;
        }
        let mut writer = Writer::new(MAGIC, size);
        writer.string(self.text);
        writer.integer(self.runs.len() as u32);
        self.runs().for_each(|run| run.write(&mut writer));
        Some(writer.bytes)
    }

    pub fn text(&self) -> &'a str {
        self.text
    }

    pub fn runs(&self) -> Runs<'a> {
        self.runs.clone()
    }

    pub fn spans(&self) -> Spans<'a> {
        Spans { place: Place::new(self.text), runs: self.runs(), next: None }
    }

    pub fn is_sanitized(&self) -> bool {
        self.runs.len() <= SHARED_RUNS
            && self.runs().all(|run| run.attachment.is_none() && run.link.is_none_or(is_safe_link))
            && is_within(self.text, SHARED_TEXT_UNITS)
            && !has_a_file(self.text)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Span<'a> {
    pub text: &'a str,
    pub run: Option<Run<'a>>,
}

pub struct Spans<'a> {
    place: Place<'a>,
    runs: Runs<'a>,
    next: Option<Run<'a>>,
}

impl<'a> Iterator for Spans<'a> {
    type Item = Span<'a>;

    fn next(&mut self) -> Option<Span<'a>> {
        let rest = self.place.rest();
        let start = self.place.offset();
        let run = self.next.take().or_else(|| self.runs.next());
        let Some(run) = run else {
            self.place.reach(self.place.total());
            return (!rest.is_empty()).then_some(Span { text: rest, run: None });
        };
        self.place.reach(run.location as usize);
        if self.place.offset() > start {
            self.next = Some(run);
            return Some(Span { text: &rest[..self.place.offset() - start], run: None });
        }
        self.place.reach(run.end());
        Some(Span { text: &rest[..self.place.offset() - start], run: Some(run) })
    }
}
