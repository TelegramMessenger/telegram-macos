#![forbid(unsafe_code)]

use telegram_isolated_payload::Reader;

mod sound;
pub use sound::{Sound, Voice};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Frame<'a> {
    pub microseconds: u32,
    pub is_key: bool,
    pub bytes: &'a [u8],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Film<'a> {
    pub codec: u8,
    pub width: u16,
    pub height: u16,
    pub frames: Vec<Frame<'a>>,
}

fn read_film<'a, T>(
    bytes: &'a [u8],
    start: impl FnOnce(usize) -> T,
    mut frame: impl FnMut(&mut T, Frame<'a>),
) -> Option<(u8, u16, u16, T)> {
    let mut r = Reader(bytes);
    let codec = r.byte()?;
    let width = u16::from_be_bytes(r.take()?);
    let height = u16::from_be_bytes(r.take()?);
    let count = r.count(512)?;
    if !(1..=5).contains(&codec)
        || !(1..=4096).contains(&width)
        || !(1..=4096).contains(&height)
        || count == 0
        || count > r.0.len() / 9
    {
        return None;
    }
    let mut frames = start(count);
    for _ in 0..count {
        let microseconds = u32::from_be_bytes(r.take()?);
        if microseconds > 60_000_000 {
            return None;
        }
        frame(&mut frames, Frame {
            microseconds,
            is_key: r.flag()?,
            bytes: r.bytes(8 << 20)?,
        });
    }
    r.end((codec, width, height, frames))
}

impl<'a> Film<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let (codec, width, height, frames) = read_film(bytes, Vec::with_capacity, Vec::push)?;
        Some(Self { codec, width, height, frames })
    }

    pub fn validates(bytes: &[u8]) -> bool {
        read_film(bytes, |_| (), |_, _| {}).is_some()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Header<'a> {
    pub container: &'a str,
    pub rotation: i32,
    pub slice: &'a [u8],
}

fn little(r: &mut Reader<'_>) -> Option<i32> {
    Some(i32::from_le_bytes(r.take()?))
}

fn tl_text<'a>(r: &mut Reader<'a>) -> Option<&'a str> {
    let first = r.byte()?;
    let (count, head) = if first == 254 {
        let [a, b, c] = r.take::<3>()?;
        (usize::from(a) | (usize::from(b) << 8) | (usize::from(c) << 16), 4)
    } else {
        (usize::from(first), 1)
    };
    let text = std::str::from_utf8(r.0.split_off(..count)?).ok()?;
    r.0 = r.0.get((4 - (head + count) % 4) % 4..).unwrap_or_default();
    Some(text.strip_prefix('\u{feff}').unwrap_or(text))
}

fn header_fields<'a>(r: &mut Reader<'a>, label: impl FnOnce(&mut Reader<'a>) -> Option<()>) -> Option<(&'a str, i32, usize)> {
    if little(r)? != 0xa12e_810d_u32 as i32 { return None; }
    let container = tl_text(r)?;
    if container.len() > 32 { return None; }
    let _ = little(r)?;
    if little(r)? <= 0 { return None; }
    let offset = usize::try_from(little(r)?).ok()?;
    label(r)?;
    let rotation = little(r)?;
    let _ = little(r)?;
    Some((container, rotation, offset))
}

pub fn compact_header(remaining: u64, bytes: &[u8]) -> Option<(&str, i32, usize)> {
    let mut r = Reader(bytes);
    let fields = header_fields(&mut r, |_| Some(()))?;
    (r.0.is_empty() && (fields.2 as u64) < remaining).then_some(fields)
}

impl<'a> Header<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut r = Reader(bytes);
        let (container, rotation, offset) = header_fields(&mut r, |r| tl_text(r).map(|_| ()))?;
        let slice = r.0.get(offset..)?;
        (!slice.is_empty()).then_some(Self { container, rotation, slice })
    }
}
