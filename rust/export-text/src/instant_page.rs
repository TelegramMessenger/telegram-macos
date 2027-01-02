use crate::bodies::allowed;
use crate::{Marks, escape};
use std::borrow::Cow;
use telegram_characters::{extends_the_last, joins_the_last, shifted};

pub enum RichText<'a> {
    Empty,
    Plain(&'a str),
    Styled(TextStyle, Box<RichText<'a>>),
    Url { text: Box<RichText<'a>>, url: &'a str },
    AutoUrl(Box<RichText<'a>>),
    Email { text: Box<RichText<'a>>, email: &'a str },
    AutoEmail(Box<RichText<'a>>),
    Phone { text: Box<RichText<'a>>, phone: &'a str },
    AutoPhone(Box<RichText<'a>>),
    Concat(Vec<RichText<'a>>),
    Formula(&'a str),
    CustomEmoji(&'a str),
    Image,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum TextStyle {
    Bold,
    Italic,
    Underline,
    Strikethrough,
    Fixed,
    Subscript,
    Superscript,
    Marked,
    Spoiler,
    Unmarked,
}

impl TextStyle {
    fn tags(self) -> (&'static str, &'static str) {
        match self {
            Self::Bold => ("<strong>", "</strong>"),
            Self::Italic => ("<em>", "</em>"),
            Self::Underline => ("<u>", "</u>"),
            Self::Strikethrough => ("<s>", "</s>"),
            Self::Fixed => ("<code>", "</code>"),
            Self::Subscript => ("<sub>", "</sub>"),
            Self::Superscript => ("<sup>", "</sup>"),
            Self::Marked => ("<mark>", "</mark>"),
            Self::Spoiler => ("<span class=\"spoiler hidden\" onclick=\"ShowSpoiler(this)\"><span>", "</span></span>"),
            Self::Unmarked => ("", ""),
        }
    }
}

pub struct Caption<'a> {
    pub text: RichText<'a>,
    pub credit: RichText<'a>,
}

pub enum ItemBody<'a> {
    Unknown,
    Text(RichText<'a>),
    Blocks(Vec<Block<'a>>),
}

pub struct ListItem<'a> {
    pub body: ItemBody<'a>,
    pub number: Option<&'a str>,
    pub checked: Option<bool>,
}

pub struct Cell<'a> {
    pub text: Option<RichText<'a>>,
    pub is_header: bool,
    pub colspan: i32,
    pub rowspan: i32,
}

pub struct Article<'a> {
    pub url: &'a str,
    pub title: Option<&'a str>,
}

pub enum Block<'a> {
    Title(RichText<'a>),
    Header(RichText<'a>),
    Subheader(RichText<'a>),
    Kicker(RichText<'a>),
    Heading(RichText<'a>, i32),
    Paragraph(RichText<'a>),
    Note(RichText<'a>),
    Preformatted(RichText<'a>),
    Formula(&'a str),
    Divider,
    List { items: Vec<ListItem<'a>>, is_ordered: bool },
    BlockQuote { blocks: Vec<Block<'a>>, caption: RichText<'a> },
    PullQuote { text: RichText<'a>, caption: RichText<'a> },
    Table { title: RichText<'a>, rows: Vec<Vec<Cell<'a>>> },
    Expandable { title: RichText<'a>, blocks: Vec<Block<'a>>, is_expanded: bool },
    Cover(Box<Block<'a>>),
    Media(Caption<'a>),
    Collage { items: Vec<Block<'a>>, caption: Caption<'a> },
    WebEmbed { url: Option<&'a str>, caption: Caption<'a> },
    PostEmbed { url: &'a str, author: &'a str, blocks: Vec<Block<'a>>, caption: Caption<'a> },
    RelatedArticles { title: RichText<'a>, articles: Vec<Article<'a>> },
    Other,
}

pub fn instant_page_html<'a>(
    blocks: &[Block<'a>],
    is_complete: bool,
    mut media: impl FnMut(&Block<'a>) -> String,
) -> String {
    let mut out = String::new();
    blocks_html(blocks, &mut media, &mut out);
    if !is_complete {
        out.push_str("<p class=\"details\">The app has only the beginning of this message.</p>\n");
    }
    out
}

pub fn instant_page_text(blocks: &[Block<'_>]) -> String {
    let mut out = String::new();
    blocks_text(blocks, &mut out);
    out
}

fn put(out: &mut String, text: &str, marks: Marks) {
    let bytes = escape(text, marks);
    out.push_str(std::str::from_utf8(&bytes).unwrap_or_default());
}

fn lines(text: &str) -> impl Iterator<Item = &str> {
    let mut start = Some(0);
    let mut breaks =
        text.match_indices('\n').filter(|&(at, _)| !text[at + 1..].chars().next().is_some_and(extends_the_last));
    std::iter::from_fn(move || {
        let from = start?;
        let end = breaks.next().map(|(at, _)| at);
        start = end.map(|at| at + 1);
        Some(&text[from..end.unwrap_or(text.len())])
    })
}

fn push_joined(out: &mut String, text: &str, between: &str) {
    for (at, line) in lines(text).enumerate() {
        if at > 0 {
            out.push_str(between);
        }
        out.push_str(line);
    }
}

fn normalized(url: &str) -> Cow<'_, str> {
    let ends_a_character = |at: usize| !url[at..].chars().next().is_some_and(joins_the_last);
    let is_prefix = |prefix: &str| {
        let start = url.as_bytes().get(..prefix.len());
        start.is_some_and(|start| start.eq_ignore_ascii_case(prefix.as_bytes())) && ends_a_character(prefix.len())
    };
    let scheme = url.match_indices("://").find(|&(at, _)| !url[at + 3..].chars().next().is_some_and(extends_the_last));
    let has_scheme = scheme.is_some_and(|(at, _)| {
        url.as_bytes()[0].is_ascii_alphabetic()
            && url.as_bytes()[..at].iter().all(|&b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
    });
    if has_scheme || is_prefix("mailto:") || is_prefix("tel:") {
        Cow::Borrowed(url)
    } else {
        Cow::Owned(format!("http://{url}"))
    }
}

fn rich_html(text: &RichText<'_>, out: &mut String) {
    match text {
        RichText::Empty | RichText::Image => {}
        RichText::Plain(string) => {
            for (at, line) in lines(string).enumerate() {
                if at > 0 {
                    out.push_str("<br>");
                }
                put(out, line, Marks::Rich);
            }
        }
        RichText::Styled(style, inner) => {
            let (open, close) = style.tags();
            out.push_str(open);
            rich_html(inner, out);
            out.push_str(close);
        }
        RichText::Url { text, url } => link(allowed(url).then_some(url), text, out),
        RichText::AutoUrl(inner) => {
            let plain = plain_text(inner);
            let url = normalized(&plain);
            link(allowed(&url).then_some(&url), inner, out);
        }
        RichText::Email { text, email } => link(Some(&format!("mailto:{email}")), text, out),
        RichText::AutoEmail(inner) => link(Some(&format!("mailto:{}", plain_text(inner))), inner, out),
        RichText::Phone { text, phone } => link(Some(&format!("tel:{phone}")), text, out),
        RichText::AutoPhone(inner) => link(Some(&format!("tel:{}", plain_text(inner))), inner, out),
        RichText::Concat(parts) => parts.iter().for_each(|part| rich_html(part, out)),
        RichText::Formula(latex) => {
            out.push_str("<code>");
            put(out, latex, Marks::Rich);
            out.push_str("</code>");
        }
        RichText::CustomEmoji(alt) => put(out, alt, Marks::Rich),
    }
}

fn link(href: Option<&str>, inner: &RichText<'_>, out: &mut String) {
    let Some(href) = href else { return rich_html(inner, out) };
    out.push_str("<a href=\"");
    put(out, href, Marks::Page);
    out.push_str("\">");
    rich_html(inner, out);
    out.push_str("</a>");
}

pub fn plain_text(text: &RichText<'_>) -> String {
    let mut out = String::new();
    add_plain(text, &mut out);
    out
}

fn add_plain(text: &RichText<'_>, out: &mut String) {
    match text {
        RichText::Empty | RichText::Image => {}
        RichText::Plain(string) | RichText::Formula(string) | RichText::CustomEmoji(string) => out.push_str(string),
        RichText::Styled(style @ (TextStyle::Subscript | TextStyle::Superscript), inner) => {
            let plain = plain_text(inner);
            match shifted(&plain, *style == TextStyle::Superscript) {
                Some(shifted) => out.push_str(&shifted),
                None => out.push_str(&plain),
            }
        }
        RichText::Styled(_, inner)
        | RichText::Url { text: inner, .. }
        | RichText::AutoUrl(inner)
        | RichText::Email { text: inner, .. }
        | RichText::AutoEmail(inner)
        | RichText::Phone { text: inner, .. }
        | RichText::AutoPhone(inner) => add_plain(inner, out),
        RichText::Concat(parts) => parts.iter().for_each(|part| add_plain(part, out)),
    }
}

fn wrapped(out: &mut String, open: &str, text: &RichText<'_>, close: &str) {
    out.push_str(open);
    rich_html(text, out);
    out.push_str(close);
}

fn filled(out: &mut String, open: &str, text: &RichText<'_>, close: &str) {
    let start = out.len();
    out.push_str(open);
    let inside = out.len();
    rich_html(text, out);
    if out.len() == inside {
        out.truncate(start);
    } else {
        out.push_str(close);
    }
}

fn caption_html(caption: &Caption<'_>, out: &mut String) {
    filled(out, "<p class=\"details\">", &caption.text, "</p>\n");
    filled(out, "<p class=\"details\">", &caption.credit, "</p>\n");
}

fn link_html(url: &str, title: Option<&str>, out: &mut String) {
    let text = title.filter(|title| !title.is_empty()).unwrap_or(url);
    let is_allowed = allowed(url);
    if is_allowed {
        out.push_str("<a href=\"");
        put(out, url, Marks::Page);
        out.push_str("\">");
    }
    put(out, text, Marks::Rich);
    if is_allowed {
        out.push_str("</a>");
    }
}

fn check_box(checked: Option<bool>) -> &'static str {
    match checked {
        None => "",
        Some(true) => "&#9745; ",
        Some(false) => "&#9744; ",
    }
}

fn blocks_html<'a>(blocks: &[Block<'a>], media: &mut dyn FnMut(&Block<'a>) -> String, out: &mut String) {
    blocks.iter().for_each(|block| block_html(block, media, out));
}

fn block_html<'a>(block: &Block<'a>, media: &mut dyn FnMut(&Block<'a>) -> String, out: &mut String) {
    match block {
        Block::Title(text) => wrapped(out, "<h1>", text, "</h1>\n"),
        Block::Header(text) => wrapped(out, "<h2>", text, "</h2>\n"),
        Block::Subheader(text) => wrapped(out, "<h3>", text, "</h3>\n"),
        Block::Kicker(text) => wrapped(out, "<h4>", text, "</h4>\n"),
        Block::Heading(text, level) => {
            let level = level.clamp(&1, &6);
            wrapped(out, &format!("<h{level}>"), text, &format!("</h{level}>\n"));
        }
        Block::Paragraph(text) => filled(out, "<p>", text, "</p>\n"),
        Block::Note(text) => filled(out, "<p class=\"details\">", text, "</p>\n"),
        Block::Preformatted(text) => {
            out.push_str("<pre>");
            put(out, &plain_text(text), Marks::Rich);
            out.push_str("</pre>\n");
        }
        Block::Formula(latex) => {
            out.push_str("<pre>");
            put(out, latex, Marks::Rich);
            out.push_str("</pre>\n");
        }
        Block::Divider => out.push_str("<hr>\n"),
        Block::List { items, is_ordered } => {
            let tag = if *is_ordered { "ol" } else { "ul" };
            out.extend(["<", tag, ">\n"]);
            for item in items {
                if matches!(item.body, ItemBody::Unknown) {
                    continue;
                }
                out.push_str("<li");
                if let Some(value) = item.number.filter(|_| *is_ordered).and_then(|n| n.parse::<i32>().ok()) {
                    out.push_str(&format!(" value=\"{value}\""));
                }
                out.push('>');
                out.push_str(check_box(item.checked));
                match &item.body {
                    ItemBody::Text(text) => rich_html(text, out),
                    ItemBody::Blocks(blocks) => blocks_html(blocks, media, out),
                    ItemBody::Unknown => {}
                }
                out.push_str("</li>\n");
            }
            out.extend(["</", tag, ">\n"]);
        }
        Block::BlockQuote { blocks, caption } => {
            out.push_str("<blockquote>\n");
            blocks_html(blocks, media, out);
            filled(out, "<p class=\"details\">", caption, "</p>\n");
            out.push_str("</blockquote>\n");
        }
        Block::PullQuote { text, caption } => {
            out.push_str("<blockquote>\n");
            wrapped(out, "<p>", text, "</p>\n");
            filled(out, "<p class=\"details\">", caption, "</p>\n");
            out.push_str("</blockquote>\n");
        }
        Block::Table { title, rows } => {
            filled(out, "<h4>", title, "</h4>\n");
            out.push_str("<table>\n");
            for row in rows {
                out.push_str("<tr>\n");
                for cell in row {
                    let tag = if cell.is_header { "th" } else { "td" };
                    out.extend(["<", tag]);
                    if cell.colspan > 1 {
                        out.push_str(&format!(" colspan=\"{}\"", cell.colspan));
                    }
                    if cell.rowspan > 1 {
                        out.push_str(&format!(" rowspan=\"{}\"", cell.rowspan));
                    }
                    out.push('>');
                    if let Some(text) = &cell.text {
                        rich_html(text, out);
                    }
                    out.extend(["</", tag, ">\n"]);
                }
                out.push_str("</tr>\n");
            }
            out.push_str("</table>\n");
        }
        Block::Expandable { title, blocks, is_expanded } => {
            out.push_str(if *is_expanded { "<details open>\n" } else { "<details>\n" });
            wrapped(out, "<summary>", title, "</summary>\n");
            blocks_html(blocks, media, out);
            out.push_str("</details>\n");
        }
        Block::Cover(inner) => block_html(inner, media, out),
        Block::Media(caption) => {
            let html = media(block);
            if !html.is_empty() {
                out.extend(["<div class=\"clearfix\">\n", &html, "</div>\n"]);
            }
            caption_html(caption, out);
        }
        Block::Collage { items, caption } => {
            blocks_html(items, media, out);
            caption_html(caption, out);
        }
        Block::WebEmbed { url, caption } => {
            if let Some(url) = url {
                out.push_str("<p>");
                link_html(url, None, out);
                out.push_str("</p>\n");
            }
            caption_html(caption, out);
        }
        Block::PostEmbed { url, author, blocks, caption } => {
            out.push_str("<blockquote>\n<p>");
            link_html(url, Some(author), out);
            out.push_str("</p>\n");
            blocks_html(blocks, media, out);
            caption_html(caption, out);
            out.push_str("</blockquote>\n");
        }
        Block::RelatedArticles { title, articles } => {
            filled(out, "<h4>", title, "</h4>\n");
            out.push_str("<ul>\n");
            for article in articles {
                out.push_str("<li>");
                link_html(article.url, article.title, out);
                out.push_str("</li>\n");
            }
            out.push_str("</ul>\n");
        }
        Block::Other => {}
    }
}

fn line(out: &mut String, start: usize, write: impl FnOnce(&mut String)) {
    let before = out.len();
    if before > start {
        out.push('\n');
    }
    let inside = out.len();
    write(out);
    if out.len() == inside {
        out.truncate(before);
    }
}

fn blocks_text(blocks: &[Block<'_>], out: &mut String) {
    let start = out.len();
    for block in blocks {
        line(out, start, |out| block_text(block, out));
    }
}

fn caption_text(caption: &Caption<'_>, out: &mut String) {
    let start = out.len();
    line(out, start, |out| add_plain(&caption.text, out));
    line(out, start, |out| add_plain(&caption.credit, out));
}

fn block_text(block: &Block<'_>, out: &mut String) {
    let start = out.len();
    match block {
        Block::Title(text)
        | Block::Header(text)
        | Block::Subheader(text)
        | Block::Kicker(text)
        | Block::Heading(text, _)
        | Block::Paragraph(text)
        | Block::Note(text)
        | Block::Preformatted(text) => add_plain(text, out),
        Block::Formula(latex) => out.push_str(latex),
        Block::List { items, is_ordered } => {
            for (index, item) in items.iter().enumerate() {
                let body = match &item.body {
                    ItemBody::Unknown => continue,
                    ItemBody::Text(text) => plain_text(text),
                    ItemBody::Blocks(blocks) => instant_page_text(blocks),
                };
                if body.is_empty() {
                    continue;
                }
                line(out, start, |out| {
                    if *is_ordered {
                        match item.number.filter(|number| !number.is_empty()) {
                            Some(number) => out.push_str(number),
                            None => out.push_str(&(index + 1).to_string()),
                        }
                        out.push_str(". ");
                    } else {
                        out.push_str("- ");
                    }
                    out.push_str(match item.checked {
                        None => "",
                        Some(true) => "☑ ",
                        Some(false) => "☐ ",
                    });
                    push_joined(out, &body, "\n  ");
                });
            }
        }
        Block::BlockQuote { blocks, caption } => {
            line(out, start, |out| blocks_text(blocks, out));
            line(out, start, |out| add_plain(caption, out));
        }
        Block::PullQuote { text, caption } => {
            line(out, start, |out| add_plain(text, out));
            line(out, start, |out| add_plain(caption, out));
        }
        Block::Table { title, rows } => {
            line(out, start, |out| add_plain(title, out));
            for row in rows {
                line(out, start, |out| {
                    for (at, cell) in row.iter().enumerate() {
                        if at > 0 {
                            out.push('\t');
                        }
                        if let Some(text) = &cell.text {
                            push_joined(out, &plain_text(text), " ");
                        }
                    }
                });
            }
        }
        Block::Expandable { title, blocks, .. } => {
            line(out, start, |out| add_plain(title, out));
            line(out, start, |out| blocks_text(blocks, out));
        }
        Block::Cover(inner) => block_text(inner, out),
        Block::Media(caption) => caption_text(caption, out),
        Block::Collage { items, caption } => {
            line(out, start, |out| blocks_text(items, out));
            line(out, start, |out| caption_text(caption, out));
        }
        Block::WebEmbed { url, caption } => {
            line(out, start, |out| out.push_str(url.unwrap_or_default()));
            line(out, start, |out| caption_text(caption, out));
        }
        Block::PostEmbed { url, author, blocks, caption } => {
            line(out, start, |out| out.push_str(author));
            line(out, start, |out| out.push_str(url));
            line(out, start, |out| blocks_text(blocks, out));
            line(out, start, |out| caption_text(caption, out));
        }
        Block::RelatedArticles { title, articles } => {
            line(out, start, |out| add_plain(title, out));
            for article in articles {
                line(out, start, |out| out.push_str(article.title.unwrap_or_default()));
                line(out, start, |out| out.push_str(article.url));
            }
        }
        Block::Divider | Block::Other => {}
    }
}
