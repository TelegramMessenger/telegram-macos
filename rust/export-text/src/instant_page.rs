use crate::bodies::allowed;
use crate::Marks;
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
    fn tags(self) -> (&'static [u8], &'static [u8]) {
        match self {
            Self::Bold => (b"<strong>", b"</strong>"),
            Self::Italic => (b"<em>", b"</em>"),
            Self::Underline => (b"<u>", b"</u>"),
            Self::Strikethrough => (b"<s>", b"</s>"),
            Self::Fixed => (b"<code>", b"</code>"),
            Self::Subscript => (b"<sub>", b"</sub>"),
            Self::Superscript => (b"<sup>", b"</sup>"),
            Self::Marked => (b"<mark>", b"</mark>"),
            Self::Spoiler => (b"<span class=\"spoiler hidden\" onclick=\"ShowSpoiler(this)\"><span>", b"</span></span>"),
            Self::Unmarked => (b"", b""),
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

const HEADINGS: [(&[u8], &[u8]); 6] = [
    (b"<h1>", b"</h1>\n"),
    (b"<h2>", b"</h2>\n"),
    (b"<h3>", b"</h3>\n"),
    (b"<h4>", b"</h4>\n"),
    (b"<h5>", b"</h5>\n"),
    (b"<h6>", b"</h6>\n"),
];

pub fn instant_page_html<'a>(
    blocks: &[Block<'a>],
    is_complete: bool,
    mut media: impl FnMut(&Block<'a>) -> String,
) -> String {
    let mut out = Vec::with_capacity(blocks.len().saturating_mul(64));
    let mut pool = Vec::new();
    blocks_html(blocks, &mut media, &mut out, &mut pool);
    if !is_complete {
        out.extend_from_slice(b"<p class=\"details\">The app has only the beginning of this message.</p>\n");
    }
    String::from_utf8(out).unwrap_or_default()
}

pub fn instant_page_text(blocks: &[Block<'_>]) -> String {
    let mut out = String::with_capacity(blocks.len().saturating_mul(32));
    let mut pool = Vec::new();
    blocks_text(blocks, &mut out, &mut pool);
    out
}

#[inline]
fn take_buf(pool: &mut Vec<String>) -> String {
    let mut buf = pool.pop().unwrap_or_default();
    buf.clear();
    buf
}

#[inline]
fn push_i32(out: &mut Vec<u8>, value: i32) {
    let mut buf = [0u8; 11];
    let mut pos = buf.len();
    let negative = value < 0;
    let mut n = value.unsigned_abs();
    loop {
        pos -= 1;
        buf[pos] = b'0' + (n % 10) as u8;
        n /= 10;
        if n == 0 {
            break;
        }
    }
    if negative {
        pos -= 1;
        buf[pos] = b'-';
    }
    out.extend_from_slice(&buf[pos..]);
}

#[inline]
fn push_usize(out: &mut String, mut n: usize) {
    let mut buf = [0u8; 20];
    let mut pos = buf.len();
    loop {
        pos -= 1;
        buf[pos] = b'0' + (n % 10) as u8;
        n /= 10;
        if n == 0 {
            break;
        }
    }
    for &byte in &buf[pos..] {
        out.push(byte as char);
    }
}

#[inline]
fn put(out: &mut Vec<u8>, text: &str, marks: Marks) {
    let bytes = text.as_bytes();
    if bytes.len() < 32 {
        let dirty = match marks {
            Marks::Rich => bytes.iter().fold(0u8, |a, &b| a | u8::from((b == b'&') | (b == b'<') | (b == b'>'))),
            Marks::Page => {
                bytes.iter().fold(0u8, |a, &b| a | u8::from((b == b'&') | (b == b'<') | (b == b'>') | (b == b'"')))
            }
            _ => 1,
        };
        if dirty == 0 {
            out.extend_from_slice(bytes);
            return;
        }
    }
    marks.write(text, out);
}

#[inline]
fn for_each_line(text: &str, mut f: impl FnMut(bool, &str)) {
    let bytes = text.as_bytes();
    let mut start = 0;
    let mut first = true;
    let mut offset = 0;
    while let Some(rel) = bytes[offset..].iter().position(|&b| b == b'\n') {
        let at = offset + rel;
        let next = at + 1;
        let joined = next < bytes.len()
            && !bytes[next].is_ascii()
            && text[next..].chars().next().is_some_and(extends_the_last);
        if !joined {
            f(!first, &text[start..at]);
            first = false;
            start = next;
        }
        offset = next;
    }
    f(!first, &text[start..]);
}

#[inline]
fn push_joined(out: &mut String, text: &str, between: &str) {
    if !text.as_bytes().contains(&b'\n') {
        out.push_str(text);
        return;
    }
    for_each_line(text, |sep, line| {
        if sep {
            out.push_str(between);
        }
        out.push_str(line);
    });
}

fn needs_http(url: &str) -> bool {
    let bytes = url.as_bytes();
    if let Some(&first) = bytes.first() {
        let mut offset = 0;
        while let Some(rel) = url[offset..].find("://") {
            let at = offset + rel;
            let after = at + 3;
            let extended = after < bytes.len()
                && !bytes[after].is_ascii()
                && url[after..].chars().next().is_some_and(extends_the_last);
            if !extended {
                let has_scheme = first.is_ascii_alphabetic()
                    && bytes[..at].iter().all(|&b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'));
                if has_scheme {
                    return false;
                }
                break;
            }
            offset = after;
        }
    }
    let is_prefix = |prefix: &[u8]| {
        bytes.get(..prefix.len()).is_some_and(|start| start.eq_ignore_ascii_case(prefix))
            && (prefix.len() >= bytes.len()
                || bytes[prefix.len()].is_ascii()
                || !url[prefix.len()..].chars().next().is_some_and(joins_the_last))
    };
    !(is_prefix(b"mailto:") || is_prefix(b"tel:"))
}

fn rich_html(text: &RichText<'_>, out: &mut Vec<u8>, pool: &mut Vec<String>) {
    match text {
        RichText::Empty | RichText::Image => {}
        RichText::Plain(string) => {
            if !string.as_bytes().contains(&b'\n') {
                put(out, string, Marks::Rich);
            } else {
                for_each_line(string, |br, line| {
                    if br {
                        out.extend_from_slice(b"<br>");
                    }
                    put(out, line, Marks::Rich);
                });
            }
        }
        RichText::Styled(style, inner) => {
            let (open, close) = style.tags();
            out.extend_from_slice(open);
            rich_html(inner, out, pool);
            out.extend_from_slice(close);
        }
        RichText::Url { text, url } => {
            if allowed(url) {
                link_prefixed(b"", url, text, out, pool);
            } else {
                rich_html(text, out, pool);
            }
        }
        RichText::AutoUrl(inner) => with_plain(inner, pool, |plain, pool| {
            if needs_http(plain) {
                link_prefixed(b"http://", plain, inner, out, pool);
            } else if allowed(plain) {
                link_prefixed(b"", plain, inner, out, pool);
            } else {
                rich_html(inner, out, pool);
            }
        }),
        RichText::Email { text, email } => link_prefixed(b"mailto:", email, text, out, pool),
        RichText::AutoEmail(inner) => with_plain(inner, pool, |plain, pool| {
            link_prefixed(b"mailto:", plain, inner, out, pool);
        }),
        RichText::Phone { text, phone } => link_prefixed(b"tel:", phone, text, out, pool),
        RichText::AutoPhone(inner) => with_plain(inner, pool, |plain, pool| {
            link_prefixed(b"tel:", plain, inner, out, pool);
        }),
        RichText::Concat(parts) => parts.iter().for_each(|part| rich_html(part, out, pool)),
        RichText::Formula(latex) => {
            out.extend_from_slice(b"<code>");
            put(out, latex, Marks::Rich);
            out.extend_from_slice(b"</code>");
        }
        RichText::CustomEmoji(alt) => put(out, alt, Marks::Rich),
    }
}

#[inline]
fn link_prefixed(prefix: &[u8], href: &str, inner: &RichText<'_>, out: &mut Vec<u8>, pool: &mut Vec<String>) {
    out.extend_from_slice(b"<a href=\"");
    out.extend_from_slice(prefix);
    put(out, href, Marks::Page);
    out.extend_from_slice(b"\">");
    rich_html(inner, out, pool);
    out.extend_from_slice(b"</a>");
}

pub fn plain_text(text: &RichText<'_>) -> String {
    let mut out = String::new();
    let mut pool = Vec::new();
    add_plain(text, &mut out, &mut pool);
    out
}

#[inline]
fn with_plain(text: &RichText<'_>, pool: &mut Vec<String>, f: impl FnOnce(&str, &mut Vec<String>)) {
    match text {
        RichText::Empty | RichText::Image => f("", pool),
        RichText::Plain(string) | RichText::Formula(string) | RichText::CustomEmoji(string) => f(string, pool),
        _ => {
            let mut plain = take_buf(pool);
            add_plain(text, &mut plain, pool);
            f(&plain, pool);
            pool.push(plain);
        }
    }
}

fn add_plain(text: &RichText<'_>, out: &mut String, pool: &mut Vec<String>) {
    match text {
        RichText::Empty | RichText::Image => {}
        RichText::Plain(string) | RichText::Formula(string) | RichText::CustomEmoji(string) => out.push_str(string),
        RichText::Styled(style @ (TextStyle::Subscript | TextStyle::Superscript), inner) => {
            with_plain(inner, pool, |plain, _| match shifted(plain, *style == TextStyle::Superscript) {
                Some(shifted) => out.push_str(&shifted),
                None => out.push_str(plain),
            });
        }
        RichText::Styled(_, inner)
        | RichText::Url { text: inner, .. }
        | RichText::AutoUrl(inner)
        | RichText::Email { text: inner, .. }
        | RichText::AutoEmail(inner)
        | RichText::Phone { text: inner, .. }
        | RichText::AutoPhone(inner) => add_plain(inner, out, pool),
        RichText::Concat(parts) => parts.iter().for_each(|part| add_plain(part, out, pool)),
    }
}

#[inline]
fn wrapped(out: &mut Vec<u8>, open: &[u8], text: &RichText<'_>, close: &[u8], pool: &mut Vec<String>) {
    out.extend_from_slice(open);
    rich_html(text, out, pool);
    out.extend_from_slice(close);
}

#[inline]
fn filled(out: &mut Vec<u8>, open: &[u8], text: &RichText<'_>, close: &[u8], pool: &mut Vec<String>) {
    let start = out.len();
    out.extend_from_slice(open);
    let inside = out.len();
    rich_html(text, out, pool);
    if out.len() == inside {
        out.truncate(start);
    } else {
        out.extend_from_slice(close);
    }
}

#[inline]
fn caption_html(caption: &Caption<'_>, out: &mut Vec<u8>, pool: &mut Vec<String>) {
    filled(out, b"<p class=\"details\">", &caption.text, b"</p>\n", pool);
    filled(out, b"<p class=\"details\">", &caption.credit, b"</p>\n", pool);
}

fn link_html(url: &str, title: Option<&str>, out: &mut Vec<u8>) {
    let text = title.filter(|title| !title.is_empty()).unwrap_or(url);
    let is_allowed = allowed(url);
    if is_allowed {
        out.extend_from_slice(b"<a href=\"");
        put(out, url, Marks::Page);
        out.extend_from_slice(b"\">");
    }
    put(out, text, Marks::Rich);
    if is_allowed {
        out.extend_from_slice(b"</a>");
    }
}

fn check_box(checked: Option<bool>) -> &'static [u8] {
    match checked {
        None => b"",
        Some(true) => b"&#9745; ",
        Some(false) => b"&#9744; ",
    }
}

fn blocks_html<'a>(
    blocks: &[Block<'a>],
    media: &mut dyn FnMut(&Block<'a>) -> String,
    out: &mut Vec<u8>,
    pool: &mut Vec<String>,
) {
    blocks.iter().for_each(|block| block_html(block, media, out, pool));
}

fn block_html<'a>(
    block: &Block<'a>,
    media: &mut dyn FnMut(&Block<'a>) -> String,
    out: &mut Vec<u8>,
    pool: &mut Vec<String>,
) {
    match block {
        Block::Title(text) => wrapped(out, b"<h1>", text, b"</h1>\n", pool),
        Block::Header(text) => wrapped(out, b"<h2>", text, b"</h2>\n", pool),
        Block::Subheader(text) => wrapped(out, b"<h3>", text, b"</h3>\n", pool),
        Block::Kicker(text) => wrapped(out, b"<h4>", text, b"</h4>\n", pool),
        Block::Heading(text, level) => {
            let (open, close) = HEADINGS[(*level).clamp(1, 6) as usize - 1];
            wrapped(out, open, text, close, pool);
        }
        Block::Paragraph(text) => filled(out, b"<p>", text, b"</p>\n", pool),
        Block::Note(text) => filled(out, b"<p class=\"details\">", text, b"</p>\n", pool),
        Block::Preformatted(text) => with_plain(text, pool, |plain, _| {
            out.extend_from_slice(b"<pre>");
            put(out, plain, Marks::Rich);
            out.extend_from_slice(b"</pre>\n");
        }),
        Block::Formula(latex) => {
            out.extend_from_slice(b"<pre>");
            put(out, latex, Marks::Rich);
            out.extend_from_slice(b"</pre>\n");
        }
        Block::Divider => out.extend_from_slice(b"<hr>\n"),
        Block::List { items, is_ordered } => {
            let (open, close) = if *is_ordered { (&b"<ol>\n"[..], &b"</ol>\n"[..]) } else { (&b"<ul>\n"[..], &b"</ul>\n"[..]) };
            out.extend_from_slice(open);
            for item in items {
                if matches!(item.body, ItemBody::Unknown) {
                    continue;
                }
                out.extend_from_slice(b"<li");
                if let Some(value) = item.number.filter(|_| *is_ordered).and_then(|n| n.parse::<i32>().ok()) {
                    out.extend_from_slice(b" value=\"");
                    push_i32(out, value);
                    out.push(b'"');
                }
                out.push(b'>');
                out.extend_from_slice(check_box(item.checked));
                match &item.body {
                    ItemBody::Text(text) => rich_html(text, out, pool),
                    ItemBody::Blocks(blocks) => blocks_html(blocks, media, out, pool),
                    ItemBody::Unknown => {}
                }
                out.extend_from_slice(b"</li>\n");
            }
            out.extend_from_slice(close);
        }
        Block::BlockQuote { blocks, caption } => {
            out.extend_from_slice(b"<blockquote>\n");
            blocks_html(blocks, media, out, pool);
            filled(out, b"<p class=\"details\">", caption, b"</p>\n", pool);
            out.extend_from_slice(b"</blockquote>\n");
        }
        Block::PullQuote { text, caption } => {
            out.extend_from_slice(b"<blockquote>\n");
            wrapped(out, b"<p>", text, b"</p>\n", pool);
            filled(out, b"<p class=\"details\">", caption, b"</p>\n", pool);
            out.extend_from_slice(b"</blockquote>\n");
        }
        Block::Table { title, rows } => {
            filled(out, b"<h4>", title, b"</h4>\n", pool);
            out.extend_from_slice(b"<table>\n");
            for row in rows {
                out.extend_from_slice(b"<tr>\n");
                for cell in row {
                    let (open, close) =
                        if cell.is_header { (&b"<th"[..], &b"</th>\n"[..]) } else { (&b"<td"[..], &b"</td>\n"[..]) };
                    out.extend_from_slice(open);
                    if cell.colspan > 1 {
                        out.extend_from_slice(b" colspan=\"");
                        push_i32(out, cell.colspan);
                        out.push(b'"');
                    }
                    if cell.rowspan > 1 {
                        out.extend_from_slice(b" rowspan=\"");
                        push_i32(out, cell.rowspan);
                        out.push(b'"');
                    }
                    out.push(b'>');
                    if let Some(text) = &cell.text {
                        rich_html(text, out, pool);
                    }
                    out.extend_from_slice(close);
                }
                out.extend_from_slice(b"</tr>\n");
            }
            out.extend_from_slice(b"</table>\n");
        }
        Block::Expandable { title, blocks, is_expanded } => {
            out.extend_from_slice(if *is_expanded { b"<details open>\n" } else { b"<details>\n" });
            wrapped(out, b"<summary>", title, b"</summary>\n", pool);
            blocks_html(blocks, media, out, pool);
            out.extend_from_slice(b"</details>\n");
        }
        Block::Cover(inner) => block_html(inner, media, out, pool),
        Block::Media(caption) => {
            let html = media(block);
            if !html.is_empty() {
                out.extend_from_slice(b"<div class=\"clearfix\">\n");
                out.extend_from_slice(html.as_bytes());
                out.extend_from_slice(b"</div>\n");
            }
            caption_html(caption, out, pool);
        }
        Block::Collage { items, caption } => {
            blocks_html(items, media, out, pool);
            caption_html(caption, out, pool);
        }
        Block::WebEmbed { url, caption } => {
            if let Some(url) = url {
                out.extend_from_slice(b"<p>");
                link_html(url, None, out);
                out.extend_from_slice(b"</p>\n");
            }
            caption_html(caption, out, pool);
        }
        Block::PostEmbed { url, author, blocks, caption } => {
            out.extend_from_slice(b"<blockquote>\n<p>");
            link_html(url, Some(author), out);
            out.extend_from_slice(b"</p>\n");
            blocks_html(blocks, media, out, pool);
            caption_html(caption, out, pool);
            out.extend_from_slice(b"</blockquote>\n");
        }
        Block::RelatedArticles { title, articles } => {
            filled(out, b"<h4>", title, b"</h4>\n", pool);
            out.extend_from_slice(b"<ul>\n");
            for article in articles {
                out.extend_from_slice(b"<li>");
                link_html(article.url, article.title, out);
                out.extend_from_slice(b"</li>\n");
            }
            out.extend_from_slice(b"</ul>\n");
        }
        Block::Other => {}
    }
}

#[inline]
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

fn blocks_text(blocks: &[Block<'_>], out: &mut String, pool: &mut Vec<String>) {
    let start = out.len();
    for block in blocks {
        line(out, start, |out| block_text(block, out, pool));
    }
}

#[inline]
fn caption_text(caption: &Caption<'_>, out: &mut String, pool: &mut Vec<String>) {
    let start = out.len();
    line(out, start, |out| add_plain(&caption.text, out, pool));
    line(out, start, |out| add_plain(&caption.credit, out, pool));
}

fn block_text(block: &Block<'_>, out: &mut String, pool: &mut Vec<String>) {
    let start = out.len();
    match block {
        Block::Title(text)
        | Block::Header(text)
        | Block::Subheader(text)
        | Block::Kicker(text)
        | Block::Heading(text, _)
        | Block::Paragraph(text)
        | Block::Note(text)
        | Block::Preformatted(text) => add_plain(text, out, pool),
        Block::Formula(latex) => out.push_str(latex),
        Block::List { items, is_ordered } => {
            for (index, item) in items.iter().enumerate() {
                let write_item = |body: &str, out: &mut String| {
                    if body.is_empty() {
                        return;
                    }
                    line(out, start, |out| {
                        if *is_ordered {
                            match item.number.filter(|number| !number.is_empty()) {
                                Some(number) => out.push_str(number),
                                None => push_usize(out, index + 1),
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
                        push_joined(out, body, "\n  ");
                    });
                };
                match &item.body {
                    ItemBody::Unknown => {}
                    ItemBody::Text(text) => with_plain(text, pool, |body, _| write_item(body, out)),
                    ItemBody::Blocks(blocks) => {
                        let mut body = take_buf(pool);
                        blocks_text(blocks, &mut body, pool);
                        write_item(&body, out);
                        pool.push(body);
                    }
                }
            }
        }
        Block::BlockQuote { blocks, caption } => {
            line(out, start, |out| blocks_text(blocks, out, pool));
            line(out, start, |out| add_plain(caption, out, pool));
        }
        Block::PullQuote { text, caption } => {
            line(out, start, |out| add_plain(text, out, pool));
            line(out, start, |out| add_plain(caption, out, pool));
        }
        Block::Table { title, rows } => {
            line(out, start, |out| add_plain(title, out, pool));
            for row in rows {
                line(out, start, |out| {
                    for (at, cell) in row.iter().enumerate() {
                        if at > 0 {
                            out.push('\t');
                        }
                        if let Some(text) = &cell.text {
                            with_plain(text, pool, |plain, _| push_joined(out, plain, " "));
                        }
                    }
                });
            }
        }
        Block::Expandable { title, blocks, .. } => {
            line(out, start, |out| add_plain(title, out, pool));
            line(out, start, |out| blocks_text(blocks, out, pool));
        }
        Block::Cover(inner) => block_text(inner, out, pool),
        Block::Media(caption) => caption_text(caption, out, pool),
        Block::Collage { items, caption } => {
            line(out, start, |out| blocks_text(items, out, pool));
            line(out, start, |out| caption_text(caption, out, pool));
        }
        Block::WebEmbed { url, caption } => {
            line(out, start, |out| out.push_str(url.unwrap_or_default()));
            line(out, start, |out| caption_text(caption, out, pool));
        }
        Block::PostEmbed { url, author, blocks, caption } => {
            line(out, start, |out| out.push_str(author));
            line(out, start, |out| out.push_str(url));
            line(out, start, |out| blocks_text(blocks, out, pool));
            line(out, start, |out| caption_text(caption, out, pool));
        }
        Block::RelatedArticles { title, articles } => {
            line(out, start, |out| add_plain(title, out, pool));
            for article in articles {
                line(out, start, |out| out.push_str(article.title.unwrap_or_default()));
                line(out, start, |out| out.push_str(article.url));
            }
        }
        Block::Divider | Block::Other => {}
    }
}
