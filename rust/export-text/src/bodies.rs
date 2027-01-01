pub mod rich;

use crate::{Marks, Node, escape, json::Writer};
use std::borrow::Cow;
use std::collections::BTreeSet;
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
    let mut writer = Writer::default();
    let messages = records(page, |record| {
        let start = bytes.len();
        let ranges = message(record, format, &mut bytes, &mut writer);
        if ranges.is_none() {
            bytes.truncate(start);
        }
        ranges
    })?;
    Some(BodyPage { bytes, messages })
}

fn records<T>(page: &[u8], mut render: impl FnMut(&[u8]) -> Option<T>) -> Option<Vec<Option<T>>> {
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

fn places(text: &str, edges: &[(usize, bool, usize)]) -> Option<Vec<usize>> {
    let mut cursor = Cursor::default();
    edges.iter().map(|&(unit, ..)| cursor.seek(text, unit)).collect()
}

impl<'a> Text<'a> {
    fn new(text: &'a str, render_html: bool) -> Self {
        let preserve_spacing = render_html
            && (text.contains('\t') || text.contains("  ") || text.starts_with(' ') || text.contains("\n "));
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

fn message(record: &[u8], format: BodyFormat, out: &mut Vec<u8>, writer: &mut Writer) -> Option<BodyRanges> {
    let start = out.len();
    let runs = segments(record, format, out)?.runs;
    let split = out.len();
    if let Some(runs) = runs {
        let mut nodes = vec![Node::List(runs.len())];
        for run in &runs {
            run.nodes(&mut nodes);
        }
        writer.write(&nodes, out);
    }
    (out.len() <= MAX_PAGE).then_some(BodyRanges { html: start..split, json: split..out.len() })
}

struct Segments<'a> {
    text: &'a str,
    runs: Option<Vec<Run<'a>>>,
}

fn segments<'a>(record: &'a [u8], format: BodyFormat, out: &mut Vec<u8>) -> Option<Segments<'a>> {
    if out.len() >= MAX_PAGE {
        return None;
    }
    let mut input = Input(record);
    let text = input.text()?;
    let mut source = Text::new(text, format != BodyFormat::Json);
    let ascii = text.is_ascii();
    let length = if ascii { text.len() } else { units(text.as_bytes()) };
    let mut marks = Vec::new();
    let mut edges = Vec::new();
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
        match places(text, &edges) {
            Some(places) => {
                for (edge, place) in edges.iter_mut().zip(places) {
                    edge.0 = place;
                }
            }
            None if format == BodyFormat::Html => source.units = text.encode_utf16().collect(),
            None => return None,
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
    let mut position = 0;
    let mut active = BTreeSet::<usize>::new();
    let mut quote = None;
    let mut runs = Vec::new();
    let mut budget = 4 * MAX_MESSAGE;
    for (at, open, index) in edges {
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
                html(&source, &piece, current.clone(), out, &mut budget)?;
                if out.len() > MAX_PAGE {
                    return None;
                }
            }
            if format != BodyFormat::Html && !marks.is_empty() {
                runs.push(run(piece, position..at, current, &mut budget)?);
            }
            position = at;
        }
        if open {
            active.insert(index);
        } else {
            active.remove(&index);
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

fn normalized(url: &str) -> Cow<'_, str> {
    let scheme = url.split_once("://").is_some_and(|(s, _)| {
        s.as_bytes().first().is_some_and(u8::is_ascii_alphabetic)
            && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
    });
    if scheme || url.starts_with("mailto:") || url.starts_with("tel:") {
        Cow::Borrowed(url)
    } else {
        Cow::Owned(format!("http://{url}"))
    }
}

fn named_link_target(href: &str) -> Cow<'_, str> {
    let address = href.split(['/', '?', '#']).next().unwrap_or_default();
    let host = match address.split_once(':') {
        Some((host, port)) if !port.is_empty() && port.bytes().all(|b| b.is_ascii_digit()) => host,
        _ => address,
    };
    let dots = ['.', '。', '．', '｡'];
    if host.contains(dots)
        && host.split(dots).all(|label| {
            !label.is_empty()
                && label.chars().all(|ch| ch.is_alphanumeric() || matches!(ch, '-' | '_') || joins_the_last(ch))
        })
    {
        Cow::Owned(format!("https://{href}"))
    } else {
        Cow::Borrowed(href)
    }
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
) -> Option<()>
where
    'a: 'b,
{
    use Kind::*;
    let mut closes = Vec::new();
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
                let target = match mark.kind {
                    Link(href) => {
                        *budget = budget.checked_sub(href.len())?;
                        named_link_target(href)
                    }
                    Url => Cow::Owned(normalized(&whole(budget)?).into_owned()),
                    Email => Cow::Owned(format!("mailto:{}", whole(budget)?)),
                    Phone => Cow::Owned(format!("tel:{}", whole(budget)?.replace(' ', ""))),
                    _ => {
                        let s = whole(budget)?;
                        let label = if prefix(&s, '@') { &s[1..] } else { &s };
                        Cow::Owned(format!("https://t.me/{label}"))
                    }
                };
                if !allowed(&target) {
                    continue;
                }
                out.extend_from_slice(b"<a href=\"");
                Marks::Attribute.write(&target, out);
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
    } else if source.preserve_spacing && piece.contains([' ', '\t']) {
        out.extend_from_slice(b"<span style=\"white-space: break-spaces\">");
        Marks::Lines.write(piece, out);
        out.extend_from_slice(b"</span>");
    } else {
        Marks::Lines.write(piece, out);
    }
    for close in closes.into_iter().rev() {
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
    edges.sort_unstable();
    if !ascii {
        match places(text, &edges) {
            Some(places) => {
                for (edge, place) in edges.iter_mut().zip(places) {
                    edge.0 = place;
                }
            }
            None => source.units = text.encode_utf16().collect(),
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
    let mut active = BTreeSet::<usize>::new();
    let mut quote = None;
    let mut budget = MAX_PAGE;
    for (at, open, index) in edges {
        if at > position {
            let piece = source.piece(position..at);
            let current = active.iter().map(|&i| &marks[i]);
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
            html(&source, &piece, current, &mut out, &mut budget)?;
            position = at;
        }
        if open {
            active.insert(index);
        } else {
            active.remove(&index);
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
    let mut active = BTreeSet::<usize>::new();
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
            active.insert(index);
        } else {
            active.remove(&index);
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
