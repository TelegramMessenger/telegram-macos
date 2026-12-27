pub mod rich;

use crate::{Marks, Node, escape, escape::write_json, number::write_integer};
use std::borrow::Cow;
use std::ops::Range;
use telegram_characters::cluster_end;

const MAX_PAGE: usize = 64 << 20;
const MAX_MESSAGE: usize = 1 << 20;
const MAX_MARKS: usize = 4096;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum BodyFormat {
    Html,
    Json,
    Both,
}

#[derive(Debug)]
pub struct BodyRanges {
    pub html: Range<usize>,
    pub json: Range<usize>,
}

#[derive(Default, Debug)]
pub struct BodyPage {
    pub bytes: Vec<u8>,
    pub messages: Vec<Option<BodyRanges>>,
}

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (bytes, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*bytes)
    }

    fn record(&mut self) -> Option<&'a [u8]> {
        let n = u32::from_le_bytes(self.take()?) as usize;
        let (bytes, rest) = self.0.split_at_checked(n)?;
        self.0 = rest;
        Some(bytes)
    }

    fn text(&mut self) -> Option<&'a str> {
        std::str::from_utf8(self.record()?).ok()
    }
}

#[derive(Clone, Copy)]
enum Kind<'a> {
    Bold,
    Italic,
    Underline,
    Strike,
    Spoiler,
    Quote,
    Code,
    Pre(&'a str),
    Link(&'a str),
    Url,
    Email,
    Phone,
    Mention,
    User(i64),
    Hashtag(bool),
    Command,
    Card,
    Emoji(i64),
    Plain,
}

struct Mark<'a> {
    range: Range<i32>,
    kind: Kind<'a>,
    place: Range<usize>,
    units: usize,
}

impl<'a> Input<'a> {
    fn mark(&mut self) -> Option<Mark<'a>> {
        use Kind::*;
        let start = i32::from_le_bytes(self.take()?);
        let end = i32::from_le_bytes(self.take()?);
        let kind = match self.take::<1>()?[0] {
            0 => Bold,
            1 => Italic,
            2 => Underline,
            3 => Strike,
            4 => Spoiler,
            5 => Quote,
            6 => Code,
            7 => Pre(self.text()?),
            8 => Link(self.text()?),
            9 => Url,
            10 => Email,
            11 => Phone,
            12 => Mention,
            13 => User(i64::from_le_bytes(self.take()?)),
            14 => Hashtag(false),
            15 => Command,
            16 => Card,
            17 => Emoji(i64::from_le_bytes(self.take()?)),
            18 => Plain,
            _ => return None,
        };
        Some(Mark { range: start..end, kind, place: 0..0, units: 0 })
    }
}

pub fn message_bodies(page: &[u8], format: BodyFormat) -> Option<BodyPage> {
    let mut bytes = Vec::new();
    let mut scratch = Scratch::default();
    let messages = records(page, |record| {
        let start = bytes.len();
        let ranges = message(record, format, &mut bytes, &mut scratch);
        if ranges.is_none() {
            bytes.truncate(start);
        }
        ranges
    })?;
    Some(BodyPage { bytes, messages })
}

fn records<'a, T>(page: &'a [u8], mut render: impl FnMut(&'a [u8]) -> Option<T>) -> Option<Vec<Option<T>>> {
    if page.len() > MAX_PAGE {
        return None;
    }
    let mut input = Input(page);
    let mut messages = Vec::new();
    while !input.0.is_empty() {
        if messages.len() == 5000 {
            return None;
        }
        let record = input.record()?;
        messages.push(if record.len() > MAX_MESSAGE { None } else { render(record) });
    }
    Some(messages)
}

#[derive(Default)]
struct Scratch<'a> {
    marks: Vec<Mark<'a>>,
    edges: Vec<(usize, bool, usize)>,
    places: Vec<usize>,
    active: Vec<usize>,
    runs: Vec<Run<'a>>,
    closes: Vec<&'static [u8]>,
}

struct Text<'a> {
    text: &'a str,
    units: Vec<u16>,
}

fn width(byte: u8) -> u8 {
    u8::from((byte as i8) >= -64) + u8::from(byte >= 0xf0)
}

fn units(bytes: &[u8]) -> usize {
    bytes.chunks(127).map(|part| usize::from(part.iter().fold(0, |sum, &byte| sum + width(byte)))).sum()
}

#[derive(Default)]
struct Cursor {
    byte: usize,
    unit: usize,
}

impl Cursor {
    fn seek(&mut self, text: &str, unit: usize) -> Option<usize> {
        let bytes = text.as_bytes();
        while let Some(block) = bytes.get(self.byte..self.byte + 32) {
            let next = self.unit + units(block);
            if next > unit {
                break;
            }
            self.byte += 32;
            self.unit = next;
        }
        while self.unit < unit {
            self.unit += usize::from(width(*bytes.get(self.byte)?));
            self.byte += 1;
        }
        while !text.is_char_boundary(self.byte) {
            self.byte += 1;
        }
        (self.unit == unit).then_some(self.byte)
    }
}

fn find_places(text: &str, edges: &[(usize, bool, usize)], places: &mut Vec<usize>) -> Option<()> {
    let mut cursor = Cursor::default();
    places.clear();
    for &(unit, ..) in edges {
        places.push(cursor.seek(text, unit)?);
    }
    Some(())
}

impl<'a> Text<'a> {
    fn len(&self) -> usize {
        if self.units.is_empty() { self.text.len() } else { self.units.len() }
    }

    fn piece(&self, range: Range<usize>) -> Cow<'a, str> {
        if self.units.is_empty() {
            Cow::Borrowed(&self.text[range])
        } else {
            Cow::Owned(String::from_utf16_lossy(&self.units[range]))
        }
    }
}

fn message<'a>(
    record: &'a [u8],
    format: BodyFormat,
    out: &mut Vec<u8>,
    scratch: &mut Scratch<'a>,
) -> Option<BodyRanges> {
    let start = out.len();
    let runs = segments(record, format, out, scratch)?.runs;
    let split = out.len();
    if let Some(runs) = runs {
        out.push(b'[');
        for (index, run) in runs.iter().enumerate() {
            out.extend_from_slice(if index == 0 { b"\n  {" } else { b",\n  {" });
            run.write(out);
            out.extend_from_slice(b"\n  }");
        }
        out.extend_from_slice(if runs.is_empty() { b"\n\n]" } else { b"\n]" });
    }
    (out.len() <= MAX_PAGE).then_some(BodyRanges { html: start..split, json: split..out.len() })
}

struct Segments<'a, 's> {
    text: &'a str,
    runs: Option<&'s [Run<'a>]>,
}

fn segments<'a, 's>(
    record: &'a [u8],
    format: BodyFormat,
    out: &mut Vec<u8>,
    scratch: &'s mut Scratch<'a>,
) -> Option<Segments<'a, 's>> {
    if out.len() >= MAX_PAGE {
        return None;
    }
    let mut input = Input(record);
    let text = input.text()?;
    let mut source = Text { text, units: Vec::new() };
    let ascii = text.is_ascii();
    let length = if ascii { text.len() } else { units(text.as_bytes()) };
    let Scratch { marks, edges, places, active, runs, closes } = scratch;
    marks.clear();
    edges.clear();
    active.clear();
    runs.clear();
    while !input.0.is_empty() {
        if marks.len() == MAX_MARKS {
            return None;
        }
        let mut mark = input.mark()?;
        let from = (mark.range.start.max(0) as usize).min(length);
        let to = (mark.range.end.max(0) as usize).min(length);
        if from < to {
            mark.units = to - from;
            edges.push((from, true, marks.len()));
            edges.push((to, false, marks.len()));
        }
        marks.push(mark);
    }
    edges.sort_unstable();
    if !ascii {
        match find_places(text, edges, places) {
            Some(()) => {
                for (edge, place) in edges.iter_mut().zip(places) {
                    edge.0 = *place;
                }
            }
            None if format == BodyFormat::Html => source.units = text.encode_utf16().collect(),
            None => return None,
        }
    }
    for &(at, open, index) in &*edges {
        let mark = &mut marks[index];
        if !open {
            mark.place.end = at;
            continue;
        }
        mark.place.start = at;
        if let Kind::Hashtag(cash) = &mut mark.kind {
            *cash = if source.units.is_empty() { text.as_bytes()[at] == b'$' } else { source.units[at] == 36 };
        }
    }
    edges.push((source.len(), false, marks.len()));
    let mut position = 0;
    let mut quote = None;
    let mut budget = 4 * MAX_MESSAGE;
    for &(at, open, index) in &*edges {
        if at > position {
            let piece = source.piece(position..at);
            budget = budget.checked_sub(active.len())?;
            let current = active.iter().map(|&i| &marks[i]);
            if format != BodyFormat::Json {
                let next = current.clone().find(|m| matches!(m.kind, Kind::Quote)).map(|m| &m.range);
                if next != quote {
                    if quote.is_some() {
                        out.extend_from_slice(b"</blockquote>");
                    }
                    if next.is_some() {
                        out.extend_from_slice(b"<blockquote>");
                    }
                    quote = next;
                }
                html(&source, &piece, current.clone(), out, closes, &mut budget)?;
                if out.len() > MAX_PAGE {
                    return None;
                }
            }
            if format != BodyFormat::Html && !marks.is_empty() {
                runs.push(run(piece, current, &mut budget)?);
            }
            position = at;
        }
        let place = active.partition_point(|&other| other < index);
        if open {
            active.insert(place, index);
        } else if place < active.len() {
            active.remove(place);
        }
    }
    if quote.is_some() {
        out.extend_from_slice(b"</blockquote>");
    }
    Some(Segments { text, runs: (format != BodyFormat::Html && !marks.is_empty()).then_some(runs) })
}

struct Run<'a> {
    piece: Cow<'a, str>,
    name: &'static str,
    extra: Option<(&'static str, Node<'a>)>,
    emoji: Option<i64>,
}

impl Run<'_> {
    fn nodes<'a>(&'a self, nodes: &mut Vec<Node<'a>>) {
        use Node::*;
        nodes.push(Object(2 + usize::from(self.extra.is_some()) + usize::from(self.emoji.is_some())));
        if let Some(id) = self.emoji {
            nodes.extend([Text("document_id"), Integer(id)]);
        }
        if let Some((key, value)) = self.extra {
            nodes.extend([Text(key), value]);
        }
        nodes.extend([Text("text"), Text(&self.piece), Text("type"), Text(self.name)]);
    }

    fn write(&self, out: &mut Vec<u8>) {
        if let Some(id) = self.emoji {
            out.extend_from_slice(b"\n    \"document_id\" : ");
            write_integer(id, out);
            out.push(b',');
        }
        if let Some((key, Node::Text(value))) = self.extra {
            out.extend_from_slice(b"\n    \"");
            out.extend_from_slice(key.as_bytes());
            out.extend_from_slice(b"\" : ");
            write_json(value, out);
            out.push(b',');
        }
        out.extend_from_slice(b"\n    \"text\" : ");
        write_json(&self.piece, out);
        out.extend_from_slice(b",\n    \"type\" : \"");
        out.extend_from_slice(self.name.as_bytes());
        out.push(b'"');
        if let Some((key, Node::Integer(id))) = self.extra {
            out.extend_from_slice(b",\n    \"");
            out.extend_from_slice(key.as_bytes());
            out.extend_from_slice(b"\" : ");
            write_integer(id, out);
        }
    }
}

fn run<'a, 'b>(piece: Cow<'a, str>, marks: impl Iterator<Item = &'b Mark<'a>>, budget: &mut usize) -> Option<Run<'a>>
where
    'a: 'b,
{
    use Kind::*;
    let (mut link, mut last, mut emoji) = (None, Plain, None);
    for m in marks {
        last = m.kind;
        match last {
            Link(_) | User(_) => link = Some(last),
            Emoji(id) => emoji = Some(id),
            _ => {}
        }
    }
    let mut extra = None;
    if link.is_none() {
        emoji = None;
    }
    let name = match link.unwrap_or(last) {
        Bold => "bold",
        Italic => "italic",
        Underline => "underline",
        Strike => "strikethrough",
        Spoiler => "spoiler",
        Quote => "blockquote",
        Code => "code",
        Pre(lang) => {
            if !lang.is_empty() {
                extra = Some(("language", Node::Text(lang)));
            }
            "pre"
        }
        Link(href) => {
            extra = Some(("href", Node::Text(href)));
            "text_link"
        }
        User(id) => {
            extra = Some(("user_id", Node::Integer(id)));
            "mention_name"
        }
        Url => "link",
        Email => "email",
        Phone => "phone",
        Mention => "mention",
        Hashtag(cash) => {
            if cash {
                "cashtag"
            } else {
                "hashtag"
            }
        }
        Command => "bot_command",
        Card => "bank_card",
        Emoji(id) => {
            emoji = Some(id);
            "custom_emoji"
        }
        Plain => "plain",
    };
    if let Some((_, Node::Text(s))) = extra {
        *budget = budget.checked_sub(s.len())?;
    }
    Some(Run { piece, name, extra, emoji })
}

pub(crate) fn allowed(url: &str) -> bool {
    let mut scheme = [0u8; 7];
    let mut len = 0;
    for byte in url.bytes().filter(|&b| b > 32 && b != 127) {
        match byte {
            b'/' | b'?' | b'#' => return true,
            b':' => {
                return matches!(
                    scheme.get(..len),
                    Some(b"http" | b"https" | b"tg" | b"ton" | b"tonsite" | b"mailto" | b"tel")
                );
            }
            _ => {
                if let Some(slot) = scheme.get_mut(len) {
                    *slot = byte.to_ascii_lowercase();
                }
                len += 1;
            }
        }
    }
    true
}

fn has_scheme(url: &str) -> bool {
    let scheme = url.split_once("://").is_some_and(|(s, _)| {
        s.as_bytes().first().is_some_and(u8::is_ascii_alphabetic)
            && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
    });
    scheme || url.starts_with("mailto:") || url.starts_with("tel:")
}

fn normalized(url: &str) -> Cow<'_, str> {
    if has_scheme(url) { Cow::Borrowed(url) } else { Cow::Owned(format!("http://{url}")) }
}

fn prefix(text: &str, c: char) -> bool {
    text.starts_with(c) && cluster_end(text, 0) == 1
}

fn html<'a, 'b>(
    source: &Text<'_>,
    piece: &str,
    marks: impl Iterator<Item = &'b Mark<'a>>,
    out: &mut Vec<u8>,
    closes: &mut Vec<&'static [u8]>,
    budget: &mut usize,
) -> Option<()>
where
    'a: 'b,
{
    use Kind::*;
    closes.clear();
    let mut pre = None;
    let mut code = false;
    for mark in marks {
        let whole = |budget: &mut usize| {
            *budget = budget.checked_sub(mark.units)?;
            Some(source.piece(mark.place.clone()))
        };
        let (open, close): (&[u8], &[u8]) = match mark.kind {
            Bold => (b"<strong>", b"</strong>"),
            Italic => (b"<em>", b"</em>"),
            Underline => (b"<u>", b"</u>"),
            Strike => (b"<s>", b"</s>"),
            Spoiler => (br#"<span class="spoiler hidden" onclick="ShowSpoiler(this)"><span>"#, b"</span></span>"),
            User(_) => (br##"<a onclick="return ShowMentionName()" href="#">"##, b"</a>"),
            Link(_) | Url | Email | Phone | Mention => {
                let (start, target) = match mark.kind {
                    Link(href) => {
                        *budget = budget.checked_sub(href.len())?;
                        ("", Cow::Borrowed(href))
                    }
                    Url => {
                        let url = whole(budget)?;
                        (if has_scheme(&url) { "" } else { "http://" }, url)
                    }
                    Email => ("mailto:", whole(budget)?),
                    Phone => ("tel:", whole(budget)?),
                    _ => ("https://t.me/", whole(budget)?),
                };
                if start.is_empty() && !allowed(&target) {
                    continue;
                }
                out.extend_from_slice(b"<a href=\"");
                out.extend_from_slice(start.as_bytes());
                match mark.kind {
                    Phone => target.split(' ').for_each(|part| Marks::Attribute.write(part, out)),
                    Mention if prefix(&target, '@') => Marks::Attribute.write(&target[1..], out),
                    _ => Marks::Attribute.write(&target, out),
                }
                (b"\">", b"</a>")
            }
            Hashtag(_) | Command => {
                let value = whole(budget)?;
                let (name, ch) = if matches!(mark.kind, Command) {
                    ("BotCommand", '/')
                } else if prefix(&value, '$') {
                    ("Cashtag", '$')
                } else {
                    ("Hashtag", '#')
                };
                let label = if prefix(&value, ch) { &value[1..] } else { &value };
                out.extend_from_slice(b"<a onclick=\"return Show");
                out.extend_from_slice(name.as_bytes());
                out.extend_from_slice(b"('");
                Marks::Attribute.write(std::str::from_utf8(&escape(label, Marks::Script)).ok()?, out);
                (br##"')" href="#">"##, b"</a>")
            }
            Pre(language) => {
                pre = Some(language);
                continue;
            }
            Code => {
                code = true;
                continue;
            }
            _ => continue,
        };
        out.extend_from_slice(open);
        closes.push(close);
    }
    if let Some(language) = pre {
        *budget = budget.checked_sub(language.len())?;
        out.extend_from_slice(b"<pre><code");
        if !language.is_empty() {
            out.extend_from_slice(b" class=\"language-");
            Marks::Attribute.write(language, out);
            out.push(b'"');
        }
        out.push(b'>');
        closes.push(b"</code></pre>");
    } else if code {
        out.extend_from_slice(b"<code>");
        closes.push(b"</code>");
    }
    if pre.is_some() || code { Marks::Page } else { Marks::Lines }.write(piece, out);
    while let Some(close) = closes.pop() {
        out.extend_from_slice(close);
    }
    Some(())
}

mod chat;
pub use chat::{chat_json, chat_page};
