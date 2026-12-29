use std::collections::HashSet;

use telegram_characters::canonical;

use crate::MAXIMUM_COLOR_SPACE_BYTES;
use crate::wire::{Reader, Writer};

const MAXIMUM_PROPERTY_NODES: usize = 4096;
const MAXIMUM_PROPERTY_DEPTH: usize = 6;

const BOOL: u8 = 0;
const INTEGER: u8 = 1;
const DOUBLE: u8 = 2;
const STRING: u8 = 3;
const DICTIONARY: u8 = 4;
const ARRAY: u8 = 5;

#[derive(Clone, Debug, PartialEq)]
pub enum Property<'a> {
    Bool(bool),
    Integer(i64),
    Double(f64),
    String(&'a str),
    Dictionary(Vec<(&'a str, Property<'a>)>),
    Array(Vec<Property<'a>>),
}

impl<'a> Property<'a> {
    fn read(reader: &mut Reader<'a>, depth: usize, nodes: &mut usize) -> Option<Self> {
        *nodes = nodes.checked_sub(1)?;
        if depth > MAXIMUM_PROPERTY_DEPTH {
            return None;
        }
        Some(match reader.byte()? {
            BOOL => Self::Bool(reader.bool()?),
            INTEGER => Self::Integer(reader.long()?),
            DOUBLE => Self::Double(reader.double()?),
            STRING => Self::String(reader.string(1024)?),
            DICTIONARY => {
                let fields = reader.array(128, |r| Some((r.string(256)?, Self::read(r, depth + 1, nodes)?)))?;
                let mut names = HashSet::with_capacity(fields.len());
                if !fields.iter().all(|(name, _)| names.insert(canonical(name))) {
                    return None;
                }
                Self::Dictionary(fields)
            }
            ARRAY => Self::Array(reader.array(256, |r| Self::read(r, depth + 1, nodes))?),
            _ => return None,
        })
    }

    fn write(&self, writer: &mut Writer) {
        match self {
            Self::Bool(value) => {
                writer.byte(BOOL);
                writer.byte(u8::from(*value));
            }
            Self::Integer(value) if (*value as f64) < 9_223_372_036_854_775_808.0 => {
                writer.byte(INTEGER);
                writer.long(*value);
            }
            Self::Integer(value) => {
                writer.byte(DOUBLE);
                writer.double(*value as f64);
            }
            Self::Double(value) => {
                writer.byte(DOUBLE);
                writer.double(*value);
            }
            Self::String(value) => {
                writer.byte(STRING);
                writer.bytes(value.as_bytes());
            }
            Self::Dictionary(fields) => {
                writer.byte(DICTIONARY);
                writer.word32(fields.len() as u32);
                for (name, value) in fields {
                    writer.bytes(name.as_bytes());
                    value.write(writer);
                }
            }
            Self::Array(items) => {
                writer.byte(ARRAY);
                writer.word32(items.len() as u32);
                for item in items {
                    item.write(writer);
                }
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Reply<'a> {
    pub width: i64,
    pub height: i64,
    pub count: i64,
    pub orientation: i64,
    pub pixel_width: i64,
    pub pixel_height: i64,
    pub row_bytes: i64,
    pub opaque: bool,
    pub type_name: Option<&'a str>,
    pub color_space: Option<&'a [u8]>,
    pub named_color_space: Option<i64>,
    pub source_bits_per_component: Option<i64>,
    pub properties: Vec<(&'a str, Property<'a>)>,
}

impl<'a> Reply<'a> {
    pub fn decode(head: &'a [u8]) -> Option<Self> {
        let mut reader = Reader(head);
        let reply = Self::read(&mut reader)?;
        reader.0.is_empty().then_some(reply)
    }

    pub fn read_prefix_header(head: &'a [u8]) -> Option<(usize, u32)> {
        let mut reader = Reader(head);
        let start = reader.0.len();
        let _ = Self::read_fixed(&mut reader)?;
        let color_space_length = reader.optional(|r| r.word32().filter(|&n| (n as usize) <= MAXIMUM_COLOR_SPACE_BYTES))?;
        Some((start - reader.0.len(), color_space_length.unwrap_or(0)))
    }

    pub fn decode_stripped(stripped: &'a [u8]) -> Option<(Self, Option<(u64, u64)>)> {
        let mut reader = Reader(stripped);
        let total = stripped.len();
        let (width, height, count, orientation, pixel_width, pixel_height, row_bytes, opaque, type_name) =
            Self::read_fixed(&mut reader)?;
        let color_space_span = if reader.bool()? {
            let length = reader.word32().filter(|&n| (n as usize) <= MAXIMUM_COLOR_SPACE_BYTES)? as u64;
            let pos = (total - reader.0.len()) as u64;
            Some((if length == 0 { 0 } else { pos }, length))
        } else {
            None
        };
        let (named_color_space, source_bits_per_component, properties) = Self::read_tail(&mut reader)?;
        reader.0.is_empty().then_some((
            Self {
                width,
                height,
                count,
                orientation,
                pixel_width,
                pixel_height,
                row_bytes,
                opaque,
                type_name,
                color_space: None,
                named_color_space,
                source_bits_per_component,
                properties,
            },
            color_space_span,
        ))
    }

    fn read_fixed(reader: &mut Reader<'a>) -> Option<(i64, i64, i64, i64, i64, i64, i64, bool, Option<&'a str>)> {
        Some((
            reader.long()?,
            reader.long()?,
            reader.long()?,
            reader.long()?,
            reader.long()?,
            reader.long()?,
            reader.long()?,
            reader.bool()?,
            reader.optional(|r| r.string(256))?,
        ))
    }

    fn read_tail(reader: &mut Reader<'a>) -> Option<(Option<i64>, Option<i64>, Vec<(&'a str, Property<'a>)>)> {
        let named_color_space = reader.optional(Reader::long)?;
        let source_bits_per_component = reader.optional(Reader::long)?;
        let mut nodes = MAXIMUM_PROPERTY_NODES + 1;
        let Property::Dictionary(properties) = Property::read(reader, 0, &mut nodes)? else {
            return None;
        };
        Some((named_color_space, source_bits_per_component, properties))
    }

    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let (width, height, count, orientation, pixel_width, pixel_height, row_bytes, opaque, type_name) =
            Self::read_fixed(reader)?;
        let color_space = reader.optional(|r| r.bytes(MAXIMUM_COLOR_SPACE_BYTES))?;
        let (named_color_space, source_bits_per_component, properties) = Self::read_tail(reader)?;
        Some(Self {
            width,
            height,
            count,
            orientation,
            pixel_width,
            pixel_height,
            row_bytes,
            opaque,
            type_name,
            color_space,
            named_color_space,
            source_bits_per_component,
            properties,
        })
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut writer = Writer(Vec::with_capacity(128 + self.color_space.map_or(0, <[u8]>::len)));
        for value in
            [self.width, self.height, self.count, self.orientation, self.pixel_width, self.pixel_height, self.row_bytes]
        {
            writer.long(value);
        }
        writer.byte(u8::from(self.opaque));
        writer.optional(self.type_name, |w, name| w.bytes(name.as_bytes()));
        writer.optional(self.color_space, Writer::bytes);
        writer.optional(self.named_color_space, Writer::long);
        writer.optional(self.source_bits_per_component, Writer::long);
        writer.byte(DICTIONARY);
        writer.word32(self.properties.len() as u32);
        for (name, value) in &self.properties {
            writer.bytes(name.as_bytes());
            value.write(&mut writer);
        }
        writer.0
    }
}
