mod records;
pub use records::chat_json;
pub(crate) use records::write_packed_message;

use super::{Input, MAX_MESSAGE, MAX_PAGE, allowed};
use crate::{Marks, Template, escape, userpic};
use std::collections::HashMap;
use std::fmt::Write;
use telegram_characters::{is_same, joins_the_next};

impl<'a> Input<'a> {
    fn int(&mut self) -> Option<i32> {
        Some(i32::from_le_bytes(self.take()?))
    }
    fn long(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take()?))
    }
    fn tag(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }
    fn bit(&mut self) -> Option<bool> {
        match self.tag()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }
    fn length(&mut self) -> Option<u32> {
        let n = u32::from_le_bytes(self.take()?);
        (n <= 4096).then_some(n)
    }
    fn field(&mut self) -> Option<&'a str> {
        let s = self.text()?;
        (s.len() <= MAX_MESSAGE).then_some(s)
    }
    fn optional(&mut self) -> Option<Option<&'a str>> {
        Some(if self.bit()? { Some(self.field()?) } else { None })
    }
    fn optional_long(&mut self) -> Option<Option<i64>> {
        Some(if self.bit()? { Some(self.long()?) } else { None })
    }
}

fn page_name(page: u64) -> String {
    if page == 0 { "messages.html".into() } else { format!("messages{}.html", page + 1) }
}

fn escaped(s: &str) -> String {
    String::from_utf8_lossy(&escape(s, Marks::Page)).into_owned()
}

fn present(value: Option<&str>) -> Option<&str> {
    value.filter(|s| !s.is_empty())
}

fn block(class: &str, value: Option<&str>) -> String {
    present(value).map(|s| format!("<div class=\"{class}\">{}</div>\n", escaped(s))).unwrap_or_default()
}

fn service(id: Option<i32>, html: &str, out: &mut Vec<u8>) {
    Template::Service.write(out, |field, out| match field {
        "idAttribute" => {
            if let Some(id) = id {
                out.extend_from_slice(format!(" id=\"message{id}\"").as_bytes());
            }
        }
        "html" => out.extend_from_slice(html.as_bytes()),
        _ => {}
    });
}

fn footer(index: u64, next: bool, out: &mut Vec<u8>) {
    let mut links = Vec::new();
    if index > 0 {
        links.push(format!("<a href=\"{}\">Previous messages</a>", page_name(index - 1)));
    }
    if next {
        links.push(format!("<a href=\"{}\">Next messages</a>", page_name(index + 1)));
    }
    Template::ChatFooter.write(out, |_, out| {
        if !links.is_empty() {
            Template::Pagination.write(out, |_, out| out.extend_from_slice(links.join(" &nbsp; ").as_bytes()));
        }
    });
}

#[derive(Default)]
struct Group<'a> {
    day: &'a str,
    author: Option<i64>,
    bot: Option<&'a str>,
    time: i32,
}

pub fn chat_page(data: &[u8]) -> Option<Vec<u8>> {
    if data.len() > MAX_PAGE {
        return None;
    }
    let mut input = Input(data);
    let index = u64::from(u32::from_le_bytes(input.take()?));
    let next = input.bit()?;
    let title = input.field()?;
    let avatar = input.optional()?;
    let color = input.long()?;
    let initials = input.field()?;
    let subtitle = input.optional()?;
    let mut out = Template::ChatHeader.render(&[
        ("title", &escape(title, Marks::Page)),
        ("avatar", &userpic(color, initials, avatar, 44)),
        ("subtitle", block("subtitle details", subtitle).as_bytes()),
    ])?;
    let mut group = Group::default();
    let mut rows = 0;
    while !input.0.is_empty() {
        rows += 1;
        if rows > 5000 {
            return None;
        }
        let day = input.field()?;
        let divider = input.field()?;
        if day != group.day {
            service(None, &escaped(divider), &mut out);
            group.day = day;
            group.author = None;
        }
        if input.bit()? {
            let id = if input.bit()? { Some(input.int()?) } else { None };
            service(id, input.field()?, &mut out);
            group.author = None;
        } else {
            message(&mut input, index, &mut group, &mut out)?;
        }
        if out.len() > MAX_PAGE {
            return None;
        }
    }
    footer(index, next, &mut out);
    (out.len() <= MAX_PAGE).then_some(out)
}

fn message<'a>(input: &mut Input<'a>, page: u64, group: &mut Group<'a>, out: &mut Vec<u8>) -> Option<()> {
    let id = input.int()?;
    let time = input.int()?;
    let author = input.optional_long()?;
    let name = input.field()?;
    let color = input.long()?;
    let initials = input.field()?;
    let avatar = present(input.optional()?);
    let date = input.field()?;
    let clock = input.field()?;
    let edited = input.optional()?;
    let bot = input.optional()?;
    let forwarded = input.optional()?;
    let joined = author.is_some()
        && group.author == author
        && i64::from(time) - i64::from(group.time) < 900
        && match (group.bot, bot) {
            (Some(a), Some(b)) => is_same(a, b),
            (None, None) => true,
            _ => false,
        };
    group.author = author;
    group.bot = bot;
    group.time = time;
    let mut body = Vec::new();
    let mut photo = Vec::new();
    if !joined {
        photo = if let Some(src) = avatar {
            Template::MessagePhoto.render(&[("photo", &escape(src, Marks::Page))])?
        } else {
            Template::MessageInitials.render(&[
                ("bucket", color.checked_add(1)?.to_string().as_bytes()),
                ("initials", &escape(initials, Marks::Page)),
            ])?
        };
        body.extend_from_slice(b"<div class=\"from_name\">\n");
        if bot.is_some() {
            body.extend_from_slice(b"<bdi>");
        }
        Marks::Page.write(name, &mut body);
        if let Some(via) = bot {
            body.extend_from_slice(b"</bdi> <span class=\"details\">via @");
            Marks::Page.write(via, &mut body);
            body.extend_from_slice(b"</span>");
        }
        body.extend_from_slice(b"\n</div>\n");
    }
    if let Some(from) = forwarded {
        body.extend_from_slice(b"<div class=\"forwarded_from details\">Forwarded from <bdi>");
        Marks::Page.write(from, &mut body);
        body.extend_from_slice(b"</bdi></div>\n");
    }
    match input.tag()? {
        0 => {}
        1 => body.extend_from_slice(b"<div class=\"reply_to details\">In reply to a message in another chat</div>\n"),
        2 => {
            let reply = input.int()?;
            let other = u64::from(u32::from_le_bytes(input.take()?));
            let attrs = if other != page {
                format!("href=\"{}#go_to_message{reply}\"", page_name(other))
            } else {
                format!("href=\"#go_to_message{reply}\" onclick=\"return GoToMessage({reply})\"")
            };
            body.extend_from_slice(
                format!("<div class=\"reply_to details\">In reply to <a {attrs}>this message</a></div>\n").as_bytes(),
            );
        }
        _ => return None,
    }
    for _ in 0..input.length()? {
        body.extend(media(input)?);
        if body.len() > MAX_PAGE {
            return None;
        }
    }
    let html = input.field()?;
    if !html.is_empty() {
        body.extend_from_slice(b"<div class=\"text\">\n");
        body.extend_from_slice(html.as_bytes());
        body.extend_from_slice(b"\n</div>\n");
    }
    body.extend(block("signature details", input.optional()?).bytes());
    let reactions = input.length()?;
    if reactions > 0 {
        body.extend_from_slice(b"<div class=\"reactions\">\n");
        for _ in 0..reactions {
            body.extend_from_slice(b"<span class=\"reaction\"><span class=\"emoji\">");
            Marks::Page.write(input.field()?, &mut body);
            body.extend_from_slice(b"</span><span class=\"count\">");
            body.extend(input.int()?.to_string().bytes());
            body.extend_from_slice(b"</span></span>\n");
            if body.len() > MAX_PAGE {
                return None;
            }
        }
        body.extend_from_slice(b"</div>\n");
    }
    Template::Message.write(out, |field, out| match field {
        "joined" if joined => out.extend_from_slice(b" joined"),
        "id" => out.extend(id.to_string().bytes()),
        "avatar" => out.extend_from_slice(&photo),
        "dateTitle" => Marks::Page.write(date, out),
        "date" => {
            if let Some(edit) = edited {
                Marks::Page.write(edit, out);
                out.push(b' ');
            }
            Marks::Page.write(clock, out);
        }
        "body" => out.extend_from_slice(&body),
        _ => {}
    });
    Some(())
}

fn link(path: &str) -> String {
    String::from_utf8_lossy(&escape(path, Marks::Path)).into_owned()
}

fn card(
    kind: &str,
    href: Option<&str>,
    thumb: Option<&str>,
    title: &str,
    description: Option<&str>,
    status: Option<&str>,
) -> Option<Vec<u8>> {
    let attr = href.map(|s| format!(" href=\"{}\"", link(s))).unwrap_or_default();
    let image = match thumb {
        Some(s) => format!("<img class=\"thumb pull_left\" src=\"{}\">\n", escaped(s)),
        None => "<div class=\"fill pull_left\"></div>\n".into(),
    };
    Template::Media.render(&[
        ("tag", if href.is_some() { b"a" } else { b"div" }),
        ("linkClass", if href.is_some() { b" block_link" } else { b"" }),
        ("type", kind.as_bytes()),
        ("hrefAttribute", attr.as_bytes()),
        ("image", image.as_bytes()),
        ("title", &escape(title, Marks::Page)),
        ("description", block("description", description).as_bytes()),
        ("status", block("status details", status).as_bytes()),
    ])
}

fn size(input: &mut Input<'_>, default: i64) -> Option<String> {
    let w = input.optional_long()?.unwrap_or(default);
    let h = input.optional_long()?.unwrap_or(default);
    if w <= 0 || h <= 0 {
        return Some(String::new());
    }
    let scale = 1f64.min(320. / w.max(h) as f64);
    Some(format!(" style=\"width: {}px; height: {}px\"", (w as f64 * scale) as i64, (h as f64 * scale) as i64))
}

fn image(kind: &str, wrap: &str, href: &str, src: &str, style: &str) -> Option<Vec<u8>> {
    Template::ImageAttachment.render(&[
        ("wrap", wrap.as_bytes()),
        ("kind", kind.as_bytes()),
        ("href", &escape(href, Marks::Path)),
        ("source", &escape(src, Marks::Path)),
        ("size", style.as_bytes()),
    ])
}

fn video(input: &mut Input<'_>, kind: u8, missing: &str) -> Option<Vec<u8>> {
    let thumb = input.optional()?;
    let src = input.optional()?;
    let duration = if kind == 2 { None } else { input.optional()? };
    let (title, style) = match kind {
        1 => ("Video", size(input, 0)?),
        2 => ("GIF", String::new()),
        _ => ("Video message", " style=\"border-radius: 50%\"".into()),
    };
    let Some(src) = src else {
        return card("video", None, thumb, title, duration, Some(missing));
    };
    let Some(thumb) = thumb else {
        return card("video", Some(src), None, title, None, duration);
    };
    let time =
        duration.map(|s| format!("<div class=\"video_duration details\">{}</div>", escaped(s))).unwrap_or_default();
    Template::VideoAttachment.render(&[
        ("linkClass", if kind == 2 { b"animated_wrap" } else { b"video_file_wrap" }),
        ("round", if kind == 3 { b" round" } else { b"" }),
        ("href", &escape(src, Marks::Path)),
        ("thumbnail", &escape(thumb, Marks::Path)),
        ("imageClass", if kind == 2 { b"animated" } else { b"video_file" }),
        ("size", style.as_bytes()),
        ("play", if kind == 2 { br#"<div class="gif_play">GIF</div>"# } else { br#"<div class="video_play"></div>"# }),
        ("duration", time.as_bytes()),
    ])
}

fn poll(input: &mut Input<'_>, checklist: bool) -> Option<Vec<u8>> {
    let question = input.field()?;
    let mut total = "";
    let mut details = "Checklist".to_owned();
    if !checklist {
        total = input.field()?;
        let closed = input.bit()?;
        details = if input.bit()? { "Anonymous poll" } else { "Poll" }.into();
        if closed {
            details.push_str(", Final results");
        }
    }
    let mut answers = String::new();
    for _ in 0..input.length()? {
        let text = input.field()?;
        answers.push_str("<div class=\"answer\">");
        if checklist {
            answers.push_str(if input.bit()? { "&#9745; " } else { "&#9744; " });
            write!(answers, "<bdi>{}</bdi>", escaped(text)).ok()?;
        } else {
            write!(answers, "- <bdi>{}</bdi>", escaped(text)).ok()?;
            let votes = input.field()?;
            if !votes.is_empty() {
                write!(answers, " <span class=\"details\">{}</span>", escaped(votes)).ok()?;
            }
        }
        answers.push_str("</div>\n");
        if answers.len() > MAX_PAGE {
            return None;
        }
    }
    Template::Poll.render(&[
        ("question", format!("<bdi>{}</bdi>", escaped(question)).as_bytes()),
        ("details", details.as_bytes()),
        ("answers", answers.as_bytes()),
        ("total", &escape(total, Marks::Page)),
    ])
}

fn webpage(input: &mut Input<'_>) -> Option<Vec<u8>> {
    let site = present(input.optional()?);
    let title = input.optional()?;
    let text = input.optional()?;
    let url = present(input.optional()?).filter(|url| allowed(url));
    let image = present(input.optional()?);
    let accent = present(input.optional()?);
    let mut attrs = url.map(|s| format!(" href=\"{}\"", escaped(s))).unwrap_or_default();
    if let Some(color) = accent {
        write!(attrs, " style=\"border-left-color: {}\"", escaped(color)).ok()?;
    }
    let mut body = String::new();
    if let Some(photo) = image {
        writeln!(body, "<img class=\"webpage_photo pull_right\" src=\"{}\"/>", escaped(photo)).ok()?;
    }
    if let Some(name) = site {
        body.push_str("<div class=\"webpage_site\"");
        if let Some(color) = accent {
            write!(body, " style=\"color: {}\"", escaped(color)).ok()?;
        }
        writeln!(body, ">{}</div>", escaped(name)).ok()?;
    }
    body.push_str(&block("webpage_title bold", title));
    body.push_str(&block("webpage_description", text));
    Template::Webpage.render(&[
        ("tag", if url.is_some() { b"a" } else { b"div" }),
        ("attributes", attrs.as_bytes()),
        ("body", body.as_bytes()),
    ])
}

fn ends(path: &str, extension: &str) -> bool {
    path.strip_suffix(extension).is_some_and(|name| !name.ends_with(joins_the_next))
}

fn media(input: &mut Input<'_>) -> Option<Vec<u8>> {
    let unavailable = input.bit()?.then_some("Unavailable, please try again later.");
    let missing = unavailable.unwrap_or("Not included, change data exporting settings to download.");
    match input.tag()? {
        0 => {
            let src = input.optional()?;
            let style = size(input, 0)?;
            match src {
                Some(src) => image("photo", "photo_wrap", src, src, &style),
                None => card("photo", None, None, "Photo", None, Some(missing)),
            }
        }
        kind @ 1..=3 => video(input, kind, missing),
        4 => {
            let src = input.optional()?;
            let thumb = input.optional()?;
            let style = size(input, 128)?;
            let emoji = input.optional()?;
            if let Some(path) = src {
                let tgs = ends(path, ".tgs");
                let source = if tgs || ends(path, ".webm") { thumb } else { src };
                if let Some(source) = source {
                    return image(
                        "sticker",
                        if tgs { "sticker_file_wrap" } else { "sticker_wrap" },
                        path,
                        source,
                        &style,
                    );
                }
            }
            let title = emoji.map(|s| format!("Sticker {s}")).unwrap_or_else(|| "Sticker".to_owned());
            card(
                "photo",
                src,
                if src.is_none() { thumb } else { None },
                &title,
                None,
                if src.is_none() { unavailable } else { None },
            )
        }
        kind @ 5..=7 => {
            let src = input.optional()?;
            let thumb = if kind == 7 { input.optional()? } else { None };
            let title = if kind == 5 { "Voice message" } else { input.field()? };
            let status = input.field()?;
            let label = match kind {
                5 => "voice_message",
                6 => "audio_file",
                _ => "file",
            };
            card(
                label,
                src,
                thumb,
                title,
                None,
                Some(if src.is_none() { unavailable.unwrap_or(status) } else { status }),
            )
        }
        8 => {
            let first = input.field()?;
            let last = input.field()?;
            let phone = input.field()?;
            let name = match (first.is_empty(), last.is_empty()) {
                (true, true) => phone,
                (false, true) => first,
                (true, false) => last,
                _ => &format!("{first} {last}"),
            };
            card("contact", None, None, name, None, Some(phone))
        }
        9 => {
            let href = format!("https://maps.google.com/?q={}", input.field()?);
            let coords = input.field()?;
            let title = input.field()?;
            let status = input.optional()?.map(|s| format!("{s}\n{coords}"));
            card("location", Some(&href), None, title, None, Some(status.as_deref().unwrap_or(coords)))
        }
        10 => poll(input, false),
        11 => poll(input, true),
        12 => webpage(input),
        13 => card("file", None, None, input.field()?, None, input.optional()?),
        _ => None,
    }
}

pub fn chat_header(
    title: &str,
    avatar: Option<&str>,
    color: i64,
    initials: &str,
    subtitle: Option<&str>,
) -> Vec<u8> {
    Template::ChatHeader
        .render(&[
            ("title", &escape(title, Marks::Page)),
            ("avatar", &userpic(color, initials, avatar, 44)),
            ("subtitle", block("subtitle details", subtitle).as_bytes()),
        ])
        .unwrap_or_default()
}

pub fn chat_service(id: Option<i32>, html: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(html.len() + 64);
    service(id, html, &mut out);
    out
}

pub fn chat_footer(index: u64, next: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(256);
    footer(index, next, &mut out);
    out
}

pub fn chat_media(data: &[u8]) -> Option<Vec<u8>> {
    let mut input = Input(data);
    let out = media(&mut input)?;
    input.0.is_empty().then_some(out)
}

struct StreamPlacement<'a> {
    stream: &'a ChatStream,
    author: Option<i64>,
    timestamp: i32,
    day: &'a str,
    starts_group: bool,
}

struct Rendered<'a> {
    bytes: Vec<u8>,
    id: i32,
    bot: Option<&'a str>,
}

pub fn chat_message(data: &[u8], page: u64, joined: bool) -> Option<Vec<u8>> {
    Some(render_chat_message(data, page, joined, None)?.bytes)
}

fn render_chat_message<'a>(
    data: &'a [u8], page: u64, mut joined: bool, stream: Option<StreamPlacement<'_>>,
) -> Option<Rendered<'a>> {
    let extra = stream.as_ref().map_or(0, |s| s.day.len() + 2);
    if data.len().checked_add(extra)? > MAX_PAGE {
        return None;
    }
    let mut input = Input(data);
    let id = input.int()?;
    let name = input.field()?;
    let color = input.long()?;
    let initials = input.field()?;
    let avatar = present(input.optional()?);
    let date = input.field()?;
    let clock = input.field()?;
    let edited = input.optional()?;
    let bot = input.optional()?;
    let forwarded = input.optional()?;
    let date_title;
    let date = if let Some(s) = &stream {
        let same_bot = match (s.stream.bot.as_deref(), bot) {
            (Some(a), Some(b)) => is_same(a, b),
            (None, None) => true,
            _ => false,
        };
        joined = !s.starts_group && s.author.is_some() && s.author == s.stream.author && same_bot
            && i64::from(s.timestamp) - i64::from(s.stream.timestamp) < 15 * 60;
        date_title = format!("{}, {date}", s.day);
        if date_title.len() > MAX_MESSAGE { return None; }
        &date_title
    } else {
        date
    };
    let mut body = Vec::new();
    let mut photo = Vec::new();
    if !joined {
        photo = if let Some(src) = avatar {
            Template::MessagePhoto.render(&[("photo", &escape(src, Marks::Page))])?
        } else {
            Template::MessageInitials.render(&[
                ("bucket", color.checked_add(1)?.to_string().as_bytes()),
                ("initials", &escape(initials, Marks::Page)),
            ])?
        };
        body.extend_from_slice(b"<div class=\"from_name\">\n");
        if bot.is_some() {
            body.extend_from_slice(b"<bdi>");
        }
        Marks::Page.write(name, &mut body);
        if let Some(via) = bot {
            body.extend_from_slice(b"</bdi> <span class=\"details\">via @");
            Marks::Page.write(via, &mut body);
            body.extend_from_slice(b"</span>");
        }
        body.extend_from_slice(b"\n</div>\n");
    }
    if let Some(from) = forwarded {
        body.extend_from_slice(b"<div class=\"forwarded_from details\">Forwarded from <bdi>");
        Marks::Page.write(from, &mut body);
        body.extend_from_slice(b"</bdi></div>\n");
    }
    match input.tag()? {
        0 => {}
        1 => body.extend_from_slice(b"<div class=\"reply_to details\">In reply to a message in another chat</div>\n"),
        2 => {
            let reply = input.int()?;
            let other = if let Some(s) = &stream {
                // In the Swift writer the current id was entered before resolving replies.
                if data.len().checked_add(extra)?.checked_add(4)? > MAX_PAGE { return None; }
                if reply == id { page } else { s.stream.pages.get(&reply).copied().map(u64::from).unwrap_or(page) }
            } else {
                u64::from(u32::from_le_bytes(input.take()?))
            };
            let attrs = if other != page {
                format!("href=\"{}#go_to_message{reply}\"", page_name(other))
            } else {
                format!("href=\"#go_to_message{reply}\" onclick=\"return GoToMessage({reply})\"")
            };
            body.extend_from_slice(
                format!("<div class=\"reply_to details\">In reply to <a {attrs}>this message</a></div>\n").as_bytes(),
            );
        }
        _ => return None,
    }
    for _ in 0..input.length()? {
        body.extend(media(&mut input)?);
        if body.len() > MAX_PAGE {
            return None;
        }
    }
    let html = input.text()?;
    if !html.is_empty() {
        body.extend_from_slice(b"<div class=\"text\">\n");
        body.extend_from_slice(html.as_bytes());
        body.extend_from_slice(b"\n</div>\n");
    }
    body.extend(block("signature details", input.optional()?).bytes());
    let reactions = input.length()?;
    if reactions > 0 {
        body.extend_from_slice(b"<div class=\"reactions\">\n");
        for _ in 0..reactions {
            body.extend_from_slice(b"<span class=\"reaction\"><span class=\"emoji\">");
            Marks::Page.write(input.field()?, &mut body);
            body.extend_from_slice(b"</span><span class=\"count\">");
            body.extend(input.int()?.to_string().bytes());
            body.extend_from_slice(b"</span></span>\n");
            if body.len() > MAX_PAGE {
                return None;
            }
        }
        body.extend_from_slice(b"</div>\n");
    }
    if !input.0.is_empty() {
        return None;
    }
    let mut out = Vec::with_capacity(body.len() + photo.len() + 256);
    Template::Message.write(&mut out, |field, out| match field {
        "joined" if joined => out.extend_from_slice(b" joined"),
        "id" => out.extend(id.to_string().bytes()),
        "avatar" => out.extend_from_slice(&photo),
        "dateTitle" => Marks::Page.write(date, out),
        "date" => {
            if let Some(edit) = edited {
                Marks::Page.write(edit, out);
                out.push(b' ');
            }
            Marks::Page.write(clock, out);
        }
        "body" => out.extend_from_slice(&body),
        _ => {}
    });
    Some(Rendered { bytes: out, id, bot })
}

// A single exported chat, with page-local grouping and a cross-page reply index.
// File handles and localized date formatting remain in the host.
pub struct ChatStream {
    header: Vec<u8>,
    limit: u64,
    page: u32,
    count: u64,
    pages: HashMap<i32, u32>,
    day: String,
    author: Option<i64>,
    bot: Option<String>,
    timestamp: i32,
}

impl ChatStream {
    pub fn open(data: &[u8]) -> Option<Self> {
        let mut input = Input(data);
        let limit = u64::from_le_bytes(input.take()?).max(1);
        // Same fields and acceptance as run_chat's original header operation.
        let title = input.text()?;
        let avatar = if input.bit()? { Some(input.text()?) } else { None };
        let color = input.long()?;
        let initials = input.text()?;
        let subtitle = if input.bit()? { Some(input.text()?) } else { None };
        if !input.0.is_empty() { return None; }
        Some(Self {
            header: chat_header(title, avatar, color, initials, subtitle),
            limit, page: 0, count: 0, pages: HashMap::new(), day: String::new(),
            author: None, bot: None, timestamp: 0,
        })
    }

    pub fn step(&mut self, data: &[u8]) -> Option<Vec<u8>> {
        let mut input = Input(data);
        let op = input.tag()?;
        match op {
            0 => return input.0.is_empty().then(|| self.header.clone()),
            3 => return input.0.is_empty().then(|| chat_footer(u64::from(self.page), false)),
            1 | 2 => {},
            _ => return None,
        }
        let timestamp = input.int()?;
        let day = input.text()?;
        let rollover = self.count >= self.limit;
        let page = if rollover { self.page.checked_add(1)? } else { self.page };
        let old_day = if rollover { "" } else { &self.day };
        let new_day = !is_same(old_day, day);
        let effective_day = if new_day { day } else { old_day };
        let (row, id, author, bot) = if op == 1 {
            let id = if input.bit()? { Some(input.int()?) } else { None };
            let html = input.text()?;
            if !input.0.is_empty() { return None; }
            (chat_service(id, html), id, None, self.bot.clone())
        } else {
            let author = input.optional_long()?;
            let result = render_chat_message(input.0, u64::from(page), false, Some(StreamPlacement {
                stream: self, author, timestamp, day: effective_day, starts_group: rollover || new_day,
            }))?;
            (result.bytes, Some(result.id), author, result.bot.map(str::to_owned))
        };

        // Normal rows are raw HTML. Only a rollover has a NUL frame prefix,
        // followed by the new page index and the old page's footer.
        let mut out = Vec::new();
        if rollover {
            out.push(0);
            let footer = chat_footer(u64::from(self.page), true);
            out.extend(page.to_le_bytes());
            out.extend(u32::try_from(footer.len()).ok()?.to_le_bytes());
            out.extend(footer);
            out.extend(&self.header);
        }
        if new_day {
            service(None, &escaped(day), &mut out);
        }
        let out = if out.is_empty() { row } else { out.extend(row); out };
        self.page = page;
        self.count = if rollover { 1 } else { self.count.checked_add(1)? };
        if rollover || new_day { self.day = effective_day.to_owned(); }
        if let Some(id) = id { self.pages.insert(id, page); }
        self.author = author;
        self.bot = bot;
        self.timestamp = timestamp;
        Some(out)
    }
}
