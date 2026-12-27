#![forbid(unsafe_code)]

mod tables;

use std::borrow::Cow;

use tables::{APPLE_LETTERS, LINES, NEWER, SUBSTITUTIONS, WORDS};
use telegram_characters::{canonical, cluster_end};

struct Character<'a> {
    same: Cow<'a, str>,
    letter: Option<char>,
    bits: f64,
    uppercase: bool,
}

#[derive(Clone, Copy)]
struct Token {
    length: usize,
    bits: f64,
}

pub fn level(passcode: &str) -> u8 {
    match bits(passcode) {
        _ if passcode.is_empty() => 0,
        entropy if entropy < 28.0 => 1,
        entropy if entropy < 50.0 => 2,
        _ => 3,
    }
}

pub fn bits(passcode: &str) -> f64 {
    let characters = characters(passcode);
    let (mut total, mut index) = (0.0, 0);
    while index < characters.len() {
        let token = best_token(index, &characters)
            .filter(|token| token.bits < characters[index..][..token.length].iter().fold(0.0, |sum, c| sum + c.bits));
        match token {
            Some(token) => {
                total += token.bits;
                index += token.length;
            }
            None => {
                total += characters[index].bits;
                index += 1;
            }
        }
    }
    total
}

fn characters(text: &str) -> Vec<Character<'_>> {
    let mut characters = Vec::new();
    let mut rest = text;
    while !rest.is_empty() {
        let (first, after) = rest.split_at(cluster_end(rest, 0));
        characters.push(Character::new(first));
        rest = after;
    }
    characters
}

impl<'a> Character<'a> {
    fn new(text: &'a str) -> Self {
        if let &[byte] = text.as_bytes() {
            let bits = match byte {
                b'a'..=b'z' => 26f64.log2(),
                b'A'..=b'Z' => 26f64.log2() + 1.0,
                b'0'..=b'9' => 10f64.log2(),
                _ => 33f64.log2(),
            };
            let letter = Some(char::from(byte.to_ascii_lowercase()));
            return Self { same: text.into(), letter, bits, uppercase: byte.is_ascii_uppercase() };
        }
        let same = canonical(text);
        let lowercase = mapped(text, char::to_lowercase);
        let lowered = if cluster_end(&lowercase, 0) == lowercase.len() { canonical(&lowercase) } else { same.clone() };
        let first = text.chars().next().unwrap_or_default();
        let single = first.len_utf8() == text.len();
        let keeps_uppercased = canonical(&mapped(text, char::to_uppercase)) == same;
        let keeps_lowercased = canonical(&lowercase) == same;
        let cased = single && known(first) && is_cased(first) || !keeps_uppercased || !keeps_lowercased;
        let uppercase = single && known(first) && first.is_uppercase() || cased && keeps_uppercased;
        let bits = if single && first.is_ascii() || text == "\r\n" {
            33f64.log2()
        } else if known(first) && (first.is_alphabetic() || apple_letter(first)) {
            33f64.log2() + if uppercase { 1.0 } else { 0.0 }
        } else {
            6.0
        };
        Self { letter: only_letter(&lowered), same, bits, uppercase }
    }
}

fn only_letter(text: &str) -> Option<char> {
    let mut letters = text.chars();
    match (letters.next(), letters.next(), letters.next()) {
        (letter, None, _) => letter,
        (Some('е'), Some('\u{308}'), None) => Some('ё'),
        (Some('и'), Some('\u{306}'), None) => Some('й'),
        _ => None,
    }
}

fn is_cased(letter: char) -> bool {
    letter.is_lowercase()
        || letter.is_uppercase()
        || matches!(letter, 'ǅ' | 'ǈ' | 'ǋ' | 'ǲ' | 'ᾈ'..='ᾏ' | 'ᾘ'..='ᾟ' | 'ᾨ'..='ᾯ' | 'ᾼ' | 'ῌ' | 'ῼ')
}

fn apple_letter(letter: char) -> bool {
    cfg!(target_vendor = "apple") && APPLE_LETTERS.iter().any(|&(first, last)| (first..=last).contains(&letter))
}

fn known(letter: char) -> bool {
    NEWER.iter().all(|&(first, last)| letter < first || letter > last)
}

fn mapped<I: Iterator<Item = char> + Clone>(text: &str, map: impl Fn(char) -> I) -> String {
    let mut result = String::with_capacity(text.len());
    for letter in text.chars() {
        let other = map(letter);
        if other.clone().all(known) { result.extend(other) } else { result.push(letter) }
    }
    result
}

fn best_token(index: usize, characters: &[Character]) -> Option<Token> {
    let candidates = [
        repeat_token(index, characters),
        sequence_token(index, characters),
        word_token(index, characters),
        year_token(index, characters),
        reference_token(index, characters),
    ];
    candidates.into_iter().flatten().reduce(better)
}

fn better(best: Token, other: Token) -> Token {
    if other.length > best.length || other.length == best.length && other.bits < best.bits { other } else { best }
}

fn repeat_token(index: usize, characters: &[Character]) -> Option<Token> {
    let first = &characters[index];
    let length = characters[index..].iter().take_while(|c| c.same == first.same).count();
    (length >= 3).then(|| Token { length, bits: first.bits + (length as f64).log2() })
}

fn sequence_token(index: usize, characters: &[Character]) -> Option<Token> {
    let rest = &characters[index..];
    let [first, second, _, ..] = rest else { return None };
    let tokens = LINES.iter().filter_map(|line| {
        let place = |c: &Character| {
            let letter = c.letter?;
            line.chars().position(|other| other == letter).map(|place| place as isize)
        };
        let (start, mut previous) = (place(first)?, place(second)?);
        let step = previous - start;
        if step != 1 && step != -1 {
            return None;
        }
        let mut length = 2;
        while let Some(next) = rest.get(length).and_then(place).filter(|next| next - previous == step) {
            previous = next;
            length += 1;
        }
        let shifted = if rest[..length].iter().any(|c| c.uppercase) { 1.0 } else { 0.0 };
        let reversed = if step < 0 { 1.0 } else { 0.0 };
        let bits = (line.chars().count() as f64).log2() + (length as f64).log2() + reversed + shifted;
        (length >= 3).then_some(Token { length, bits })
    });
    tokens.reduce(better)
}

fn word_token(index: usize, characters: &[Character]) -> Option<Token> {
    let rest = &characters[index..];
    let mut best: Option<Token> = None;
    for word in WORDS {
        let mut substituted = 0;
        let mut length = 0;
        let matches = word.chars().all(|letter| {
            let Some(c) = rest.get(length) else { return false };
            length += 1;
            if c.letter == Some(letter) {
                return true;
            }
            let swapped = c.same.len() == 1
                && SUBSTITUTIONS.iter().any(|(sign, letters)| c.same.starts_with(*sign) && letters.contains(letter));
            substituted += usize::from(swapped);
            swapped
        });
        if matches && length > best.map_or(0, |token| token.length) {
            let shifted = if rest[..length].iter().any(|c| c.uppercase) { 1.0 } else { 0.0 };
            let bits = (WORDS.len() as f64).log2() + shifted + substituted as f64;
            best = Some(Token { length, bits });
        }
    }
    best
}

fn year_token(index: usize, characters: &[Character]) -> Option<Token> {
    let year = characters.get(index..index + 4)?.iter().try_fold(0, |year, c| match c.same.as_bytes() {
        [digit @ b'0'..=b'9'] => Some(year * 10 + u32::from(digit - b'0')),
        _ => None,
    })?;
    (1900..=2099).contains(&year).then(|| Token { length: 4, bits: 200f64.log2() })
}

fn reference_token(index: usize, characters: &[Character]) -> Option<Token> {
    let rest = &characters[index..];
    let longest = (0..index)
        .map(|start| characters[start..].iter().zip(rest).take_while(|(a, b)| a.same == b.same).count())
        .max()?;
    (longest >= 3).then(|| Token { length: longest, bits: 2f64.max((index as f64).log2() + (longest as f64).log2()) })
}
