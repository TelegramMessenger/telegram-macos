#![forbid(unsafe_code)]

use std::{borrow::Cow, collections::HashSet};
mod delimiter;
mod wire;
use telegram_characters::{canonical, cluster_end, is_number, is_same};
pub use wire::{encode, encode_feed};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    InvalidUtf8,
    InvalidMarkup,
    InvalidEntity,
    OutputTooLarge,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Item<'a> {
    pub enclosures: Vec<Enclosure<'a>>,
    pub notes: String,
    pub minimum_system: String,
}

pub type Enclosure<'a> = Vec<(&'a str, Cow<'a, str>)>;

pub fn parse(input: &[u8]) -> Result<Vec<Item<'_>>, Error> {
    let mut output = Raw::default();
    read(input, &mut output)?;
    Ok(output.items)
}

trait Output<'a> {
    fn want(_: &str) -> bool {
        true
    }

    fn enclosure(&mut self, enclosure: Enclosure<'a>) -> Result<(), Error>;

    fn item(&mut self, notes: &mut String, minimum_system: &mut String) -> Result<(), Error>;
}

#[derive(Default)]
struct Raw<'a> {
    enclosures: Vec<Enclosure<'a>>,
    items: Vec<Item<'a>>,
}

impl<'a> Output<'a> for Raw<'a> {
    fn enclosure(&mut self, enclosure: Enclosure<'a>) -> Result<(), Error> {
        self.enclosures.push(enclosure);
        Ok(())
    }

    fn item(&mut self, notes: &mut String, minimum_system: &mut String) -> Result<(), Error> {
        if !self.enclosures.is_empty() {
            self.items.push(Item {
                enclosures: std::mem::take(&mut self.enclosures),
                notes: std::mem::take(notes),
                minimum_system: std::mem::take(minimum_system),
            });
        }
        Ok(())
    }
}

fn read<'a, O: Output<'a>>(input: &'a [u8], output: &mut O) -> Result<(), Error> {
    let feed = std::str::from_utf8(input).map_err(|_| Error::InvalidUtf8)?;
    Reader {
        rest: feed.strip_prefix('\u{feff}').unwrap_or(feed),
        path: Vec::new(),
        text: String::new(),
        notes: String::new(),
        minimum_system: String::new(),
        output,
    }
    .read()
}

struct Reader<'a, 'o, O> {
    rest: &'a str,
    path: Vec<&'a str>,
    text: String,
    notes: String,
    minimum_system: String,
    output: &'o mut O,
}

impl<'a, O: Output<'a>> Reader<'a, '_, O> {
    fn read(mut self) -> Result<(), Error> {
        while let Some(start) = delimiter::character(self.rest, '<') {
            let content = plain(&self.rest[..start])?;
            if self.collecting_text() {
                self.text.push_str(&content);
            }
            self.rest = &self.rest[start + 1..];
            self.read_markup()?;
        }
        if !self.path.is_empty() || !drop_whitespace(self.rest).is_empty() {
            return Err(Error::InvalidMarkup);
        }
        Ok(())
    }

    fn collecting_text(&self) -> bool {
        matches!(
            self.path.as_slice(),
            [
                "rss",
                "channel",
                "item",
                "description" | "sparkle:minimumSystemVersion",
                ..
            ]
        )
    }

    fn take(&mut self, end: &str) -> Result<&'a str, Error> {
        let at = delimiter::find(self.rest, end, false).ok_or(Error::InvalidMarkup)?;
        let content = &self.rest[..at];
        self.rest = &self.rest[at + end.len()..];
        Ok(content)
    }

    fn skip(&mut self, marker: &str) -> bool {
        if let Some(after) = self.rest.strip_prefix(marker)
            && !delimiter::joins_previous(after)
        {
            self.rest = after;
            return true;
        }
        false
    }

    fn read_markup(&mut self) -> Result<(), Error> {
        if self.skip("?") {
            self.take("?>")?;
        } else if self.skip("!--") {
            self.take("-->")?;
        } else if self.skip("![CDATA[") {
            let block = self.take("]]>")?;
            if self.collecting_text() {
                self.text.push_str(block);
            }
        } else if self.skip("/") {
            let name = trim(self.take(">")?);
            if !self.path.last().is_some_and(|open| is_same(open, name)) {
                return Err(Error::InvalidMarkup);
            }
            self.close()?;
        } else {
            self.read_element()?;
        }
        Ok(())
    }

    fn read_element(&mut self) -> Result<(), Error> {
        let name = self.read_name()?;
        let keep = self.path == ["rss", "channel", "item"] && name == "enclosure";
        let mut attributes = Vec::new();
        let mut keys = HashSet::new();
        loop {
            self.rest = drop_whitespace(self.rest);
            if self.skip(">") {
                self.open(name, keep.then_some(attributes))?;
                return Ok(());
            }
            if self.skip("/>") {
                self.open(name, keep.then_some(attributes))?;
                self.close()?;
                return Ok(());
            }
            let key = self.read_name()?;
            if !self.skip("=") {
                return Err(Error::InvalidMarkup);
            }
            let quote = if self.skip("\"") {
                "\""
            } else if self.skip("'") {
                "'"
            } else {
                return Err(Error::InvalidMarkup);
            };
            let value = plain(self.take(quote)?)?;
            if !keys.insert(canonical(key)) {
                return Err(Error::InvalidMarkup);
            }
            if keep && O::want(key) {
                attributes.push((key, value));
            }
        }
    }

    fn read_name(&mut self) -> Result<&'a str, Error> {
        let mut end = 0;
        while let Some(first) = self.rest[end..].chars().next() {
            let next = cluster_end(self.rest, end);
            if !first.is_alphabetic()
                && !is_number(first)
                && !matches!(&self.rest[end..next], ":" | "_" | "-" | ".")
            {
                break;
            }
            end = next;
        }
        if end == 0 {
            return Err(Error::InvalidMarkup);
        }
        let name = &self.rest[..end];
        self.rest = &self.rest[end..];
        Ok(name)
    }

    fn open(&mut self, name: &'a str, enclosure: Option<Enclosure<'a>>) -> Result<(), Error> {
        if !matches!(
            self.path.as_slice(),
            ["rss", "channel", "item", "description", ..]
        ) {
            self.text.clear();
        }
        self.path.push(name);
        if self.path == ["rss", "channel", "item"] {
            self.notes.clear();
            self.minimum_system.clear();
        }
        if let Some(enclosure) = enclosure {
            self.output.enclosure(enclosure)?;
        }
        Ok(())
    }

    fn close(&mut self) -> Result<(), Error> {
        match self.path.as_slice() {
            ["rss", "channel", "item", "description"] => self.notes.clone_from(&self.text),
            ["rss", "channel", "item", "sparkle:minimumSystemVersion"] => {
                self.minimum_system.clear();
                self.minimum_system.push_str(trim(&self.text));
            }
            ["rss", "channel", "item"] => self
                .output
                .item(&mut self.notes, &mut self.minimum_system)?,
            _ => {}
        }
        self.path.pop();
        Ok(())
    }
}

fn drop_whitespace(text: &str) -> &str {
    let mut start = 0;
    while text[start..]
        .chars()
        .next()
        .is_some_and(char::is_whitespace)
    {
        start = cluster_end(text, start);
    }
    &text[start..]
}

fn trim(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

fn plain(text: &str) -> Result<Cow<'_, str>, Error> {
    let Some(mut start) = delimiter::character(text, '&') else {
        return Ok(Cow::Borrowed(text));
    };
    let mut result = String::new();
    let mut rest = text;
    loop {
        result.push_str(&rest[..start]);
        rest = &rest[start + 1..];
        let end = delimiter::character(rest, ';').ok_or(Error::InvalidEntity)?;
        result.push(match &rest[..end] {
            "lt" => '<',
            "gt" => '>',
            "amp" => '&',
            "quot" => '"',
            "apos" => '\'',
            name => {
                let (number, radix) = if let Some(number) = name.strip_prefix("#x") {
                    (number, 16)
                } else if let Some(number) = name.strip_prefix('#') {
                    (number, 10)
                } else {
                    return Err(Error::InvalidEntity);
                };
                if delimiter::joins_previous(number) {
                    return Err(Error::InvalidEntity);
                }
                let value = if let Some(zero) = number.strip_prefix('-') {
                    (!zero.is_empty() && zero.bytes().all(|byte| byte == b'0')).then_some(0)
                } else {
                    u32::from_str_radix(number, radix).ok()
                };
                value.and_then(char::from_u32).ok_or(Error::InvalidEntity)?
            }
        });
        rest = &rest[end + 1..];
        let Some(next) = delimiter::character(rest, '&') else {
            break;
        };
        start = next;
    }
    result.push_str(rest);
    Ok(Cow::Owned(result))
}
