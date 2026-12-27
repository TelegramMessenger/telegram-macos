use crate::attributed::Text;
use crate::bytes::{Reader, Writer};
use crate::contact::Contact;
use crate::inline::Inline;
use crate::limits::{CONTACT_BYTES, INPUT_BYTES, SHARED_TEXT_BYTES};

const REQUEST: &[u8; 8] = b"DOCIMPQ\x01";
const REJECTION: &[u8; 8] = b"DOCIMPN\x01";
const CONTACT: u32 = 0;
const LABEL_BYTES: usize = 4096;
const SIGNATURE: &[u8; 4] = b"%PDF";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Rtf = 1,
    Rtfd,
    Html,
    Markdown,
    SanitizedRtf,
    SanitizedRtfd,
    SanitizedHtml,
    SanitizedMarkdown,
    InlineMarkdown,
    StreamingMarkdown,
    PreparedMarkdown,
    OutgoingMarkdown,
}

impl Format {
    pub const ALL: [Self; 12] = [
        Self::Rtf,
        Self::Rtfd,
        Self::Html,
        Self::Markdown,
        Self::SanitizedRtf,
        Self::SanitizedRtfd,
        Self::SanitizedHtml,
        Self::SanitizedMarkdown,
        Self::InlineMarkdown,
        Self::StreamingMarkdown,
        Self::PreparedMarkdown,
        Self::OutgoingMarkdown,
    ];

    fn read(reader: &mut Reader) -> Option<Self> {
        let kind = reader.integer()?;
        Self::ALL.into_iter().find(|&format| format as u32 == kind)
    }

    pub fn is_sanitized(self) -> bool {
        matches!(self, Self::SanitizedRtf | Self::SanitizedRtfd | Self::SanitizedHtml | Self::SanitizedMarkdown)
    }

    pub fn is_inline_markdown(self) -> bool {
        matches!(self, Self::InlineMarkdown | Self::StreamingMarkdown | Self::OutgoingMarkdown)
    }

    pub fn limit(self) -> usize {
        if self.is_sanitized() || self.is_inline_markdown() { SHARED_TEXT_BYTES } else { INPUT_BYTES }
    }

    fn accepts(self, labels: Option<Labels>) -> bool {
        match self {
            Self::InlineMarkdown | Self::StreamingMarkdown => true,
            Self::Markdown | Self::SanitizedMarkdown | Self::PreparedMarkdown => false,
            _ => labels.is_none(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Labels<'a> {
    pub image_with_text: &'a str,
    pub image: &'a str,
}

impl Labels<'_> {
    fn is_valid(&self) -> bool {
        self.image_with_text.len() <= LABEL_BYTES && self.image.len() <= LABEL_BYTES
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Request<'a> {
    Text { data: &'a [u8], format: Format, labels: Option<Labels<'a>> },
    Contact(&'a [u8]),
}

impl<'a> Request<'a> {
    pub fn is_valid(&self) -> bool {
        match *self {
            Self::Text { data, format, labels } => {
                (1..=format.limit()).contains(&data.len())
                    && format.accepts(labels)
                    && labels.is_none_or(|labels| labels.is_valid())
            }
            Self::Contact(data) => (1..=CONTACT_BYTES).contains(&data.len()),
        }
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, REQUEST, INPUT_BYTES)?;
        let mut start = Reader::new(reader.rest());
        let request = if start.integer()? == CONTACT {
            reader = start;
            Self::Contact(reader.content(CONTACT_BYTES)?)
        } else {
            let format = Format::read(&mut reader)?;
            let labels = if reader.flag()? {
                Some(Labels { image_with_text: reader.string(LABEL_BYTES)?, image: reader.string(LABEL_BYTES)? })
            } else {
                None
            };
            Self::Text { data: reader.content(format.limit())?, format, labels }
        };
        reader.close(request).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let (kind, data) = match *self {
            Self::Text { data, format, .. } => (format as u32, data),
            Self::Contact(data) => (CONTACT, data),
        };
        let mut writer = Writer::new(REQUEST, 16 + data.len());
        writer.integer(kind);
        if let Self::Text { labels, .. } = self {
            writer.flag(labels.is_some());
            for label in labels.iter().flat_map(|labels| [labels.image_with_text, labels.image]) {
                writer.string(label);
            }
        }
        writer.content(data);
        writer.finish(INPUT_BYTES)
    }
}

#[derive(Clone, Debug)]
pub enum Reply<'a> {
    Text(Text<'a>),
    Inline(Inline<'a>),
    Contact(Contact<'a>),
    Rejected,
}

impl<'a> Reply<'a> {
    pub fn read(bytes: &'a [u8], request: &Request) -> Option<Self> {
        if bytes == REJECTION {
            return Some(Self::Rejected);
        }
        match request {
            Request::Text { format, labels, .. } if format.is_inline_markdown() => {
                let inline = Inline::read(bytes).filter(|inline| labels.is_none() || inline.is_locked_down());
                inline.map(Self::Inline)
            }
            Request::Text { format, .. } => {
                Text::read(bytes).filter(|text| !format.is_sanitized() || text.is_sanitized()).map(Self::Text)
            }
            Request::Contact(_) => Contact::read(bytes).map(Self::Contact),
        }
    }

    pub fn write(&self) -> Vec<u8> {
        let bytes = match self {
            Self::Text(text) => text.write(),
            Self::Inline(inline) => inline.write(),
            Self::Contact(contact) => contact.write(),
            Self::Rejected => None,
        };
        bytes.unwrap_or_else(|| REJECTION.to_vec())
    }
}

pub fn needs_pdf_service(data: &[u8], is_local: bool) -> bool {
    let is_blank = |byte: &u8| matches!(byte, 0 | b'\t' | b'\n' | 0xC | b'\r' | b' ');
    let (start, header) = (&data[..data.len().min(7)], &data[..data.len().min(1024)]);
    let blank = header.iter().take_while(|byte| is_blank(byte)).count();
    !is_local && (start.windows(4).any(|part| part == SIGNATURE) || header[blank..].starts_with(SIGNATURE))
}
