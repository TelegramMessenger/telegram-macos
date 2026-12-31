//! The requests of the media decoding helper, read and written as `MediaDecodeCommand(kind, data)` and
//! `MediaDecodeCommand.data` do it in `MediaDecodeMessages.swift` and `MediaEncodeMessages.swift`. Numbers are big endian. A request is
//! refused as a whole: a short or long body, a value outside its limits, bytes left over.

mod reader;
mod writer;

use reader::Reader;

pub const MAXIMUM_RELEASED_FRAMES: usize = 16;
pub const MAXIMUM_SUPPLY_BYTES: usize = 512 * 1024;
pub const MAXIMUM_PICTURE_BYTES: usize = 3840 * 2160 + 1920 * 1080 * 2;
pub const MAXIMUM_INPUT_BYTES: i64 = 68_719_476_736;
pub const MAXIMUM_PICTURE_SIDE: i32 = 2048;
pub const MAXIMUM_EXTENSION_BYTES: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    WarmUp = 1,
    Open,
    Read,
    Supply,
    Seek,
    Release,
    Close,
    FirstFrame,
    Timing,
    Metadata,
    Artwork,
    Encode,
    Write,
    Finish,
}

impl Kind {
    pub fn new(value: u32) -> Option<Self> {
        use Kind::*;
        let all = [
            WarmUp, Open, Read, Supply, Seek, Release, Close, FirstFrame, Timing, Metadata, Artwork, Encode, Write,
            Finish,
        ];
        all.get(value.checked_sub(1)? as usize).copied()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pictures {
    pub width: i32,
    pub height: i32,
    pub thousandths_of_frame_rate: i32,
    pub key_frame_interval: i32,
    pub timescale: i32,
    pub bit_rate: i32,
    pub is_bt601: bool,
    pub is_full_range: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Sounds {
    pub input_rate: i32,
    pub input_channels: i32,
    pub rate: i32,
    pub channels: i32,
    pub bit_rate: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Pictures(Pictures),
    Sounds(Sounds),
}

/// Byte and text fields borrow the request.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Command<'a> {
    WarmUp,
    Open { stream: i64, size: i64, audio: bool, hardware: bool, ignore_edit_list: bool, edit_pixels: i32 },
    Read { stream: i64, released: Vec<i64> },
    Supply { stream: i64, offset: i64, bytes: Option<&'a [u8]> },
    Seek { stream: i64, value: i64, timescale: i32, released: Vec<i64> },
    Release { stream: i64, frames: Vec<i64> },
    Close { stream: i64 },
    FirstFrame { stream: i64, size: i64, width: i32, height: i32 },
    Timing { fragment: bool },
    Metadata { file_extension: &'a str },
    Artwork,
    Encode { stream: i64, format: Format },
    Write { stream: i64, time: i64, bytes: &'a [u8] },
    Finish { stream: i64 },
}

/// `None` where Swift refuses the request.
pub fn command(kind: Kind, data: &[u8]) -> Option<Command<'_>> {
    let mut reader = Reader(data);
    let command = read(kind, &mut reader)?;
    reader.0.is_empty().then_some(command)
}

fn read<'a>(kind: Kind, reader: &mut Reader<'a>) -> Option<Command<'a>> {
    Some(match kind {
        Kind::WarmUp => Command::WarmUp,
        Kind::Open => {
            let stream = stream(reader)?;
            let size = size(reader)?;
            let audio = reader.bool()?;
            let hardware = reader.bool()?;
            let [flags @ 0..=3] = reader.array()? else { return None };
            let ignore_edit_list = flags & 1 != 0;
            let edit_pixels = if flags & 2 == 0 { 0 } else { reader.int(1, i32::MAX)? };
            Command::Open { stream, size, audio, hardware, ignore_edit_list, edit_pixels }
        }
        Kind::Read => Command::Read { stream: stream(reader)?, released: frames(reader)? },
        Kind::Supply => Command::Supply {
            stream: stream(reader)?,
            offset: reader.long(0, MAXIMUM_INPUT_BYTES)?,
            bytes: if reader.bool()? { Some(reader.bytes(MAXIMUM_SUPPLY_BYTES)?) } else { None },
        },
        Kind::Seek => Command::Seek {
            stream: stream(reader)?,
            value: reader.long(0, i64::MAX)?,
            timescale: reader.int(1, i32::MAX)?,
            released: frames(reader)?,
        },
        Kind::Release => Command::Release { stream: stream(reader)?, frames: frames(reader)? },
        Kind::Close => Command::Close { stream: stream(reader)? },
        Kind::FirstFrame => Command::FirstFrame {
            stream: stream(reader)?,
            size: size(reader)?,
            width: reader.int(1, MAXIMUM_PICTURE_SIDE)?,
            height: reader.int(1, MAXIMUM_PICTURE_SIDE)?,
        },
        Kind::Timing => Command::Timing { fragment: reader.bool()? },
        Kind::Metadata => {
            Command::Metadata { file_extension: std::str::from_utf8(reader.bytes(MAXIMUM_EXTENSION_BYTES)?).ok()? }
        }
        Kind::Artwork => Command::Artwork,
        Kind::Encode => Command::Encode { stream: stream(reader)?, format: format(reader)? },
        Kind::Write => Command::Write {
            stream: stream(reader)?,
            time: reader.long(0, i64::MAX)?,
            bytes: reader.bytes(MAXIMUM_PICTURE_BYTES)?,
        },
        Kind::Finish => Command::Finish { stream: stream(reader)? },
    })
}

fn stream(reader: &mut Reader) -> Option<i64> {
    reader.long(1, i64::MAX)
}

fn size(reader: &mut Reader) -> Option<i64> {
    reader.long(1, MAXIMUM_INPUT_BYTES)
}

fn frames(reader: &mut Reader) -> Option<Vec<i64>> {
    let count = u32::from_be_bytes(reader.array()?) as usize;
    if count > MAXIMUM_RELEASED_FRAMES || count > reader.0.len() {
        return None;
    }
    let mut ids = Vec::with_capacity(count);
    for _ in 0..count {
        ids.push(stream(reader)?);
    }
    Some(ids)
}

fn format(reader: &mut Reader) -> Option<Format> {
    let positive = |reader: &mut Reader| reader.int(1, i32::MAX);
    let rate = |reader: &mut Reader| reader.int(8000, 192_000);
    if !reader.bool()? {
        return Some(Format::Sounds(Sounds {
            input_rate: rate(reader)?,
            input_channels: reader.int(1, 2)?,
            rate: rate(reader)?,
            channels: reader.int(1, 2)?,
            bit_rate: positive(reader)?,
        }));
    }
    let pictures = Pictures {
        width: positive(reader)?,
        height: positive(reader)?,
        thousandths_of_frame_rate: reader.int(1000, 240_000)?,
        key_frame_interval: positive(reader)?,
        timescale: positive(reader)?,
        bit_rate: positive(reader)?,
        is_bt601: reader.bool()?,
        is_full_range: reader.bool()?,
    };
    fits(pictures.width, pictures.height).then_some(Format::Pictures(pictures))
}

/// `MediaEncodeFormat.fits`: the size is the one `PlatformH264EncoderConfiguration.size(nearest:)` gives back.
/// Both sides must be positive.
fn fits(width: i32, height: i32) -> bool {
    let (short, long) = (f64::from(width.min(height)), f64::from(width.max(height)));
    let scale = (16.0 / short).max(1.0).min(2160.0 / short).min(3840.0 / long);
    let edge = |length: i32| ((f64::from(length) * scale / 2.0).round() as i64 * 2).max(16);
    edge(width) == i64::from(width) && edge(height) == i64::from(height)
}
