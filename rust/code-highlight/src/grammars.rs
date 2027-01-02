use std::collections::HashMap;
use std::ops::Range;

use crate::corrections::{OWN_COMMENTS, corrected};
use crate::kind::TokenKind;

const EMBEDDED: u32 = 0;
const EMBEDDED_NAME: u32 = 1;
const SCRIPT: u32 = 2;
const SPREAD: u32 = 3;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Role {
    Plain,
    Embedded,
    EmbeddedName,
    Script,
}

pub(crate) struct Pattern<'a> {
    pub(crate) source: &'a [u8],
    pub(crate) ignores_case: bool,
    pub(crate) multiline: bool,
    pub(crate) keeps_lead: bool,
    pub(crate) greedy: bool,
    pub(crate) kind: Option<TokenKind>,
    pub(crate) inside: Option<usize>,
}

#[derive(Clone, Copy)]
pub(crate) struct Rule {
    pub(crate) name: u32,
    pub(crate) number: u32,
    pub(crate) pattern: u32,
    pub(crate) kind: Option<TokenKind>,
}

impl Rule {
    pub(crate) fn role(&self) -> Role {
        match self.name {
            EMBEDDED => Role::Embedded,
            EMBEDDED_NAME => Role::EmbeddedName,
            SCRIPT | SPREAD => Role::Script,
            _ => Role::Plain,
        }
    }
}

struct Place {
    source: Range<usize>,
    flags: Range<usize>,
    name: Range<usize>,
    inside: Option<usize>,
}

struct Grammar {
    start: usize,
    rules: Option<Range<usize>>,
}

pub(crate) struct Grammars {
    bytes: Vec<u8>,
    patterns: Vec<Place>,
    grammars: Vec<Grammar>,
    languages: Vec<(Range<usize>, usize)>,
    rules: Vec<Rule>,
    names: HashMap<Box<[u8]>, u32>,
    own_comments: Vec<(usize, u32)>,
}

struct Reader<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> Option<usize> {
        let byte = *self.bytes.get(self.position)?;
        self.position += 1;
        Some(usize::from(byte))
    }

    fn word(&mut self) -> Option<usize> {
        Some(self.byte()? | self.byte()? << 8)
    }

    fn text(&mut self) -> Option<Range<usize>> {
        let mut count = self.byte()?;
        if count >= 254 {
            count = self.word()? | self.byte()? << 16;
        }
        if count > self.bytes.len() - self.position {
            return None;
        }
        self.position += count;
        Some(self.position - count..self.position)
    }
}

fn place(item: Range<usize>, bytes: &[u8]) -> Option<Place> {
    let text = &bytes[item.clone()];
    let start = text.iter().position(|&byte| byte == b'/')?;
    let end = text.iter().rposition(|&byte| byte == b'/').filter(|&end| end > start)?;
    let mut options = text[end + 1..].split(|&byte| byte == b',');
    let (flags, name, inside) = (options.next()?, options.next()?, options.next()?);
    if options.next().is_some() {
        return None;
    }
    let inside = match inside {
        [] => None,
        inside => Some(usize::try_from(str::from_utf8(inside).ok()?.parse::<i64>().ok()?).ok()?),
    };
    let flags = item.start + end + 1..item.start + end + 1 + flags.len();
    let name = flags.end + 1..flags.end + 1 + name.len();
    Some(Place { source: item.start + start + 1..item.start + end, flags, name, inside })
}

impl Grammars {
    pub(crate) fn new(mut bytes: Vec<u8>) -> Option<Self> {
        let mut reader = Reader { bytes: &bytes, position: 0 };
        let count = reader.word()?;
        let mut patterns = Vec::with_capacity(count);
        for _ in 0..count {
            patterns.push(place(reader.text()?, &bytes)?);
        }
        let mut grammars = Vec::new();
        for _ in 0..reader.word()? {
            grammars.push(Grammar { start: reader.position, rules: None });
            for _ in 0..reader.byte()? {
                reader.text()?;
                for _ in 0..reader.byte()? {
                    if reader.word()? >= count {
                        return None;
                    }
                }
            }
        }
        let mut languages = Vec::new();
        for _ in 0..reader.word()? {
            let name = reader.text()?;
            reader.text()?;
            languages.push((name, reader.word().filter(|&grammar| grammar < grammars.len())?));
        }
        if patterns.iter().any(|place| place.inside.is_some_and(|inside| inside >= grammars.len())) {
            return None;
        }
        let names = [(b"embedded-language".as_slice(), EMBEDDED), (b"embedded-language-name", EMBEDDED_NAME), (b"script", SCRIPT), (b"spread", SPREAD)];
        let names = names.map(|(name, index)| (name.into(), index)).into();
        for place in &mut patterns {
            if let Some(source) = corrected(&bytes[place.source.clone()]) {
                place.source = bytes.len()..bytes.len() + source.len();
                bytes.extend(source);
            }
        }
        let mut own_comments = Vec::new();
        for (language, comment) in OWN_COMMENTS {
            if let Some(&(_, grammar)) = languages.iter().find(|(name, _)| bytes[name.clone()] == *language) {
                let (source, flags) = (bytes.len(), bytes.len() + comment.len());
                bytes.extend(comment);
                bytes.push(b'l');
                own_comments.push((grammar, patterns.len() as u32));
                patterns.push(Place { source: source..flags, flags: flags..bytes.len(), name: 0..0, inside: None });
            }
        }
        Some(Self { bytes, patterns, grammars, languages, rules: Vec::new(), names, own_comments })
    }

    pub(crate) fn count(&self) -> usize {
        self.grammars.len()
    }

    pub(crate) fn pattern_count(&self) -> usize {
        self.patterns.len()
    }

    pub(crate) fn language(&self, name: &[u8]) -> Option<usize> {
        self.languages.iter().find(|(place, _)| self.bytes[place.clone()] == *name).map(|&(_, grammar)| grammar)
    }

    pub(crate) fn pattern(&self, index: usize) -> Pattern<'_> {
        let place = &self.patterns[index];
        let flags = &self.bytes[place.flags.clone()];
        Pattern {
            source: &self.bytes[place.source.clone()],
            ignores_case: flags.contains(&b'i'),
            multiline: flags.contains(&b'm'),
            keeps_lead: flags.contains(&b'l'),
            greedy: flags.contains(&b'y'),
            kind: alias_kind(&self.bytes[place.name.clone()]),
            inside: place.inside,
        }
    }

    pub(crate) fn rule(&self, index: usize) -> Rule {
        self.rules[index]
    }

    pub(crate) fn rules(&mut self, grammar: usize) -> Option<Range<usize>> {
        if let Some(rules) = &self.grammars[grammar].rules {
            return Some(rules.clone());
        }
        let first = self.rules.len();
        let mut reader = Reader { bytes: &self.bytes, position: self.grammars[grammar].start };
        for _ in 0..reader.byte()? {
            let text = &self.bytes[reader.text()?];
            let next = self.names.len() as u32;
            let name = *self.names.entry(text.into()).or_insert(next);
            let kind = TokenKind::named(text).or((text == b"asp-comment").then_some(TokenKind::Comment));
            let own = self.own_comments.iter().find(|&&(owner, _)| owner == grammar && text == b"comment").map(|&(_, pattern)| pattern);
            for number in 0..reader.byte()? as u32 {
                self.rules.push(Rule { name, number, pattern: reader.word()? as u32, kind });
                if let Some(pattern) = own {
                    self.rules.last_mut()?.pattern = pattern;
                }
            }
        }
        let rules = first..self.rules.len();
        self.grammars[grammar].rules = Some(rules.clone());
        Some(rules)
    }
}

fn alias_kind(alias: &[u8]) -> Option<TokenKind> {
    TokenKind::named(alias).or(match alias {
        b"code" | b"info" | b"debug" => Some(TokenKind::Keyword),
        b"error" | b"warning" => Some(TokenKind::Important),
        b"trace" => Some(TokenKind::Comment),
        b"arrow" => Some(TokenKind::Operator),
        b"marco" => Some(TokenKind::Property),
        _ => None,
    })
}
