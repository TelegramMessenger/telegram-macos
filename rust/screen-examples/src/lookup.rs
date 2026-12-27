use std::collections::{BTreeMap, HashSet};

pub struct File<'a> {
    pub screens: &'a [&'a str],
    pub line_lengths: &'a [usize],
    pub uses: &'a [KeyUses<'a>],
}

pub struct KeyUses<'a> {
    pub key: &'a str,
    pub shown: &'a [&'a [i64]],
    pub more: &'a [i64],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Example<'a> {
    pub screen: &'a str,
    pub file: usize,
    pub line_index: usize,
    pub line: i64,
    pub uses: i64,
    pub key: &'a str,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Found<'a> {
    pub keys: Vec<&'a str>,
    pub examples: Vec<Example<'a>>,
    pub other_screens: Vec<&'a str>,
    pub screen_count: usize,
    pub suggestions: Vec<&'a str>,
}

#[derive(Default)]
struct Entry<'a> {
    examples: Vec<(usize, Example<'a>)>,
    others: Vec<&'a str>,
}

impl Entry<'_> {
    fn count(&self) -> usize {
        self.examples.len() + self.others.len()
    }
}

pub struct Index<'a> {
    keys: BTreeMap<&'a str, Entry<'a>>,
    lowered: Vec<(String, &'a str)>,
}

fn is_plain(text: &str) -> bool {
    text.is_ascii() && !text.contains(['\r', '\0'])
}

fn is_space(c: char) -> bool {
    c == ' ' || c == '\t'
}

fn is_space_or_newline(c: char) -> bool {
    is_space(c) || matches!(c, '\n' | '\x0b' | '\x0c' | '\r')
}

fn starts_uppercase(text: &str) -> bool {
    text.starts_with(|c: char| c.is_ascii_uppercase())
}

impl<'a> Index<'a> {
    pub fn new(files: &[File<'a>]) -> Option<Self> {
        let mut keys: BTreeMap<&str, Entry> = BTreeMap::new();
        for (file, content) in files.iter().enumerate() {
            let screen = |index: i64| content.screens.get(usize::try_from(index).ok()?).copied();
            if !content.screens.iter().all(|name| is_plain(name)) {
                return None;
            }
            for uses in content.uses {
                if !is_plain(uses.key) {
                    return None;
                }
                for item in uses.shown {
                    let &[screen_index, line, line_index, count] = *item else {
                        continue;
                    };
                    let line_index = usize::try_from(line_index).ok();
                    let line_index = line_index.filter(|index| *index < content.line_lengths.len());
                    let (Some(screen), Some(line_index)) = (screen(screen_index), line_index)
                    else {
                        continue;
                    };
                    let example = Example {
                        screen,
                        file,
                        line_index,
                        line,
                        uses: count,
                        key: uses.key,
                    };
                    let length = content.line_lengths[line_index];
                    keys.entry(uses.key)
                        .or_default()
                        .examples
                        .push((length, example));
                }
                for name in uses.more.iter().filter_map(|index| screen(*index)) {
                    keys.entry(uses.key).or_default().others.push(name);
                }
            }
        }
        let lowered = keys
            .keys()
            .map(|key| (key.to_ascii_lowercase(), *key))
            .collect();
        Some(Self { keys, lowered })
    }

    pub fn is_empty(&self) -> bool {
        self.lowered.is_empty()
    }

    pub fn screens(&self, key: &str) -> Vec<&'a str> {
        let Some(entry) = self.keys.get(key) else {
            return Vec::new();
        };
        entry
            .examples
            .iter()
            .map(|(_, example)| example.screen)
            .chain(entry.others.iter().copied())
            .collect()
    }

    fn count(&self, key: &str) -> usize {
        self.keys.get(key).map_or(0, Entry::count)
    }

    pub fn keys_for(&self, query: &str) -> Option<(Vec<&'a str>, Vec<&'a str>)> {
        if !is_plain(query) {
            return None;
        }
        let (symbol, literal) = parse(query);
        if symbol.is_empty() {
            return Some(Default::default());
        }
        let exact = |name: &str| self.keys.get_key_value(name).map(|(key, _)| *key);
        let mut keys: Vec<&str> = exact(&symbol).into_iter().collect();
        if !symbol.starts_with('.') && !symbol.starts_with("on ") {
            if symbol.contains('.') {
                if self.count(&symbol) == 0 {
                    let prefix = format!("{symbol}.");
                    keys = self
                        .keys
                        .keys()
                        .filter(|key| key.starts_with(&prefix))
                        .copied()
                        .collect();
                }
            } else if !starts_uppercase(&symbol) {
                let (head, tail) = symbol.split_at(1);
                let capital = head.to_ascii_uppercase() + tail;
                let names = [format!(".{symbol}"), capital, format!("on {symbol}")];
                keys = names.iter().filter_map(|name| exact(name)).collect();
            }
        }
        if let Some(needle) = literal.map(|literal| literal.to_ascii_lowercase()) {
            let mut matched = Vec::new();
            for key in keys {
                let prefix = key.to_ascii_lowercase() + ":";
                let under = self.lowered.iter().filter(|(lower, _)| {
                    lower
                        .strip_prefix(&prefix)
                        .is_some_and(|rest| rest.contains(&needle))
                });
                matched.extend(under.map(|(_, key)| *key));
            }
            keys = matched;
        }
        let suggestions = if keys.is_empty() {
            self.suggestions(&symbol)
        } else {
            Vec::new()
        };
        Some((keys, suggestions))
    }

    fn suggestions(&self, symbol: &str) -> Vec<&'a str> {
        let bare = symbol.trim_matches('.').to_ascii_lowercase();
        if bare.len() < 3 {
            return Vec::new();
        }
        let words: Vec<String> = words(symbol)
            .into_iter()
            .filter(|word| word.len() >= 3)
            .collect();
        let wanted = shape(symbol);
        let mut scored = Vec::new();
        for (lower, key) in self.lowered.iter().filter(|(_, key)| !key.contains(':')) {
            let found = words
                .iter()
                .filter(|word| lower.contains(word.as_str()))
                .count();
            let score = found + if lower.contains(&bare) { 4 } else { 0 };
            if score > 0 {
                let score = score + usize::from(shape(key) == wanted);
                scored.push((score * 1000 + self.count(key).min(999), *key));
            }
        }
        scored.sort_by(|(a, left), (b, right)| b.cmp(a).then(left.cmp(right)));
        scored.into_iter().take(8).map(|(_, key)| key).collect()
    }

    pub fn search(&self, query: &str, limit: usize, others: usize) -> Option<Found<'a>> {
        let (keys, suggestions) = self.keys_for(query)?;
        let mut seen = HashSet::new();
        let entries = keys.iter().filter_map(|key| self.keys.get(key));
        let mut unique: Vec<_> = entries
            .flat_map(|entry| &entry.examples)
            .filter(|(_, example)| seen.insert(example.screen))
            .collect();
        unique.sort_by(|(a, left), (b, right)| a.cmp(b).then(left.screen.cmp(right.screen)));
        let examples: Vec<Example> = unique
            .into_iter()
            .take(limit)
            .map(|(_, example)| *example)
            .collect();
        let shown: HashSet<&str> = examples.iter().map(|example| example.screen).collect();
        let mut matched = HashSet::new();
        let other_screens = keys
            .iter()
            .flat_map(|key| self.screens(key))
            .filter(|screen| matched.insert(*screen) && !shown.contains(screen))
            .collect::<Vec<_>>();
        let other_screens = other_screens.into_iter().take(others).collect();
        Some(Found {
            keys,
            examples,
            other_screens,
            screen_count: matched.len(),
            suggestions,
        })
    }
}

fn words(symbol: &str) -> Vec<String> {
    let mut spaced = String::with_capacity(symbol.len() * 2);
    let mut previous = None;
    for c in symbol.chars() {
        if c.is_ascii_uppercase() && previous.is_some_and(|p: char| !p.is_ascii_uppercase()) {
            spaced.push(' ');
        }
        spaced.push(c);
        previous = Some(c);
    }
    let parts = spaced
        .split([' ', '.', '_'])
        .filter(|part| !part.is_empty());
    parts.map(str::to_ascii_lowercase).collect()
}

fn shape(key: &str) -> u8 {
    match key {
        _ if key.starts_with('.') => 0,
        _ if key.starts_with("on ") => 1,
        _ if starts_uppercase(key) => 2,
        _ => 3,
    }
}

fn parse(raw: &str) -> (String, Option<&str>) {
    let mut text = raw.trim_matches(is_space_or_newline).trim_matches('`');
    let mut literal = None;
    if let Some((head, rest)) = text.split_once('(') {
        if let Some(body) = rest.trim_matches(is_space).strip_prefix('"') {
            let body = body.split('"').next().unwrap_or_default();
            literal = (!body.is_empty()).then_some(body);
        }
        text = head;
    }
    let text = text.trim_matches([' ', '{', '}', '(', ')']);
    if let Some(rest) = text.strip_prefix("on ") {
        return (format!("on {}", rest.trim_matches(is_space)), literal);
    }
    let is_modifier = literal.is_some()
        && !text.contains('.')
        && text.starts_with(|c: char| c.is_ascii_lowercase());
    (
        if is_modifier {
            format!(".{text}")
        } else {
            text.to_string()
        },
        literal,
    )
}
