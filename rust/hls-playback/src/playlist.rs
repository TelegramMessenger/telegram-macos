// Ported with the Swift from hls.js v1.7.3 (src/loader/m3u8-parser.ts, src/loader/fragment.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

use std::ops::Range;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PlaylistError {
    NotUtf8,
    NotPlaylist,
    MissingInit,
    Duplicate(&'static str),
    SequenceAfterSegment,
    Malformed(&'static str),
    NoSegments,
    SeveralResources,
    /// It describes the file that it names, and that is not the one it came with.
    AnotherFile(String),
    PastEndOfFile,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Segment {
    pub start: f64,
    pub duration: f64,
    pub bytes: Range<i64>,
}

impl Segment {
    pub fn end(&self) -> f64 {
        self.start + self.duration
    }
}

/// The segments of one quality, all of them ranges of one file. A playlist is a whole file of a message, so it is
/// complete without an end mark, and the header of the file is known without a range for it.
#[derive(Clone, Debug, PartialEq)]
pub struct Playlist {
    pub target_duration: i64,
    pub media_sequence: i64,
    pub init: Range<i64>,
    pub resource: String,
    pub segments: Vec<Segment>,
    pub duration: f64,
}

fn is_space(character: char) -> bool {
    let ends_line = matches!(character, '\n'..='\r' | '\u{85}' | '\u{2028}' | '\u{2029}');
    character == '\u{200b}' || character.is_whitespace() && !ends_line
}

fn trim(text: &str) -> &str {
    // An ASCII edge that is neither a space nor a tab stops `trim_matches` at once; only the rest needs the Unicode test.
    if let [first, .., last] | [first @ last] = text.as_bytes()
        && first.is_ascii()
        && last.is_ascii()
        && !matches!(first, b' ' | b'\t')
        && !matches!(last, b' ' | b'\t')
    {
        return text;
    }
    text.trim_matches(is_space)
}

/// Exactly the digits of `text`, when there are between one and eighteen of them.
fn digits(text: &str) -> Option<i64> {
    let bytes = text.as_bytes();
    if bytes.is_empty() || bytes.len() > 18 {
        return None;
    }
    bytes.iter().try_fold(0i64, |value, &byte| byte.is_ascii_digit().then(|| value * 10 + i64::from(byte - b'0')))
}

/// `str::parse::<i64>` for the sizes that are plain digits.
fn size(text: &str) -> Option<i64> {
    match digits(text) {
        Some(size) => Some(size),
        None => text.parse::<i64>().ok().filter(|&size| size >= 0),
    }
}

const POWERS: [i64; 16] = [
    1,
    10,
    100,
    1_000,
    10_000,
    100_000,
    1_000_000,
    10_000_000,
    100_000_000,
    1_000_000_000,
    10_000_000_000,
    100_000_000_000,
    1_000_000_000_000,
    10_000_000_000_000,
    100_000_000_000_000,
    1_000_000_000_000_000,
];

/// `str::parse::<f64>`. Up to fifteen plain digits are an integer below 2^53 over a power of ten, both exact, so one
/// division rounds the same way that the parser does.
fn seconds(text: &str) -> Option<f64> {
    let (whole, fraction) = text.split_once('.').unwrap_or((text, ""));
    if whole.len() + fraction.len() <= 15 && (!fraction.is_empty() || whole.len() == text.len()) {
        let fraction_value = if fraction.is_empty() { Some(0) } else { digits(fraction) };
        if let (Some(whole), Some(fraction_value)) = (digits(whole), fraction_value) {
            let scale = POWERS[fraction.len()];
            return Some((whole * scale + fraction_value) as f64 / scale as f64);
        }
    }
    text.parse().ok()
}

fn lines(text: &str) -> impl Iterator<Item = &str> {
    let mut rest = text;
    std::iter::from_fn(move || {
        if rest.is_empty() {
            return None;
        }
        let bytes = rest.as_bytes();
        let (mut line, ends, next) = match bytes.iter().position(|&byte| byte == b'\n') {
            Some(end) => (&rest[..end], 2, &rest[end + 1..]),
            None => (rest, 1, ""),
        };
        rest = next;
        for _ in 0..ends {
            line = line.strip_suffix('\r').unwrap_or(line);
        }
        Some(line)
    })
}

fn whole_number(text: &str) -> Option<i64> {
    let digits = text.trim_start_matches(' ');
    if digits.bytes().all(|byte| byte.is_ascii_digit()) { digits.parse().ok() } else { None }
}

/// `<length>[@<offset>]`
fn byte_range(text: &str) -> Option<(i64, Option<i64>)> {
    match trim(text).split_once('@') {
        Some((length, offset)) => Some((size(length)?, Some(size(offset)?))),
        None => Some((size(trim(text))?, None)),
    }
}

fn resolve((length, offset): (i64, Option<i64>), default: i64, tag: &'static str) -> Result<Range<i64>, PlaylistError> {
    let start = offset.unwrap_or(default);
    Ok(start..start.checked_add(length).ok_or(PlaylistError::Malformed(tag))?)
}

/// `KEY=value,KEY="quoted, value"`
fn attributes(mut text: &str) -> impl Iterator<Item = (&str, &str)> {
    std::iter::from_fn(move || {
        let (key, rest) = text.split_once('=')?;
        let (value, rest) = match rest.strip_prefix('"') {
            Some(quoted) => quoted.split_once('"').unwrap_or((quoted, "")),
            None => {
                let end = rest.find(',').unwrap_or(rest.len());
                (trim(&rest[..end]), &rest[end..])
            }
        };
        text = rest.split_once(',').map_or("", |(_, rest)| rest);
        Some((trim(key), value))
    })
}

fn set<T>(slot: &mut Option<T>, tag: &'static str, value: Option<T>) -> Result<(), PlaylistError> {
    if slot.is_some() {
        return Err(PlaylistError::Duplicate(tag));
    }
    *slot = Some(value.ok_or(PlaylistError::Malformed(tag))?);
    Ok(())
}

impl Playlist {
    pub fn parse(bytes: &[u8]) -> Result<Self, PlaylistError> {
        let text = str::from_utf8(bytes).map_err(|_| PlaylistError::NotUtf8)?;
        let mut lines = lines(text.strip_prefix('\u{feff}').unwrap_or(text));
        if lines.find(|line| !line.chars().all(char::is_whitespace)) != Some("#EXTM3U") {
            return Err(PlaylistError::NotPlaylist);
        }

        let (mut version, mut target_duration, mut media_sequence) = (None, None, None);
        let (mut kind, mut end) = (None, None);
        let (mut init, mut resource) = (None, None);
        let mut segments: Vec<Segment> = Vec::new();
        let mut total = 0.0;
        let (mut duration, mut range) = (None, None);
        let mut note_resource = |uri| match *resource.get_or_insert(uri) {
            known if known == uri => Ok(()),
            _ => Err(PlaylistError::SeveralResources),
        };

        for line in lines.map(trim).filter(|line| !line.is_empty()) {
            if !line.starts_with('#') {
                note_resource(line)?;
                let range = range.take().ok_or(PlaylistError::Malformed("EXT-X-BYTERANGE"))?;
                let previous_end = segments.last().map_or(0, |segment| segment.bytes.end);
                let bytes = resolve(range, previous_end, "EXT-X-BYTERANGE")?;
                let duration = duration.take().unwrap_or(0.0);
                segments.push(Segment { start: total, duration, bytes });
                total += duration;
                if !total.is_finite() {
                    return Err(PlaylistError::Malformed("EXTINF"));
                }
                continue;
            }
            let (tag, value) = match line.as_bytes().iter().position(|&byte| byte == b':') {
                Some(colon) => (&line[..colon], &line[colon + 1..]),
                None => (line, ""),
            };
            match tag {
                "#EXTINF" => {
                    let seconds = seconds(trim(value.find(',').map_or(value, |comma| &value[..comma])));
                    let seconds = seconds.filter(|seconds| seconds.is_finite() && *seconds >= 0.0);
                    duration = Some(seconds.ok_or(PlaylistError::Malformed("EXTINF"))?);
                }
                "#EXT-X-BYTERANGE" => {
                    range = Some(byte_range(value).ok_or(PlaylistError::Malformed("EXT-X-BYTERANGE"))?);
                }
                "#EXT-X-MAP" => {
                    let malformed = || PlaylistError::Malformed("EXT-X-MAP");
                    let find = |name| attributes(value).filter(|(key, _)| *key == name).last().map(|(_, value)| value);
                    note_resource(find("URI").filter(|uri| !uri.is_empty()).ok_or_else(malformed)?)?;
                    if let Some(range) = find("BYTERANGE") {
                        init = Some(resolve(byte_range(range).ok_or_else(malformed)?, 0, "EXT-X-MAP")?);
                    }
                }
                "#EXT-X-VERSION" => set(&mut version, "EXT-X-VERSION", whole_number(value))?,
                "#EXT-X-TARGETDURATION" => {
                    let seconds = whole_number(value).map(|seconds| seconds.max(1));
                    set(&mut target_duration, "EXT-X-TARGETDURATION", seconds)?;
                }
                "#EXT-X-MEDIA-SEQUENCE" => {
                    if media_sequence.is_none() && !segments.is_empty() {
                        return Err(PlaylistError::SequenceAfterSegment);
                    }
                    set(&mut media_sequence, "EXT-X-MEDIA-SEQUENCE", whole_number(value))?;
                }
                "#EXT-X-PLAYLIST-TYPE" => set(&mut kind, "EXT-X-PLAYLIST-TYPE", Some(()))?,
                "#EXT-X-ENDLIST" => set(&mut end, "EXT-X-ENDLIST", Some(()))?,
                _ => {}
            }
        }

        let first = segments.first().ok_or(PlaylistError::NoSegments)?.bytes.start;
        let target_duration = match target_duration {
            Some(seconds) => seconds,
            None => {
                let longest = segments.iter().map(|segment| segment.duration).fold(0.0, f64::max).ceil();
                if longest >= i64::MAX as f64 {
                    return Err(PlaylistError::Malformed("EXTINF"));
                }
                (longest as i64).max(1)
            }
        };
        Ok(Self {
            target_duration,
            media_sequence: media_sequence.unwrap_or(0),
            init: init.or((first > 0).then_some(0..first)).ok_or(PlaylistError::MissingInit)?,
            resource: resource.ok_or(PlaylistError::NoSegments)?.to_owned(),
            segments,
            duration: total,
        })
    }

    /// The playlist of a file of Telegram, whose bytes it must not exceed.
    pub fn of_file(bytes: &[u8], file: i64, size: i64) -> Result<Self, PlaylistError> {
        let playlist = Self::parse(bytes)?;
        if playlist.resource != format!("mtproto:{file}") {
            return Err(PlaylistError::AnotherFile(playlist.resource));
        }
        if playlist.init.end > size || playlist.segments.iter().any(|segment| segment.bytes.end > size) {
            return Err(PlaylistError::PastEndOfFile);
        }
        Ok(playlist)
    }

    pub fn mean_duration(&self) -> f64 {
        if self.segments.is_empty() { 0.0 } else { self.duration / self.segments.len() as f64 }
    }

    /// The segment that plays at `time`. Before the start it is the first one, after the end there is none.
    pub fn index_at(&self, time: f64) -> Option<usize> {
        if time >= self.duration {
            return None;
        }
        let index = if time < 0.0 { 0 } else { self.segments.partition_point(|segment| segment.end() <= time) };
        (index < self.segments.len()).then_some(index)
    }

    /// The bytes from the start of the file that hold its first seconds.
    pub fn opening(&self, seconds: f64) -> Option<Range<i64>> {
        let mut total = 0.0;
        let mut end = 0;
        for segment in &self.segments {
            end = end.max(segment.bytes.end);
            total += segment.duration;
            if total >= seconds {
                break;
            }
        }
        (end > 0).then(|| 0..end.max(self.init.end))
    }
}
