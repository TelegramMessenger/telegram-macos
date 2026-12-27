#![forbid(unsafe_code)]

use std::io::{BufRead, Write};
use std::str::SplitWhitespace;
use telegram_export_text::{
    Article, Block, Caption, Cell, ItemBody, ListItem, RichText, TextStyle, instant_page_html, instant_page_text,
};

struct Words<'a>(SplitWhitespace<'a>);

impl<'a> Words<'a> {
    fn word(&mut self) -> &'a str {
        self.0.next().unwrap()
    }

    fn number(&mut self) -> i32 {
        self.word().parse().unwrap()
    }

    fn text(&mut self) -> &'static str {
        let hex = &self.word()[1..];
        let bytes = (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect();
        Box::leak(String::from_utf8(bytes).unwrap().into_boxed_str())
    }

    fn optional(&mut self) -> Option<&'static str> {
        if self.word() == "-" { None } else { Some(self.text()) }
    }

    fn many<T>(&mut self, mut one: impl FnMut(&mut Self) -> T) -> Vec<T> {
        (0..self.number()).map(|_| one(self)).collect()
    }

    fn rich(&mut self) -> RichText<'static> {
        use TextStyle::*;
        let styles = [Bold, Italic, Underline, Strikethrough, Fixed, Subscript, Superscript, Marked, Spoiler];
        match self.word() {
            "p" => RichText::Plain(self.text()),
            "s" => {
                let style = styles[self.number() as usize];
                RichText::Styled(style, Box::new(self.rich()))
            }
            "w" => {
                self.number();
                RichText::Styled(Unmarked, Box::new(self.rich()))
            }
            "u" => {
                let text = Box::new(self.rich());
                RichText::Url { text, url: self.text() }
            }
            "au" => RichText::AutoUrl(Box::new(self.rich())),
            "m" => {
                let text = Box::new(self.rich());
                RichText::Email { text, email: self.text() }
            }
            "am" => RichText::AutoEmail(Box::new(self.rich())),
            "h" => {
                let text = Box::new(self.rich());
                RichText::Phone { text, phone: self.text() }
            }
            "ah" => RichText::AutoPhone(Box::new(self.rich())),
            "c" => RichText::Concat(self.many(Self::rich)),
            "f" => RichText::Formula(self.text()),
            "ce" => RichText::CustomEmoji(self.text()),
            "i" => RichText::Image,
            _ => RichText::Empty,
        }
    }

    fn caption(&mut self) -> Caption<'static> {
        Caption { text: self.rich(), credit: self.rich() }
    }

    fn item(&mut self) -> ListItem<'static> {
        let kind = self.word();
        if kind == "unknown" {
            return ListItem { body: ItemBody::Unknown, number: None, checked: None };
        }
        let number = self.optional();
        let checked = match self.word() {
            "-" => None,
            word => Some(word == "1"),
        };
        let body = if kind == "text" { ItemBody::Text(self.rich()) } else { ItemBody::Blocks(self.many(Self::block)) };
        ListItem { body, number, checked }
    }

    fn cell(&mut self) -> Cell<'static> {
        let is_header = self.word() == "1";
        let (colspan, rowspan) = (self.number(), self.number());
        let text = (self.word() == "1").then(|| self.rich());
        Cell { text, is_header, colspan, rowspan }
    }

    fn block(&mut self) -> Block<'static> {
        match self.word() {
            "title" => Block::Title(self.rich()),
            "header" => Block::Header(self.rich()),
            "sub" => {
                self.number();
                Block::Subheader(self.rich())
            }
            "kicker" => Block::Kicker(self.rich()),
            "heading" => {
                let level = self.number();
                Block::Heading(self.rich(), level)
            }
            "paragraph" => Block::Paragraph(self.rich()),
            "note" => {
                self.number();
                Block::Note(self.rich())
            }
            "pre" => Block::Preformatted(self.rich()),
            "formula" => Block::Formula(self.text()),
            "divider" => Block::Divider,
            "list" => {
                let is_ordered = self.word() == "1";
                Block::List { items: self.many(Self::item), is_ordered }
            }
            "quote" => {
                let caption = self.rich();
                Block::BlockQuote { caption, blocks: self.many(Self::block) }
            }
            "pull" => Block::PullQuote { text: self.rich(), caption: self.rich() },
            "table" => {
                let title = self.rich();
                Block::Table { title, rows: self.many(|words| words.many(Self::cell)) }
            }
            "expand" => {
                let is_expanded = self.word() == "1";
                let title = self.rich();
                Block::Expandable { title, blocks: self.many(Self::block), is_expanded }
            }
            "cover" => Block::Cover(Box::new(self.block())),
            "media" => {
                self.number();
                Block::Media(self.caption())
            }
            "collage" => {
                self.number();
                let caption = self.caption();
                Block::Collage { caption, items: self.many(Self::block) }
            }
            "web" => {
                let url = self.optional();
                Block::WebEmbed { url, caption: self.caption() }
            }
            "post" => {
                let (url, author) = (self.text(), self.text());
                let caption = self.caption();
                Block::PostEmbed { url, author, caption, blocks: self.many(Self::block) }
            }
            "related" => {
                let title = self.rich();
                let articles = self.many(|words| Article { url: words.text(), title: words.optional() });
                Block::RelatedArticles { title, articles }
            }
            _ => Block::Other,
        }
    }
}

fn hex(text: &str) -> String {
    text.bytes().map(|byte| format!("{byte:02x}")).collect()
}

pub fn answer(line: &str) -> String {
    let mut words = Words(line.split_whitespace());
    let is_complete = words.word() == "1";
    let replies = words.many(Words::text);
    let blocks = words.many(Words::block);
    let mut calls = 0;
    let html = instant_page_html(&blocks, is_complete, |_| {
        calls += 1;
        replies.get(calls - 1).map_or_else(String::new, |reply| (*reply).to_owned())
    });
    format!("{calls} .{} .{}", hex(&html), hex(&instant_page_text(&blocks)))
}

fn time() {
    let pages: Vec<_> = std::io::stdin()
        .lock()
        .lines()
        .map(|line| {
            let line = line.unwrap();
            let mut words = Words(line.split_whitespace());
            words.word();
            words.many(Words::text);
            words.many(Words::block)
        })
        .collect();
    let mut total = 0;
    let mut times: Vec<f64> = (0..15)
        .map(|_| {
            let start = std::time::Instant::now();
            for blocks in &pages {
                total += instant_page_html(blocks, true, |_| String::new()).len() + instant_page_text(blocks).len();
            }
            start.elapsed().as_secs_f64() * 1e6 / pages.len() as f64
        })
        .collect();
    times.sort_by(f64::total_cmp);
    println!("rust {} us per page, {} bytes", times[7], total / 15);
}

fn main() {
    if std::env::var_os("PAGES_TIME").is_some() {
        return time();
    }
    let mut out = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", answer(&line.unwrap())).unwrap();
    }
}
