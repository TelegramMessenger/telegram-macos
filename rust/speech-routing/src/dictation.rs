use std::iter::successors;
use std::ops::Range;
use telegram_characters::{canonical, cluster_end, is_same, joins_the_last};

const OPENING: &str = "([{«“‘\"'@#/";
const CLOSING: &str = ".,!?;:)]}»”’…";
const LONGEST_ENHANCED: usize = 4096;

fn characters(text: &str) -> impl Iterator<Item = (usize, &str)> {
    let next = |start: usize| (start < text.len()).then(|| (start, &text[start..cluster_end(text, start)]));
    successors(next(0), move |(start, character)| next(start + character.len()))
}

fn first_character(text: &str) -> Option<&str> {
    characters(text).next().map(|(_, character)| character)
}

fn last_character(text: &str) -> Option<&str> {
    characters(text).last().map(|(_, character)| character)
}

fn is_space(character: &str) -> bool {
    character.starts_with(char::is_whitespace)
}

fn is_one_of(character: &str, signs: &str) -> bool {
    let character = canonical(character);
    let mut letters = character.chars();
    letters.next().is_some_and(|letter| signs.contains(letter)) && letters.next().is_none()
}

/// Letters and signs of the scripts that are written without spaces.
fn is_unspaced(letter: char) -> bool {
    matches!(letter,
        '\u{3001}'..='\u{3029}'
        | '\u{3040}'..='\u{30FF}'
        | '\u{31F0}'..='\u{31FF}'
        | '\u{3400}'..='\u{4DBF}'
        | '\u{4E00}'..='\u{9FFF}'
        | '\u{F900}'..='\u{FAFF}'
        | '\u{FF01}'..='\u{FF0F}'
        | '\u{FF1A}'..='\u{FF20}'
        | '\u{FF5B}'..='\u{FF9F}'
        | '\u{20000}'..='\u{3FFFF}')
}

fn trimmed(text: &str) -> &str {
    text.trim_matches(|letter: char| letter.is_whitespace() || letter == '\u{200B}')
}

fn words(text: &str) -> Vec<(usize, &str)> {
    let mut words: Vec<(usize, &str)> = Vec::new();
    let mut is_inside = false;
    for (start, character) in characters(text) {
        let is_word = !is_space(character);
        match words.last_mut() {
            Some((first, word)) if is_word && is_inside => *word = &text[*first..start + character.len()],
            _ if is_word => words.push((start, character)),
            _ => {}
        }
        is_inside = is_word;
    }
    words
}

fn after_start<'a>(text: &'a str, start: &str) -> Option<&'a str> {
    let mut letters = characters(text);
    let is_start =
        characters(start).all(|(_, wanted)| letters.next().is_some_and(|(_, letter)| is_same(letter, wanted)));
    is_start.then(|| letters.next().map_or("", |(place, _)| &text[place..]))
}

/// What a transcript says after the part that is already in the text.
fn remainder<'a>(transcript: &'a str, consumed: &str) -> &'a str {
    if let Some(rest) = after_start(transcript, consumed) {
        return rest;
    }
    let previous = words(consumed);
    let Some((_, prior)) = previous.last() else { return "" };
    let current = words(transcript);
    let Some((start, last)) = current.get(previous.len() - 1) else { return "" };
    let rest = after_start(last, prior).unwrap_or("");
    &transcript[start + last.len() - rest.len()..]
}

fn without_gaps(text: &str) -> String {
    let mut result = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(gap) = rest.find(' ') {
        let (head, tail) = rest.split_at(gap);
        let next = tail.trim_start_matches(' ');
        result.push_str(head);
        if !(result.ends_with(is_unspaced) && next.starts_with(is_unspaced)) {
            result.push_str(&tail[..tail.len() - next.len()]);
        }
        rest = next;
    }
    result.push_str(rest);
    result
}

/// What to insert for a transcript between two parts of the text, with the spaces that it needs.
pub fn insertion(before: &str, transcript: &str, consumed: &str, after: &str) -> String {
    let text = without_gaps(trimmed(remainder(transcript, consumed)));
    let (Some(first), Some(last)) = (first_character(&text), last_character(&text)) else { return text };
    let is_tight = |left: &str, right: &str| {
        is_one_of(right, CLOSING) || (left.ends_with(is_unspaced) && right.starts_with(is_unspaced))
    };
    let is_apart_before = |left: &str| !(is_space(left) || is_one_of(left, OPENING) || is_tight(left, first));
    let is_apart_after = |right: &str| !(is_space(right) || is_tight(last, right));
    let lead = if last_character(before).is_some_and(is_apart_before) { " " } else { "" };
    let trail = if first_character(after).is_some_and(is_apart_after) { " " } else { "" };
    format!("{lead}{text}{trail}")
}

/// Two parts of a transcript as one text.
pub fn joined(head: &str, tail: &str) -> String {
    let is_apart = last_character(head).zip(first_character(tail)).is_some_and(|(last, first)| {
        !(is_space(last) || is_space(first) || is_one_of(first, CLOSING) || is_one_of(last, OPENING))
    });
    [head, tail].join(if is_apart { " " } else { "" })
}

/// The part of a text that can be enhanced: more than one word and not too long.
pub fn enhanceable(text: &str) -> Option<&str> {
    let text = trimmed(text);
    let mut lines = text.split(['\n', '\u{B}', '\u{C}', '\r', '\u{85}', '\u{2028}', '\u{2029}']);
    let has_words =
        words(text).len() > 1 || lines.any(|line| line.chars().filter(|letter| is_unspaced(*letter)).nth(1).is_some());
    (has_words && text.encode_utf16().count() <= LONGEST_ENHANCED).then_some(text)
}

/// The selection of a text after a part of it was replaced with a part of another length.
pub fn moved_selection(selection: Range<usize>, replaced: Range<usize>, length: usize) -> Range<usize> {
    let end = replaced.start + length;
    if selection.start >= replaced.end {
        return end + selection.start - replaced.end..end + selection.end - replaced.end;
    }
    if selection.end <= replaced.start { selection } else { end..end }
}

/// How well a recognizer understands the speech: how little it changes its words and how sure it is of them.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Standing {
    pub kept: f64,
    pub samples: f64,
    pub confidence: Option<f64>,
}

impl Standing {
    pub fn hear(&mut self, previous: &str, current: &str, confidence: Option<f64>) {
        let (old, new) = (spoken_words(previous), spoken_words(current));
        let compared = old.len().saturating_sub(1).min(new.len());
        if compared > 0 {
            let kept = old.iter().zip(&new).take(compared).take_while(|(old, new)| is_same(old, new)).count();
            self.kept += kept as f64 / compared as f64;
            self.samples += 1.0;
        }
        if let Some(heard) = confidence {
            self.confidence = Some(self.confidence.map_or(heard, |known| known * 0.6 + heard * 0.4));
        }
    }

    pub fn score(&self, is_first: bool) -> f64 {
        let stability = if self.samples == 0.0 { 0.5 } else { self.kept / self.samples };
        let score = self.confidence.map_or(stability, |confidence| stability * 0.5 + confidence * 0.5);
        score + if is_first { 0.04 } else { 0.0 }
    }
}

fn spoken_words(text: &str) -> Vec<String> {
    let lower: String = text.chars().flat_map(char::to_lowercase).collect();
    let is_joiner = |letter: char| matches!(letter, '\u{200C}' | '\u{200D}' | '\u{1F3FB}'..='\u{1F3FF}');
    let is_mark = |letter: char| joins_the_last(letter) && !is_joiner(letter);
    let words = lower.split(|letter: char| !letter.is_alphanumeric() && !is_mark(letter));
    words.filter(|word| !word.is_empty()).map(str::to_owned).collect()
}
