const PEERS: std::ops::RangeInclusive<i64> = 1..=0x00ff_ffff_ffff_ffff;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PeerId {
    pub namespace: i32,
    pub id: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MessageId {
    pub peer: PeerId,
    pub namespace: i32,
    pub id: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MediaId {
    pub namespace: i32,
    pub id: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DayDate {
    pub year: i64,
    pub month: i64,
    pub day: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MessageCursor {
    pub message: MessageId,
    pub timestamp: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChatCursor {
    pub peer: PeerId,
    pub pin_index: Option<i32>,
    pub namespace: i32,
    pub message: i32,
    pub timestamp: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkTarget<'a> {
    Username(&'a str),
    Channel(i64),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MessageLink<'a> {
    pub target: LinkTarget<'a>,
    pub message: i32,
    pub thread: Option<i32>,
}

struct Fields<'a>(&'a [u8]);

impl<'a> Fields<'a> {
    fn new(text: &'a str, prefix: &str, limit: usize) -> Option<Self> {
        (text.len() <= limit).then_some(())?;
        text.as_bytes().strip_prefix(prefix.as_bytes()).map(Self)
    }

    fn next(&mut self) -> Option<u8> {
        let (first, rest) = self.0.split_first()?;
        self.0 = rest;
        Some(*first)
    }

    fn number(&mut self, last: bool) -> Option<i64> {
        let first = self.next().filter(u8::is_ascii_digit)?;
        let mut value = i64::from(first - b'0');
        while let Some(byte) = self.next() {
            if byte == b':' {
                return (!last).then_some(value);
            }
            if first == b'0' || !byte.is_ascii_digit() {
                return None;
            }
            value = value.checked_mul(10)?.checked_add(i64::from(byte - b'0'))?;
        }
        last.then_some(value)
    }

    fn small(&mut self, last: bool) -> Option<i32> {
        self.number(last)?.try_into().ok()
    }

    fn peer(&mut self, last: bool) -> Option<PeerId> {
        let namespace = self.small(false).filter(|namespace| *namespace <= 2)?;
        let id = self.number(last).filter(|id| PEERS.contains(id))?;
        Some(PeerId { namespace, id })
    }

    fn message_namespace(&mut self) -> Option<i32> {
        self.small(false).filter(|namespace| *namespace != 2 && (0..=10).contains(namespace))
    }

    fn message(&mut self, last: bool) -> Option<MessageId> {
        let peer = self.peer(false)?;
        let namespace = self.message_namespace()?;
        let id = self.small(last).filter(|id| *id > 0)?;
        Some(MessageId { peer, namespace, id })
    }

    fn pin(&mut self) -> Option<i32> {
        if self.0.first() == Some(&b'-') {
            self.0 = self.0.strip_prefix(b"-1:")?;
            return Some(-1);
        }
        self.small(false).filter(|index| *index <= 10_000)
    }
}

pub fn peer_id(text: &str) -> Option<PeerId> {
    Fields::new(text, "peer:", 32)?.peer(true)
}

pub fn message_id(text: &str) -> Option<MessageId> {
    Fields::new(text, "message:", 54)?.message(true)
}

pub fn message_cursor(text: &str) -> Option<MessageCursor> {
    let mut fields = Fields::new(text, "m:", 80)?;
    let message = fields.message(false)?;
    let timestamp = fields.small(true)?;
    Some(MessageCursor { message, timestamp })
}

pub fn chat_cursor(text: &str) -> Option<ChatCursor> {
    let mut fields = Fields::new(text, "c:", 96)?;
    let peer = fields.peer(false)?;
    let pin = fields.pin()?;
    let namespace = fields.message_namespace()?;
    let message = fields.small(false)?;
    let timestamp = fields.small(true)?;
    Some(ChatCursor { peer, pin_index: (pin >= 0).then_some(pin), namespace, message, timestamp })
}

/// An integer written exactly as its `Display` would write it: no `+`, no leading zeros, no `-0`.
pub(crate) fn canonical<T: std::str::FromStr>(text: &str) -> Option<T> {
    let digits = text.strip_prefix('-').unwrap_or(text).as_bytes();
    let shaped = match digits {
        [b'0'] => digits.len() == text.len(),
        [b'1'..=b'9', rest @ ..] => rest.iter().all(u8::is_ascii_digit),
        _ => false,
    };
    if shaped { text.parse::<T>().ok() } else { None }
}

pub fn media_id(text: &str) -> Option<MediaId> {
    (text.len() <= 36).then_some(())?;
    let mut parts = text.split(':');
    let (kind, namespace, id) = (parts.next()?, parts.next()?, parts.next()?);
    if parts.next().is_some() || kind != "media" {
        return None;
    }
    let namespace = canonical::<i32>(namespace).filter(|n| (0..=15).contains(n) && *n != 9 && *n != 10)?;
    let id = canonical::<i64>(id).filter(|id| *id != 0)?;
    Some(MediaId { namespace, id })
}

pub fn day_date(text: &str) -> Option<DayDate> {
    (text.len() == 10).then_some(())?;
    let mut parts = text.split('-');
    let (year, month, day) = (parts.next()?, parts.next()?, parts.next()?);
    if parts.next().is_some()
        || year.len() != 4
        || month.len() != 2
        || day.len() != 2
        || ![year, month, day].into_iter().all(|part| part.bytes().all(|byte| byte.is_ascii_digit()))
    {
        return None;
    }
    let year = year.parse::<i64>().ok().filter(|year| (1970..=2099).contains(year))?;
    let month = month.parse::<i64>().ok().filter(|month| (1..=12).contains(month))?;
    let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    let days = match month {
        2 => 28 + i64::from(leap),
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    };
    let day = day.parse::<i64>().ok().filter(|day| (1..=days).contains(day))?;
    Some(DayDate { year, month, day })
}

pub(crate) fn is_word(text: &str) -> bool {
    text.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'_')
}

pub(crate) fn ends_cluster(text: &str, byte_end: usize) -> bool {
    byte_end == text.len() || telegram_characters::cluster_end(text, byte_end - 1) == byte_end
}

fn without_prefix<'a>(text: &'a str, prefixes: &[&str]) -> Option<&'a str> {
    prefixes.iter().find_map(|prefix| {
        let start = text.as_bytes().get(..prefix.len())?;
        (start.eq_ignore_ascii_case(prefix.as_bytes()) && ends_cluster(text, prefix.len()))
            .then(|| &text[prefix.len()..])
    })
}

fn split_once_separator(text: &str, sep: u8) -> (&str, Option<&str>) {
    for (index, byte) in text.bytes().enumerate() {
        if byte == sep && ends_cluster(text, index + 1) {
            return (&text[..index], Some(&text[index + 1..]));
        }
    }
    (text, None)
}

fn split_separator(text: &str, sep: u8) -> impl Iterator<Item = &str> {
    let mut start = 0;
    let mut bytes = text.bytes().enumerate();
    let mut done = false;
    std::iter::from_fn(move || {
        if done {
            return None;
        }
        for (index, byte) in bytes.by_ref() {
            if byte == sep && ends_cluster(text, index + 1) {
                let part = &text[start..index];
                start = index + 1;
                return Some(part);
            }
        }
        done = true;
        Some(&text[start..])
    })
}

pub(crate) fn trimmed(text: &str) -> &str {
    text.trim_matches(|letter: char| letter.is_whitespace() || letter == '\u{200B}')
}

pub fn message_link(text: &str) -> Option<MessageLink<'_>> {
    if !(6..=256).contains(&text.len()) || text.contains('\0') || trimmed(text) != text {
        return None;
    }
    let body = without_prefix(text, &["https://", "http://"]).unwrap_or(text);
    let path = without_prefix(body, &["t.me/", "telegram.me/", "telegram.dog/", "www.t.me/"])?;
    let path = split_once_separator(path, b'#').0;
    let path = split_once_separator(path, b'?').0;
    let mut segments = split_separator(path, b'/').filter(|segment| !segment.is_empty());
    let first = segments.next()?;
    let target = if first == "c" {
        LinkTarget::Channel(canonical::<i64>(segments.next()?).filter(|id| *id > 0)?)
    } else {
        ((3..=64).contains(&first.len()) && is_word(first)).then_some(LinkTarget::Username(first))?
    };
    let id = |segment: &str| canonical::<i32>(segment).filter(|id| *id > 0);
    let one = id(segments.next()?)?;
    let (thread, message) = match segments.next() {
        Some(two) => (Some(one), id(two)?),
        None => (None, one),
    };
    segments.next().is_none().then_some(MessageLink { target, message, thread })
}

#[cfg(test)]
mod tests {
    use super::canonical;

    fn reference<T: std::str::FromStr + ToString>(text: &str) -> Option<T> {
        text.parse::<T>().ok().filter(|value| value.to_string() == text)
    }

    #[test]
    fn canonical_matches_the_written_back_number() {
        let mut texts: Vec<String> =
            ["", "-", "+", "+5", "-0", "0", "00", "-00", "007", "-007", " 1", "1 ", "1_0", "١٢٣", "-٣"]
                .into_iter()
                .map(String::from)
                .collect();
        for value in [
            i64::MIN,
            i64::MIN + 1,
            -4_294_967_297,
            i64::from(i32::MIN) - 1,
            i64::from(i32::MIN),
            -10,
            -9,
            -1,
            0,
            1,
            9,
            10,
            99,
            100,
        ] {
            texts.push(value.to_string());
        }
        for value in [i64::from(i32::MAX), i64::from(i32::MAX) + 1, 4_294_967_296, i64::MAX - 1, i64::MAX] {
            texts.push(value.to_string());
            texts.push(format!("-{value}"));
            texts.push(format!("0{value}"));
            texts.push(format!("+{value}"));
        }
        texts.push("9223372036854775808".into());
        texts.push("-9223372036854775809".into());
        texts.push("99999999999999999999".into());
        for number in -1200..1200 {
            texts.push(number.to_string());
            texts.push(format!("{number}0"));
            texts.push(format!("0{number}"));
        }
        for text in &texts {
            assert_eq!(canonical::<i32>(text), reference::<i32>(text), "{text:?}");
            assert_eq!(canonical::<i64>(text), reference::<i64>(text), "{text:?}");
        }
    }
}
