use crate::numbers::{position, seconds, whole};
use std::ops::Range;
use telegram_characters::{cluster_end, is_same};

const TWO_TO_63: f64 = 9_223_372_036_854_775_808.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tag {
    Extinf,
    ByteRange,
    Map,
    Version,
    TargetDuration,
    MediaSequence,
    PlaylistType,
    EndList,
}

impl Tag {
    pub const fn name(self) -> &'static str {
        match self {
            Self::Extinf => "EXTINF",
            Self::ByteRange => "EXT-X-BYTERANGE",
            Self::Map => "EXT-X-MAP",
            Self::Version => "EXT-X-VERSION",
            Self::TargetDuration => "EXT-X-TARGETDURATION",
            Self::MediaSequence => "EXT-X-MEDIA-SEQUENCE",
            Self::PlaylistType => "EXT-X-PLAYLIST-TYPE",
            Self::EndList => "EXT-X-ENDLIST",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlaylistError {
    NotM3u8,
    MissingInitSegment,
    DuplicateTag(Tag),
    MediaSequenceAfterSegment,
    MalformedTag(Tag),
    NoSegments,
    MultipleResources,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Segment {
    pub start: f64,
    pub duration: f64,
    pub bytes: Range<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Playlist<'a> {
    pub target_duration: i64,
    pub media_sequence: i64,
    pub init: Range<i64>,
    pub resource: &'a str,
    pub total_duration: f64,
}

#[derive(Clone, Copy)]
struct ByteRange {
    length: i64,
    offset: Option<i64>,
}

impl ByteRange {
    fn read(text: &str) -> Option<Self> {
        let (length, offset) = split(trimmed(text), b'@');
        Some(Self {
            length: position(length)?,
            offset: match offset {
                Some(offset) => Some(position(offset)?),
                None => None,
            },
        })
    }

    fn after(self, start: i64) -> Option<Range<i64>> {
        let start = self.offset.unwrap_or(start);
        Some(start..start.checked_add(self.length)?)
    }
}

pub fn read_playlist<'a>(text: &'a str, mut add: impl FnMut(Segment)) -> Result<Playlist<'a>, PlaylistError> {
    use PlaylistError::*;

    let mut lines = Lines { rest: text.strip_prefix('\u{feff}').unwrap_or(text) };
    let header = lines.find(|line| !is_blank(line));
    if header != Some("#EXTM3U") {
        return Err(NotM3u8);
    }

    let (mut has_version, mut has_type, mut has_end) = (false, false, false);
    let (mut target_duration, mut media_sequence) = (None, None);
    let mut init: Option<Range<i64>> = None;
    let mut resource: Option<&'a str> = None;
    let mut first_start = None;
    let mut last_end = 0;
    let (mut total_duration, mut longest) = (0.0f64, 0.0f64);
    let mut duration: Option<f64> = None;
    let mut byte_range: Option<ByteRange> = None;

    let note = |resource: &mut Option<&'a str>, uri: &'a str| match *resource {
        Some(known) if !is_same(known, uri) => Err(MultipleResources),
        Some(_) => Ok(()),
        None => {
            *resource = Some(uri);
            Ok(())
        }
    };

    for line in lines {
        let line = trimmed(line);
        if line.is_empty() {
            continue;
        }
        if !has_mark(line, 0, b'#') {
            note(&mut resource, line)?;
            let bytes = byte_range.take().ok_or(MalformedTag(Tag::ByteRange))?;
            let bytes = bytes.after(last_end).ok_or(MalformedTag(Tag::ByteRange))?;
            let length = duration.take().unwrap_or(0.0);
            let end = total_duration + length;
            if !end.is_finite() {
                return Err(MalformedTag(Tag::Extinf));
            }
            first_start.get_or_insert(bytes.start);
            last_end = bytes.end;
            longest = longest.max(length);
            add(Segment { start: total_duration, duration: length, bytes });
            total_duration = end;
            continue;
        }
        let (tag, value) = split(line, b':');
        let value = value.unwrap_or("");
        match tag {
            "#EXTINF" => {
                duration = Some(seconds(trimmed(split(value, b',').0)).ok_or(MalformedTag(Tag::Extinf))?);
            }
            "#EXT-X-BYTERANGE" => {
                byte_range = Some(ByteRange::read(value).ok_or(MalformedTag(Tag::ByteRange))?);
            }
            "#EXT-X-MAP" => {
                let attributes = Attributes::read(value);
                let uri = attributes.uri.filter(|uri| !uri.is_empty()).ok_or(MalformedTag(Tag::Map))?;
                note(&mut resource, uri)?;
                if let Some(bytes) = attributes.byte_range {
                    let bytes = ByteRange::read(bytes).and_then(|bytes| bytes.after(0));
                    init = Some(bytes.ok_or(MalformedTag(Tag::Map))?);
                }
            }
            "#EXT-X-VERSION" => {
                once(has_version, Tag::Version)?;
                whole(value).ok_or(MalformedTag(Tag::Version))?;
                has_version = true;
            }
            "#EXT-X-TARGETDURATION" => {
                once(target_duration.is_some(), Tag::TargetDuration)?;
                target_duration = Some(whole(value).ok_or(MalformedTag(Tag::TargetDuration))?.max(1));
            }
            "#EXT-X-MEDIA-SEQUENCE" => {
                once(media_sequence.is_some(), Tag::MediaSequence)?;
                if first_start.is_some() {
                    return Err(MediaSequenceAfterSegment);
                }
                media_sequence = Some(whole(value).ok_or(MalformedTag(Tag::MediaSequence))?);
            }
            "#EXT-X-PLAYLIST-TYPE" => {
                once(has_type, Tag::PlaylistType)?;
                has_type = true;
            }
            "#EXT-X-ENDLIST" => {
                once(has_end, Tag::EndList)?;
                has_end = true;
            }
            _ => {}
        }
    }

    let (Some(first_start), Some(resource)) = (first_start, resource) else {
        return Err(NoSegments);
    };
    let target_duration = match target_duration {
        Some(seconds) => seconds,
        None if longest.ceil() < TWO_TO_63 => (longest.ceil() as i64).max(1),
        None => return Err(MalformedTag(Tag::Extinf)),
    };
    let init = init.or((first_start > 0).then_some(0..first_start)).ok_or(MissingInitSegment)?;
    Ok(Playlist { target_duration, media_sequence: media_sequence.unwrap_or(0), init, resource, total_duration })
}

fn once(is_known: bool, tag: Tag) -> Result<(), PlaylistError> {
    if is_known { Err(PlaylistError::DuplicateTag(tag)) } else { Ok(()) }
}

struct Lines<'a> {
    rest: &'a str,
}

impl<'a> Iterator for Lines<'a> {
    type Item = &'a str;

    fn next(&mut self) -> Option<&'a str> {
        if self.rest.is_empty() {
            return None;
        }
        let Some((line, rest)) = self.rest.split_once('\n') else {
            let line = std::mem::take(&mut self.rest);
            return Some(line.strip_suffix('\r').unwrap_or(line));
        };
        self.rest = rest;
        let line = line.strip_suffix('\r').unwrap_or(line);
        Some(line.strip_suffix('\r').unwrap_or(line))
    }
}

fn is_blank(line: &str) -> bool {
    let mut start = 0;
    while let Some(letter) = line[start..].chars().next() {
        if !letter.is_whitespace() {
            return false;
        }
        start = cluster_end(line, start);
    }
    true
}

fn is_space(letter: char) -> bool {
    matches!(
        letter,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

fn trimmed(text: &str) -> &str {
    if is_written(text) {
        return text;
    }
    let inner = text.trim_matches([' ', '\t']);
    if inner.is_empty() || is_written(inner) { inner } else { text.trim_matches(is_space) }
}

fn is_written(text: &str) -> bool {
    let ends = text.as_bytes().first().zip(text.as_bytes().last());
    ends.is_some_and(|(first, last)| {
        [first, last].iter().all(|&&byte| byte.is_ascii() && byte != b' ' && byte != b'\t')
    })
}

fn has_mark(text: &str, start: usize, mark: u8) -> bool {
    let bytes = &text.as_bytes()[start..];
    bytes[0] == mark && (bytes.get(1).is_none_or(u8::is_ascii) || cluster_end(text, start) == start + 1)
}

fn split(text: &str, mark: u8) -> (&str, Option<&str>) {
    let mut start = 0;
    while let Some(offset) = text.as_bytes()[start..].iter().position(|&byte| byte == mark) {
        let index = start + offset;
        if has_mark(text, index, mark) {
            return (&text[..index], Some(&text[index + 1..]));
        }
        start = index + 1;
    }
    (text, None)
}

#[derive(Default)]
struct Attributes<'a> {
    uri: Option<&'a str>,
    byte_range: Option<&'a str>,
}

impl<'a> Attributes<'a> {
    fn read(text: &'a str) -> Self {
        let mut found = Self::default();
        let mut start = 0;
        while let Some(equals) = letter(text, start, b'=') {
            let key = text[start..equals].trim_matches(is_space);
            let mut cursor = equals + 1;
            let value;
            if cursor < text.len() && has_mark(text, cursor, b'"') {
                let end = letter(text, cursor + 1, b'"');
                value = &text[cursor + 1..end.unwrap_or(text.len())];
                cursor = end.map_or(text.len(), |end| end + 1);
            } else {
                let end = letter(text, cursor, b',').unwrap_or(text.len());
                value = text[cursor..end].trim_matches(is_space);
                cursor = end;
            }
            match key {
                "URI" => found.uri = Some(value),
                "BYTERANGE" => found.byte_range = Some(value),
                _ => {}
            }
            let Some(comma) = letter(text, cursor, b',') else { break };
            start = comma + 1;
        }
        found
    }
}

fn letter(text: &str, start: usize, mark: u8) -> Option<usize> {
    let bytes = text.as_bytes();
    let mut index = start;
    while index < bytes.len() {
        let end = cluster_end(text, index);
        if bytes[index] == mark && end == index + 1 {
            return Some(index);
        }
        index = end;
    }
    None
}
