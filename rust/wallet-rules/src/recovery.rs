use crate::{Refusal, lower, trim};
use std::collections::BTreeSet;
use std::ops::Range;
use telegram_characters::{cluster_end, is_same};

const QUOTES: &str = "\"'“”‘’«»";

fn first(text: &str) -> (&str, &str) {
    text.split_at(cluster_end(text, 0))
}

fn strip(mut text: &str) -> &str {
    while !text.is_empty() {
        let (head, rest) = first(text);
        if !matches!(head, "•" | "-" | "–" | "—" | "*") && !(head.chars().count() == 1 && QUOTES.contains(head)) {
            break;
        }
        text = rest;
    }
    text.trim_matches(|c| QUOTES.contains(c))
}

fn numbered(text: &str) -> Result<Option<(i64, &str)>, Refusal> {
    let (head, rest) = first(text);
    let (closing, start) = match head {
        "(" => (Some(")"), rest),
        "[" => (Some("]"), rest),
        _ => (None, text),
    };
    let mut suffix = start;
    while suffix.as_bytes().first().is_some_and(u8::is_ascii_digit) {
        let (digit, rest) = first(suffix);
        if digit.len() != 1 {
            return Err(Refusal::CharacterBoundary);
        }
        suffix = rest;
    }
    if suffix.len() == start.len() {
        return Ok(None);
    }
    let (mark, tail) = first(suffix);
    let valid = match closing {
        Some(end) => mark == end,
        None => matches!(mark, "" | "." | ")" | ":"),
    };
    Ok(valid.then(|| (start[..start.len() - suffix.len()].parse().unwrap_or(0), strip(tail))))
}

pub fn words(text: &str) -> Result<Vec<String>, Refusal> {
    let mut start = 0;
    let mut pos = 0;
    let mut pending = None;
    let mut extra = false;
    let mut numbers = Vec::new();
    let mut words = Vec::new();
    while start < text.len() {
        let mut end = pos;
        while pos < text.len() {
            pos = cluster_end(text, end);
            let character = &text[end..pos];
            if matches!(character, "," | ";") || character.starts_with(char::is_whitespace) {
                break;
            }
            end = pos;
        }
        let mut token = strip(&text[start..end]);
        start = pos;
        if let Some((number, tail)) = numbered(token)? {
            extra |= pending.replace(number).is_some();
            token = tail;
        }
        if !token.is_empty() {
            numbers.push(pending.take().unwrap_or(0));
            words.push(lower(token));
        }
    }
    if matches!(words.len(), 12 | 24) && !extra && pending.is_none() {
        let mut seen = [false; 24];
        for &number in &numbers {
            if number <= 0 || number > words.len() as i64 || std::mem::replace(&mut seen[number as usize - 1], true) {
                return Ok(words);
            }
        }
        for index in 0..words.len() {
            while numbers[index] != index as i64 + 1 {
                let target = numbers[index] as usize - 1;
                words.swap(index, target);
                numbers.swap(index, target);
            }
        }
    }
    Ok(words)
}

pub fn normalize(word: &str) -> String {
    lower(trim(word))
}

#[derive(Debug, PartialEq, Eq)]
pub enum Paste {
    Unchanged,
    InvalidCount,
    Inserted(Range<usize>),
}

#[derive(Default)]
pub struct Import {
    pub words: Vec<String>,
    pub suggestions: Option<(usize, Vec<String>)>,
    pub importing: bool,
    pub mismatches: BTreeSet<usize>,
}

impl Import {
    pub fn distribute(&mut self, index: usize, words: &[String], verification: bool) -> Result<Paste, Refusal> {
        let range = if verification {
            let available = self.words.len().checked_sub(index).ok_or(Refusal::InvalidIndex)?;
            let count = available.min(words.len());
            if count == 0 {
                return Ok(Paste::Unchanged);
            }
            let range = index..index + count;
            self.words[range.clone()].clone_from_slice(&words[..count]);
            self.mismatches.retain(|i| !range.contains(i));
            range
        } else {
            if !matches!(words.len(), 12 | 24) {
                self.suggestions = None;
                return Ok(Paste::InvalidCount);
            }
            words.clone_into(&mut self.words);
            0..words.len()
        };
        self.suggestions = None;
        Ok(Paste::Inserted(range))
    }

    pub fn resize(&mut self, count: usize) -> Result<(), Refusal> {
        self.words.try_reserve(count.saturating_sub(self.words.len())).map_err(|_| Refusal::Capacity)?;
        self.words.resize_with(count, String::new);
        self.suggestions = None;
        self.mismatches.retain(|&i| i < count);
        Ok(())
    }

    pub fn fill(&mut self, index: usize, word: String) {
        if let Some(field) = self.words.get_mut(index) {
            *field = word;
            self.suggestions = None;
            self.mismatches.remove(&index);
        }
    }

    pub fn valid(&self, verification: bool, mnemonic: impl Fn(&str) -> bool) -> bool {
        if verification {
            !self.words.is_empty() && self.words.iter().all(|word| !trim(word).is_empty())
        } else {
            !self.importing && !self.words.is_empty() && self.words.iter().all(|word| mnemonic(word))
        }
    }

    pub fn can_submit(&self, settled: bool, busy: bool, mnemonic: impl Fn(&str) -> bool) -> bool {
        self.valid(false, mnemonic) && !busy && settled
    }
}

pub fn suggestions(
    word: &str,
    index: usize,
    matches: impl FnOnce(&str) -> Vec<String>,
    mnemonic: impl FnOnce(&str) -> bool,
) -> Option<(usize, Vec<String>)> {
    let prefix = normalize(word);
    if prefix.is_empty() {
        return None;
    }
    let items = matches(&prefix);
    if (items.is_empty() && mnemonic(&prefix)) || (items.len() == 1 && is_same(&items[0], &prefix)) {
        return None;
    }
    Some((index, items))
}

pub fn mismatched(words: &[String], phrase: &[String], asked: &[isize]) -> BTreeSet<usize> {
    let mut result = BTreeSet::new();
    for (field, word) in words.iter().enumerate() {
        let target = asked.get(field).and_then(|&i| phrase.get(i as usize));
        if target.is_none_or(|expected| !is_same(&normalize(word), &normalize(expected))) {
            result.insert(field);
        }
    }
    result
}
