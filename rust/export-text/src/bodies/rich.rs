use super::{Input, MAX_PAGE, allowed, named_link_target, normalized, records};
use crate::{Marks, escape};
use std::collections::BTreeMap;
use std::fmt::Write;
use std::ops::Range;
use telegram_characters::shifted;

#[derive(Debug)]
pub struct CaptionRanges {
    pub text: Range<usize>,
    pub credit: Range<usize>,
}

#[derive(Debug)]
pub struct RichRanges {
    pub html: Range<usize>,
    pub text: Range<usize>,
    pub media: Range<usize>,
}

#[derive(Debug)]
pub struct RichPage {
    pub bytes: Vec<u8>,
    pub messages: Vec<Option<RichRanges>>,
    pub captions: Vec<Option<CaptionRanges>>,
}

#[derive(Default)]
struct Content {
    html: String,
    text: String,
}

impl Content {
    fn append(&mut self, child: Self) {
        self.html.push_str(&child.html);
        line(&mut self.text, &child.text);
    }

    fn wrap(&mut self, tag: &str) {
        self.html = format!("<{tag}>{}</{tag}>", self.html);
    }

    fn note(&mut self) {
        if !self.html.is_empty() {
            self.html = format!("<p class=\"details\">{}</p>\n", self.html);
        }
    }
}

fn escaped(s: &str, marks: Marks) -> String {
    String::from_utf8_lossy(&escape(s, marks)).into_owned()
}

fn linked(html: String, url: &str) -> String {
    if allowed(url) { format!(r#"<a href="{}">{html}</a>"#, escaped(url, Marks::Page)) } else { html }
}

fn link(url: &str, title: &str) -> String {
    linked(escaped(if title.is_empty() { url } else { title }, Marks::Rich), url)
}

fn line(s: &mut String, item: &str) {
    if !item.is_empty() {
        if !s.is_empty() {
            s.push('\n');
        }
        s.push_str(item);
    }
}

impl<'a> Input<'a> {
    fn byte(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }
    fn count(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take()?))
    }
    fn flag(&mut self) -> Option<bool> {
        match self.byte()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }
}

struct Reader<'a> {
    input: Input<'a>,
    captions: Vec<(String, String)>,
    nodes: usize,
    remaining: usize,
}

impl Reader<'_> {
    fn enter(&mut self, depth: usize) -> Option<()> {
        self.nodes = self.nodes.checked_sub(1)?;
        (depth <= 32).then_some(())
    }

    fn finish(&mut self, item: Content) -> Option<Content> {
        self.remaining = self.remaining.checked_sub(item.html.len() + item.text.len())?;
        Some(item)
    }

    fn inline(&mut self, depth: usize) -> Option<Content> {
        self.enter(depth)?;
        let mut item = Content::default();
        match self.input.byte()? {
            b'0' => {}
            kind @ (b't' | b'f' | b'e') => {
                let text = self.input.text()?;
                item.text = text.to_owned();
                item.html = escaped(text, Marks::Rich);
                if kind == b't' && text.contains('\n') {
                    item.html = item.html.replace('\n', "<br>");
                }
                if kind == b'f' {
                    item.wrap("code");
                }
            }
            b'+' => {
                for _ in 0..self.input.count()? {
                    let child = self.inline(depth + 1)?;
                    item.text.push_str(&child.text);
                    item.html.push_str(&child.html);
                }
            }
            kind => {
                item = self.inline(depth + 1)?;
                match kind {
                    b'b' => item.wrap("strong"),
                    b'i' => item.wrap("em"),
                    b'u' => item.wrap("u"),
                    b's' => item.wrap("s"),
                    b'c' => item.wrap("code"),
                    b'd' | b'p' => {
                        let raised = kind == b'p';
                        if let Some(shifted) = shifted(&item.text, raised) {
                            item.text = shifted;
                        }
                        item.wrap(if raised { "sup" } else { "sub" });
                    }
                    b'm' => item.wrap("mark"),
                    b'h' => {
                        item.html = format!(
                            "<span class=\"spoiler hidden\" onclick=\"ShowSpoiler(this)\"><span>{}</span></span>",
                            item.html
                        )
                    }
                    b'l' => item.html = linked(item.html, &named_link_target(self.input.text()?)),
                    b'L' => item.html = linked(item.html, &normalized(&item.text)),
                    b'a' => item.html = linked(item.html, &format!("mailto:{}", self.input.text()?)),
                    b'A' => item.html = linked(item.html, &format!("mailto:{}", item.text)),
                    b'n' => item.html = linked(item.html, &format!("tel:{}", self.input.text()?)),
                    b'N' => item.html = linked(item.html, &format!("tel:{}", item.text)),
                    _ => return None,
                }
            }
        }
        self.finish(item)
    }

    fn blocks(&mut self, depth: usize) -> Option<Content> {
        let mut group = Content::default();
        for _ in 0..self.input.count()? {
            group.append(self.block(depth)?);
        }
        Some(group)
    }

    fn caption(&mut self, body: &mut Content, media: bool) -> Option<()> {
        let mut caption = self.inline(0)?;
        let mut credit = self.inline(0)?;
        caption.note();
        credit.note();
        if media {
            self.captions.push((caption.text.clone(), credit.text.clone()));
        }
        body.append(caption);
        body.append(credit);
        Some(())
    }

    fn block(&mut self, depth: usize) -> Option<Content> {
        self.enter(depth)?;
        let mut body = Content::default();
        match self.input.byte()? {
            b'H' => {
                let level = i32::from_le_bytes(self.input.take()?).clamp(1, 6);
                body = self.inline(0)?;
                body.wrap(&format!("h{level}"));
                body.html.push('\n');
            }
            b'P' => {
                body = self.inline(0)?;
                if !body.html.is_empty() {
                    body.wrap("p");
                    body.html.push('\n');
                }
            }
            b'N' => {
                body = self.inline(0)?;
                body.note();
            }
            b'F' => {
                body.text = self.input.text()?.to_owned();
                body.html = format!("<pre>{}</pre>\n", escaped(&body.text, Marks::Rich));
            }
            b'-' => body.html.push_str("<hr>\n"),
            b'L' => body = self.list(depth)?,
            kind @ (b'Q' | b'R') => {
                if kind == b'Q' {
                    body = self.blocks(depth + 1)?;
                } else {
                    body = self.inline(0)?;
                    body.wrap("p");
                    body.html.push('\n');
                }
                let mut caption = self.inline(0)?;
                caption.note();
                body.append(caption);
                body.html = format!("<blockquote>\n{}</blockquote>\n", body.html);
            }
            b'T' => body = self.table()?,
            b'D' => {
                let open = if self.input.flag()? { " open" } else { "" };
                body = self.inline(0)?;
                body.html = format!("<details{open}>\n<summary>{}</summary>\n", body.html);
                body.append(self.blocks(depth + 1)?);
                body.html.push_str("</details>\n");
            }
            b'M' => {
                let media = self.input.text()?;
                if !media.is_empty() {
                    body.html = format!("<div class=\"clearfix\">\n{media}</div>\n");
                }
                self.caption(&mut body, true)?;
            }
            b'G' => {
                body = self.blocks(depth + 1)?;
                self.caption(&mut body, false)?;
            }
            b'W' => {
                if self.input.flag()? {
                    let url = self.input.text()?;
                    body.text = url.into();
                    body.html = format!("<p>{}</p>\n", link(url, ""));
                }
                self.caption(&mut body, false)?;
            }
            b'E' => {
                let url = self.input.text()?;
                let author = self.input.text()?;
                body.html = format!("<blockquote>\n<p>{}</p>\n", link(url, author));
                line(&mut body.text, author);
                line(&mut body.text, url);
                body.append(self.blocks(depth + 1)?);
                self.caption(&mut body, false)?;
                body.html.push_str("</blockquote>\n");
            }
            b'A' => {
                body = self.title()?;
                body.html.push_str("<ul>\n");
                for _ in 0..self.input.count()? {
                    self.enter(depth)?;
                    let title = self.input.text()?;
                    let url = self.input.text()?;
                    writeln!(body.html, "<li>{}</li>", link(url, title)).ok()?;
                    line(&mut body.text, title);
                    line(&mut body.text, url);
                }
                body.html.push_str("</ul>\n");
            }
            _ => return None,
        }
        self.finish(body)
    }

    fn title(&mut self) -> Option<Content> {
        let mut title = self.inline(0)?;
        if !title.html.is_empty() {
            title.wrap("h4");
            title.html.push('\n');
        }
        Some(title)
    }

    fn table(&mut self) -> Option<Content> {
        let mut body = self.title()?;
        body.html.push_str("<table>\n");
        let mut occupied = BTreeMap::new();
        for y in 0..self.input.count()? {
            self.enter(0)?;
            body.html.push_str("<tr>\n");
            let mut row = String::new();
            let (mut previous, mut column) = (0, 0);
            for _ in 0..self.input.count()? {
                let tag = if self.input.flag()? { "th" } else { "td" };
                write!(body.html, "<{tag}").ok()?;
                let width = i32::from_le_bytes(self.input.take()?);
                let height = i32::from_le_bytes(self.input.take()?);
                for (name, span) in [("colspan", width), ("rowspan", height)] {
                    if span > 1 {
                        write!(body.html, " {name}=\"{span}\"").ok()?;
                    }
                }
                let cell = self.inline(0)?;
                writeln!(body.html, ">{}</{tag}>", cell.html).ok()?;
                while let Some(&(next, until)) = occupied.get(&column) {
                    if y >= until {
                        break;
                    }
                    column = next;
                }
                let tabs = column - previous;
                if tabs > self.remaining.checked_sub(body.html.len() + body.text.len() + row.len())? {
                    return None;
                }
                row.extend(std::iter::repeat_n('\t', tabs));
                previous = column;
                column += width.clamp(1, 1000) as usize;
                if height > 1 {
                    occupied.insert(previous, (column, y + height.min(65_534) as u32));
                }
                let mut chars = cell.text.chars().peekable();
                while let Some(c) = chars.next() {
                    if c == '\r' {
                        chars.next_if_eq(&'\n');
                    }
                    row.push(match c {
                        '\t' | '\r' | '\n' => ' ',
                        _ => c,
                    });
                }
            }
            line(&mut body.text, &row);
            body.html.push_str("</tr>\n");
        }
        body.html.push_str("</table>\n");
        Some(body)
    }

    fn list(&mut self, depth: usize) -> Option<Content> {
        let ordered = self.input.flag()?;
        let tag = if ordered { "ol" } else { "ul" };
        let mut list = Content { html: format!("<{tag}>\n"), text: String::new() };
        for index in 0..self.input.count()? {
            self.enter(depth)?;
            let kind = self.input.byte()?;
            if kind == 0 {
                continue;
            }
            let number = self.input.text()?;
            let (box_html, box_text) = match self.input.byte()? {
                0 => ("", ""),
                1 => ("&#9744; ", "☐ "),
                2 => ("&#9745; ", "☑ "),
                _ => return None,
            };
            let item = match kind {
                1 => self.inline(0)?,
                2 => self.blocks(depth + 1)?,
                _ => return None,
            };
            list.html.push_str("<li");
            if ordered && let Ok(value) = number.parse::<i32>() {
                write!(list.html, " value=\"{value}\"").ok()?;
            } else if ordered && (1..=8).contains(&number.len()) && number.bytes().all(|b| b.is_ascii_alphanumeric()) {
                write!(list.html, " style=\"list-style-type: '{number}. '\"").ok()?;
            } else if !ordered && !box_html.is_empty() {
                list.html.push_str(" style=\"list-style-type: none\"");
            }
            writeln!(list.html, ">{box_html}{}</li>", item.html).ok()?;
            if !item.text.is_empty() {
                let marker = if !ordered {
                    "- ".to_owned()
                } else if number.is_empty() {
                    format!("{}. ", index + 1)
                } else {
                    format!("{number}. ")
                };
                line(&mut list.text, &format!("{marker}{box_text}{}", item.text.replace('\n', "\n  ")));
            }
        }
        writeln!(list.html, "</{tag}>").ok()?;
        Some(list)
    }
}

fn append(bytes: &mut Vec<u8>, s: &str) -> Range<usize> {
    let start = bytes.len();
    bytes.extend_from_slice(s.as_bytes());
    start..bytes.len()
}

pub fn rich_bodies(page: &[u8]) -> Option<RichPage> {
    let mut bytes = Vec::new();
    let mut captions = Vec::new();
    let messages = records(page, |record| {
        let mut reader = Reader { input: Input(record), captions: Vec::new(), nodes: 32768, remaining: 8 << 20 };
        let complete = reader.input.flag()?;
        let mut body = reader.blocks(0)?;
        if !reader.input.0.is_empty() {
            return None;
        }
        if !complete {
            body.html.push_str("<p class=\"details\">The app has only the beginning of this message.</p>\n");
        }
        let size =
            body.html.len() + body.text.len() + reader.captions.iter().map(|(a, b)| a.len() + b.len()).sum::<usize>();
        if bytes.len() + size > MAX_PAGE || captions.len() + reader.captions.len() > 1 << 18 {
            return None;
        }
        let html = append(&mut bytes, &body.html);
        let text = append(&mut bytes, &body.text);
        let first = captions.len();
        for (caption, credit) in reader.captions {
            captions.push(if caption.is_empty() && credit.is_empty() {
                None
            } else {
                Some(CaptionRanges { text: append(&mut bytes, &caption), credit: append(&mut bytes, &credit) })
            });
        }
        Some(RichRanges { html, text, media: first..captions.len() })
    })?;
    Some(RichPage { bytes, messages, captions })
}

pub fn single_rich_body(record: &[u8]) -> Option<(String, String)> {
    let mut reader = Reader { input: Input(record), captions: Vec::new(), nodes: 1 << 20, remaining: MAX_PAGE };
    let complete = reader.input.flag()?;
    let mut body = reader.blocks(0)?;
    if !reader.input.0.is_empty() {
        return None;
    }
    if !complete {
        body.html.push_str("<p class=\"details\">The app has only the beginning of this message.</p>\n");
    }
    Some((body.html, body.text))
}
