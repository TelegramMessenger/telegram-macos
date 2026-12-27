use std::collections::HashMap;
use telegram_characters::{canonical, cluster_end};

const LIMIT: usize = 5000;
const SLACK: usize = 500;

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub enum State {
    Skimmed,
    Read,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Mark<'a> {
    pub identity: &'a str,
    pub state: State,
}

fn parse(line: &str) -> Option<Mark<'_>> {
    let state = match line.as_bytes() {
        [b's', b'\t', _, ..] => State::Skimmed,
        [b'r', b'\t', _, ..] => State::Read,
        _ => return None,
    };
    let identity = &line[2..];
    if identity.len() > 128 {
        let mut end = 0;
        for _ in 0..128 {
            end = cluster_end(identity, end);
            if end == identity.len() {
                break;
            }
        }
        if end != identity.len() {
            return None;
        }
    }
    Some(Mark { identity, state })
}

pub fn restore<'a>(data: &'a [u8], live: &[Mark<'a>]) -> Option<Vec<Mark<'a>>> {
    if data.len() >= 4 * 1024 * 1024 || live.len() > LIMIT + SLACK {
        return None;
    }
    let text = std::str::from_utf8(data).ok()?;
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let mut end = text.len();
    let mut entries = Vec::new();
    let mut lines = 0;
    for (i, _) in text.rmatch_indices('\n') {
        if text[..i].ends_with('\r') {
            continue;
        }
        if i + 1 < end {
            entries.extend(parse(&text[i + 1..end]));
            lines += 1;
            if lines == LIMIT {
                break;
            }
        }
        end = i;
    }
    if lines < LIMIT {
        entries.extend(parse(&text[..end]));
    }
    if entries.is_empty() {
        return None;
    }
    let mut positions = HashMap::with_capacity(entries.len() + live.len());
    let mut result: Vec<Mark<'a>> = Vec::with_capacity(entries.len() + live.len());
    for mark in entries.into_iter().rev().chain(live.iter().copied()) {
        let index = *positions
            .entry(canonical(mark.identity))
            .or_insert(result.len());
        if index == result.len() {
            result.push(mark);
        } else {
            result[index].state = result[index].state.max(mark.state);
        }
    }
    if result.len() > LIMIT + SLACK {
        result.drain(..result.len() - LIMIT);
    }
    Some(result)
}

pub fn encode(marks: &[Mark<'_>]) -> String {
    let tail = &marks[marks.len().saturating_sub(LIMIT)..];
    let mut text = String::with_capacity(tail.len() * 32);
    for mark in tail {
        text.push_str(match mark.state {
            State::Skimmed => "s\t",
            State::Read => "r\t",
        });
        text.push_str(mark.identity);
        text.push('\n');
    }
    text
}
