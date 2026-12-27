use crate::pack_bits::PackBitsReader;
use telegram_picture_compression::{FaxReader, LzwReader};

pub type Stop<'a> = &'a (dyn Fn() -> bool + Sync);

pub enum Cell<'a> {
    Plain(&'a [u8]),
    Reversed(&'a [u8]),
    Whole { bytes: Vec<u8>, place: usize },
    Lzw(LzwReader<&'a [u8], Stop<'a>>),
    PackBits(PackBitsReader<'a>),
    Fax(FaxReader<&'a [u8], Stop<'a>>),
}

impl Cell<'_> {
    pub fn skip(&mut self, count: usize) {
        if let Self::Plain(bytes) | Self::Reversed(bytes) = self {
            *bytes = &bytes[count.min(bytes.len())..];
        }
    }

    pub fn read<'b>(&'b mut self, line: &'b mut [u8]) -> &'b [u8] {
        match self {
            Self::Plain(_) | Self::Whole { .. } | Self::Lzw(_) => self.held(line.len()),
            _ => {
                let count = self.fill(line);
                &line[..count]
            }
        }
    }

    pub fn fill(&mut self, line: &mut [u8]) -> usize {
        match self {
            Self::Plain(_) | Self::Whole { .. } | Self::Lzw(_) => {
                let row = self.held(line.len());
                line[..row.len()].copy_from_slice(row);
                row.len()
            }
            Self::Reversed(bytes) => {
                let (row, rest) = bytes.split_at(line.len().min(bytes.len()));
                *bytes = rest;
                for (value, byte) in line.iter_mut().zip(row) {
                    *value = byte.reverse_bits();
                }
                row.len()
            }
            Self::PackBits(reader) => reader.read(line),
            Self::Fax(reader) => reader.read(line),
        }
    }

    fn held(&mut self, count: usize) -> &[u8] {
        match self {
            Self::Plain(bytes) => {
                let (row, rest) = bytes.split_at(count.min(bytes.len()));
                *bytes = rest;
                row
            }
            Self::Whole { bytes, place } => {
                let start = *place;
                *place = bytes.len().min(start + count);
                &bytes[start..*place]
            }
            Self::Lzw(reader) => reader.take(count),
            _ => &[],
        }
    }
}
