pub mod rich;

use crate::{Marks, Node, escape, number};
use std::borrow::Cow;
use std::ops::Range;
use telegram_characters::{cluster_end, joins_the_last};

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
    let mut marks = Vec::new();
    let mut runs = Vec::new();
    let messages = records(page, |record| {
        let start = bytes.len();
        let ranges = message(record, format, &mut bytes, &mut scratch, &mut marks, &mut runs);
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

struct Text<'a> {
    text: &'a str,
    units: Vec<u16>,
    preserve_spacing: bool,
}

fn width(byte: u8) -> usize {
    usize::from((byte as i8) >= -64) + usize::from(byte >= 0xf0)
}

fn units(bytes: &[u8]) -> usize {
    bytes.iter().map(|&byte| width(byte)).sum()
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
            self.unit += width(*bytes.get(self.byte)?);
            self.byte += 1;
        }
        while !text.is_char_boundary(self.byte) {
            self.byte += 1;
        }
        (self.unit == unit).then_some(self.byte)
    }
}

#[derive(Default)]
struct Scratch {
    edges: Vec<(usize, bool, usize)>,
    places: Vec<usize>,
    active: Vec<usize>,
    closes: Vec<&'static [u8]>,
}

fn insert_active(active: &mut Vec<usize>, index: usize) {
    if active.last().is_none_or(|&last| last < index) {
        active.push(index);
    } else {
        let pos = active.partition_point(|&v| v < index);
        if active.get(pos) != Some(&index) {
            active.insert(pos, index);
        }
    }
}

fn remove_active(active: &mut Vec<usize>, index: usize) {
    let found = if active.len() < 16 {
        active.iter().position(|&v| v == index)
    } else {
        active.binary_search(&index).ok()
    };
    if let Some(pos) = found {
        active.remove(pos);
    }
}

fn has_preserved_spacing(text: &str) -> bool {
    let bytes = text.as_bytes();
    if bytes.first() == Some(&b' ') {
        return true;
    }
    let mut prev = 0u8;
    for &b in bytes {
        if b == b'\t' || (b == b' ' && (prev == b' ' || prev == b'\n')) {
            return true;
        }
        prev = b;
    }
    false
}

fn places_into(text: &str, edges: &[(usize, bool, usize)], out: &mut Vec<usize>) -> bool {
    out.clear();
    out.reserve(edges.len());
    let mut cursor = Cursor::default();
    for &(unit, ..) in edges {
        let Some(byte) = cursor.seek(text, unit) else {
            return false;
        };
        out.push(byte);
    }
    true
}

impl<'a> Text<'a> {
    fn new(text: &'a str, render_html: bool) -> Self {
        let preserve_spacing = render_html && has_preserved_spacing(text);
        Self { text, units: Vec::new(), preserve_spacing }
    }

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

fn write_runs_json(runs: &[Run<'_>], out: &mut Vec<u8>) {
    if runs.is_empty() {
        out.extend_from_slice(b"[\n\n]");
        return;
    }
    out.reserve(runs.len() * 64 + 4);
    out.push(b'[');
    for (i, run) in runs.iter().enumerate() {
        out.extend_from_slice(if i == 0 { b"\n  {\n" } else { b",\n  {\n" });
        let mut first_field = true;
        if let Some(id) = run.emoji {
            out.extend_from_slice(b"    \"document_id\" : ");
            first_field = false;
            number::write_integer(id, out);
        }
        if let Some(("href", Node::Text(v))) = run.extra {
            out.extend_from_slice(if first_field { b"    \"href\" : " } else { b",\n    \"href\" : " });
            first_field = false;
            escape::write_json(v, out);
        } else if let Some(("language", Node::Text(v))) = run.extra {
            out.extend_from_slice(if first_field { b"    \"language\" : " } else { b",\n    \"language\" : " });
            first_field = false;
            escape::write_json(v, out);
        }
        out.extend_from_slice(if first_field { b"    \"text\" : " } else { b",\n    \"text\" : " });
        escape::write_json(&run.piece, out);
        out.extend_from_slice(b",\n    \"type\" : \"");
        out.extend_from_slice(run.name.as_bytes());
        out.push(b'"');
        if let Some(("user_id", Node::Integer(v))) = run.extra {
            out.extend_from_slice(b",\n    \"user_id\" : ");
            number::write_integer(v, out);
        }
        out.extend_from_slice(b"\n  }");
    }
    out.extend_from_slice(b"\n]");
}

fn message<'a>(
    record: &'a [u8],
    format: BodyFormat,
    out: &mut Vec<u8>,
    scratch: &mut Scratch,
    marks: &mut Vec<Mark<'a>>,
    runs: &mut Vec<Run<'a>>,
) -> Option<BodyRanges> {
    let start = out.len();
    let has_runs = segments_into(record, format, out, scratch, marks, runs)?;
    let split = out.len();
    if has_runs {
        write_runs_json(runs, out);
    }
    (out.len() <= MAX_PAGE).then_some(BodyRanges { html: start..split, json: split..out.len() })
}

struct Segments<'a> {
    text: &'a str,
    runs: Option<Vec<Run<'a>>>,
}

fn segments<'a>(record: &'a [u8], format: BodyFormat, out: &mut Vec<u8>) -> Option<Segments<'a>> {
    let mut scratch = Scratch::default();
    let mut marks = Vec::new();
    let mut runs = Vec::new();
    let mut input = Input(record);
    let text = input.text()?;
    let has_runs = segments_into(record, format, out, &mut scratch, &mut marks, &mut runs)?;
    Some(Segments { text, runs: has_runs.then_some(runs) })
}

fn segments_into<'a>(
    record: &'a [u8],
    format: BodyFormat,
    out: &mut Vec<u8>,
    scratch: &mut Scratch,
    marks: &mut Vec<Mark<'a>>,
    runs: &mut Vec<Run<'a>>,
) -> Option<bool> {
    if out.len() >= MAX_PAGE {
        return None;
    }
    let mut input = Input(record);
    let text = input.text()?;
    let mut source = Text::new(text, format != BodyFormat::Json);
    if input.0.is_empty() {
        if format != BodyFormat::Json && !text.is_empty() {
            if source.preserve_spacing {
                out.extend_from_slice(b"<span style=\"white-space: break-spaces\">");
                Marks::Lines.write(text, out);
                out.extend_from_slice(b"</span>");
            } else {
                Marks::Lines.write(text, out);
            }
            if out.len() > MAX_PAGE {
                return None;
            }
        }
        return Some(false);
    }
    let ascii = text.is_ascii();
    let length = if ascii { text.len() } else { units(text.as_bytes()) };
    marks.clear();
    let edges = &mut scratch.edges;
    edges.clear();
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
    if edges.len() > 1 {
        edges.sort_unstable();
    }
    if !ascii {
        if places_into(text, edges, &mut scratch.places) {
            for (edge, &place) in edges.iter_mut().zip(&scratch.places) {
                edge.0 = place;
            }
        } else if format == BodyFormat::Html {
            source.units = text.encode_utf16().collect();
        } else {
            return None;
        }
    }
    for &(at, open, index) in edges.iter() {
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
    let active = &mut scratch.active;
    active.clear();
    let mut quote = None;
    runs.clear();
    let mut budget = 4 * MAX_MESSAGE;
    let want_html = format != BodyFormat::Json;
    let want_json = format != BodyFormat::Html && !marks.is_empty();
    for &(at, open, index) in edges.iter() {
        if at > position {
            let piece = source.piece(position..at);
            budget = budget.checked_sub(active.len())?;
            if want_html {
                let next = active.iter().find_map(|&i| matches!(marks[i].kind, Kind::Quote).then_some(&marks[i].range));
                if next != quote {
                    if quote.is_some() {
                        out.extend_from_slice(b"</blockquote>");
                    }
                    if next.is_some() {
                        out.extend_from_slice(b"<blockquote>");
                    }
                    quote = next;
                }
                let current = active.iter().map(|&i| &marks[i]);
                html(&source, &piece, current, out, &mut budget, &mut scratch.closes)?;
                if out.len() > MAX_PAGE {
                    return None;
                }
            }
            if want_json {
                let current = active.iter().map(|&i| &marks[i]);
                runs.push(run(piece, position..at, current, &mut budget)?);
            }
            position = at;
        }
        if open {
            insert_active(active, index);
        } else {
            remove_active(active, index);
        }
    }
    if quote.is_some() {
        out.extend_from_slice(b"</blockquote>");
    }
    Some(want_json)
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
}

fn run<'a, 'b>(
    piece: Cow<'a, str>,
    span: Range<usize>,
    marks: impl Iterator<Item = &'b Mark<'a>>,
    budget: &mut usize,
) -> Option<Run<'a>>
where
    'a: 'b,
{
    use Kind::*;
    let (mut link, mut last, mut emoji) = (None, Plain, None);
    for m in marks {
        last = m.kind;
        match last {
            Link(_) | User(_) => link = Some(last),
            Emoji(id) => emoji = Some((id, m.place == span)),
            _ => {}
        }
    }
    let mut extra = None;
    let emoji = emoji.and_then(|(id, whole)| {
        let styled = matches!(last, Bold | Italic | Underline | Strike | Spoiler | Quote);
        (link.is_some() || matches!(last, Emoji(_)) || (whole && styled)).then_some(id)
    });
    let name = match link.or(emoji.map(Emoji)).unwrap_or(last) {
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
        Emoji(_) => "custom_emoji",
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
    let starts = |prefix: &str| {
        url.as_bytes().get(..prefix.len()).is_some_and(|start| start.eq_ignore_ascii_case(prefix.as_bytes()))
    };
    scheme || starts("mailto:") || starts("tel:")
}

fn normalized(url: &str) -> Cow<'_, str> {
    if has_scheme(url) { Cow::Borrowed(url) } else { Cow::Owned(format!("http://{url}")) }
}

fn is_named_link(href: &str) -> bool {
    let address = href.split(['/', '?', '#']).next().unwrap_or_default();
    let host = match address.split_once(':') {
        Some((host, port)) if !port.is_empty() && port.bytes().all(|b| b.is_ascii_digit()) => host,
        _ => address,
    };
    let dots = ['.', '。', '．', '｡'];
    host.contains(dots)
        && host.split(dots).all(|label| {
            !label.is_empty()
                && label.chars().all(|ch| ch.is_alphanumeric() || matches!(ch, '-' | '_') || joins_the_last(ch))
        })
}

fn named_link_target(href: &str) -> Cow<'_, str> {
    if is_named_link(href) { Cow::Owned(format!("https://{href}")) } else { Cow::Borrowed(href) }
}

fn prefix(text: &str, c: char) -> bool {
    text.starts_with(c) && cluster_end(text, 0) == 1
}

fn html<'a, 'b>(
    source: &Text<'_>,
    piece: &str,
    marks: impl Iterator<Item = &'b Mark<'a>>,
    out: &mut Vec<u8>,
    budget: &mut usize,
    closes: &mut Vec<&'static [u8]>,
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
        let (open, close): (&'static [u8], &'static [u8]) = match mark.kind {
            Bold => (b"<strong>", b"</strong>"),
            Italic => (b"<em>", b"</em>"),
            Underline => (b"<u>", b"</u>"),
            Strike => (b"<s>", b"</s>"),
            Spoiler => (br#"<span class="spoiler hidden" onclick="ShowSpoiler(this)"><span>"#, b"</span></span>"),
            User(_) => (br##"<a onclick="return ShowMentionName()" href="#">"##, b"</a>"),
            Link(_) | Url | Email | Phone | Mention => {
                match mark.kind {
                    Link(href) => {
                        *budget = budget.checked_sub(href.len())?;
                        if is_named_link(href) {
                            out.extend_from_slice(b"<a href=\"https://");
                            Marks::Attribute.write(href, out);
                        } else {
                            if !allowed(href) {
                                continue;
                            }
                            out.extend_from_slice(b"<a href=\"");
                            Marks::Attribute.write(href, out);
                        }
                    }
                    Url => {
                        let s = whole(budget)?;
                        if has_scheme(&s) {
                            if !allowed(&s) {
                                continue;
                            }
                            out.extend_from_slice(b"<a href=\"");
                        } else {
                            out.extend_from_slice(b"<a href=\"http://");
                        }
                        Marks::Attribute.write(&s, out);
                    }
                    Email => {
                        let s = whole(budget)?;
                        out.extend_from_slice(b"<a href=\"mailto:");
                        Marks::Attribute.write(&s, out);
                    }
                    Phone => {
                        let s = whole(budget)?;
                        out.extend_from_slice(b"<a href=\"tel:");
                        for part in s.split(' ') {
                            Marks::Attribute.write(part, out);
                        }
                    }
                    _ => {
                        let s = whole(budget)?;
                        let label = if prefix(&s, '@') { &s[1..] } else { &s };
                        out.extend_from_slice(b"<a href=\"https://t.me/");
                        Marks::Attribute.write(label, out);
                    }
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
    if pre.is_some() || code {
        Marks::Page.write(piece, out);
    } else if source.preserve_spacing && piece.bytes().any(|b| b == b' ' || b == b'\t') {
        out.extend_from_slice(b"<span style=\"white-space: break-spaces\">");
        Marks::Lines.write(piece, out);
        out.extend_from_slice(b"</span>");
    } else {
        Marks::Lines.write(piece, out);
    }
    for &close in closes.iter().rev() {
        out.extend_from_slice(close);
    }
    Some(())
}

mod chat;
pub use chat::{ChatStream, chat_footer, chat_header, chat_json, chat_media, chat_message, chat_page, chat_service};
pub(crate) use chat::write_packed_message;

pub fn is_allowed_href(url: &str) -> bool {
    allowed(url)
}

fn decode_marks(record: &[u8], render_html: bool) -> Option<(Text<'_>, Vec<Mark<'_>>, Vec<(usize, bool, usize)>)> {
    let mut input = Input(record);
    let text = input.text()?;
    let mut source = Text::new(text, render_html);
    let ascii = text.is_ascii();
    let length = if ascii { text.len() } else { units(text.as_bytes()) };
    let mut marks = Vec::new();
    let mut edges = Vec::new();
    while !input.0.is_empty() {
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
    if edges.len() > 1 {
        edges.sort_unstable();
    }
    if !ascii {
        let mut places = Vec::new();
        if places_into(text, &edges, &mut places) {
            for (edge, place) in edges.iter_mut().zip(places) {
                edge.0 = place;
            }
        } else {
            source.units = text.encode_utf16().collect();
        }
    }
    for &(at, open, index) in &edges {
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
    Some((source, marks, edges))
}

pub fn single_message_html(record: &[u8]) -> Option<Vec<u8>> {
    let (source, marks, edges) = decode_marks(record, true)?;
    let mut out = Vec::with_capacity(source.text.len());
    let mut position = 0;
    let mut active: Vec<usize> = Vec::new();
    let mut closes = Vec::new();
    let mut quote = None;
    let mut budget = MAX_PAGE;
    for (at, open, index) in edges {
        if at > position {
            let piece = source.piece(position..at);
            let next = active.iter().find_map(|&i| matches!(marks[i].kind, Kind::Quote).then_some(&marks[i].range));
            if next != quote {
                if quote.is_some() {
                    out.extend_from_slice(b"</blockquote>");
                }
                if next.is_some() {
                    out.extend_from_slice(b"<blockquote>");
                }
                quote = next;
            }
            let current = active.iter().map(|&i| &marks[i]);
            html(&source, &piece, current, &mut out, &mut budget, &mut closes)?;
            position = at;
        }
        if open {
            insert_active(&mut active, index);
        } else {
            remove_active(&mut active, index);
        }
    }
    if quote.is_some() {
        out.extend_from_slice(b"</blockquote>");
    }
    Some(out)
}

fn message_runs(record: &[u8]) -> Option<Vec<Run<'_>>> {
    let (source, marks, edges) = decode_marks(record, false)?;
    let mut position = 0;
    let mut active: Vec<usize> = Vec::new();
    let mut runs = Vec::new();
    let mut budget = MAX_PAGE;
    for (at, open, index) in edges {
        if at > position {
            let piece = source.piece(position..at);
            let current = active.iter().map(|&i| &marks[i]);
            runs.push(run(piece, position..at, current, &mut budget)?);
            position = at;
        }
        if open {
            insert_active(&mut active, index);
        } else {
            remove_active(&mut active, index);
        }
    }
    Some(runs)
}

pub fn single_message_runs(record: &[u8]) -> Option<Vec<u8>> {
    let runs = message_runs(record)?;
    let mut out = Vec::with_capacity(4 + runs.len() * 32);
    out.extend_from_slice(&u32::try_from(runs.len()).ok()?.to_le_bytes());
    for item in runs {
        out.extend_from_slice(&u32::try_from(item.name.len()).ok()?.to_le_bytes());
        out.extend_from_slice(item.name.as_bytes());
        out.extend_from_slice(&u32::try_from(item.piece.len()).ok()?.to_le_bytes());
        out.extend_from_slice(item.piece.as_bytes());
        match item.extra {
            None => out.push(0),
            Some((k, Node::Text(v))) => {
                out.push(1);
                out.extend_from_slice(&u32::try_from(k.len()).ok()?.to_le_bytes());
                out.extend_from_slice(k.as_bytes());
                out.extend_from_slice(&u32::try_from(v.len()).ok()?.to_le_bytes());
                out.extend_from_slice(v.as_bytes());
            }
            Some((k, Node::Integer(v))) => {
                out.push(2);
                out.extend_from_slice(&u32::try_from(k.len()).ok()?.to_le_bytes());
                out.extend_from_slice(k.as_bytes());
                out.extend_from_slice(&v.to_le_bytes());
            }
            _ => return None,
        }
        match item.emoji {
            None => out.push(0),
            Some(id) => {
                out.push(1);
                out.extend_from_slice(&id.to_le_bytes());
            }
        }
    }
    Some(out)
}
