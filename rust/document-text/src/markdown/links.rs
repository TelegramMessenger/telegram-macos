use std::{
    collections::{HashMap, HashSet},
    ops::Range,
};

use super::text::{Budget, after_letter, is_blank, is_space, push_unescaped, trimmed};
use crate::{Refused, letters::folded, scan::find};

pub(super) const LONGEST_LABEL: usize = 1000;
const LEAST_USE: usize = 100_000;

pub(super) fn after_spaces(bytes: &[u8], start: usize) -> usize {
    find(bytes, start, |byte| !is_space(byte)).unwrap_or(bytes.len())
}

pub(super) fn label(bytes: &[u8], open: usize) -> Option<Range<usize>> {
    if bytes.get(open) != Some(&b'[') {
        return None;
    }
    let mut index = open + 1;
    while index <= open + LONGEST_LABEL + 1 {
        match bytes.get(index)? {
            b'[' => return None,
            b']' => return Some(open + 1..index),
            _ => index = after_letter(bytes, index),
        }
    }
    None
}

struct Part {
    text: Range<usize>,
    end: usize,
}

fn destination(bytes: &[u8], start: usize, budget: &mut Budget) -> Option<Part> {
    let mut index = start;
    let part = match bytes.get(start) {
        Some(b'<') => pointed_destination(bytes, &mut index),
        _ => plain_destination(bytes, &mut index),
    };
    budget.steps += index - start;
    part
}

fn pointed_destination(bytes: &[u8], index: &mut usize) -> Option<Part> {
    let start = *index + 1;
    *index = start;
    loop {
        match bytes.get(*index)? {
            b'<' | b'\n' => return None,
            b'>' => {
                return Some(Part { text: trimmed(bytes, start..*index), end: *index + 1 });
            }
            b'\\' => *index += 2,
            _ => *index += 1,
        }
    }
}

fn plain_destination(bytes: &[u8], index: &mut usize) -> Option<Part> {
    const DEEPEST: usize = 32;
    let start = *index;
    let mut depth = 0;
    while let Some(&byte) = bytes.get(*index).filter(|&&byte| !is_space(byte)) {
        match byte {
            b'(' if depth == DEEPEST => return None,
            b'(' => depth += 1,
            b')' if depth == 0 => break,
            b')' => depth -= 1,
            _ => {}
        }
        *index = after_letter(bytes, *index);
    }
    Some(Part { text: start..*index, end: *index })
}

fn title(bytes: &[u8], start: usize, budget: &mut Budget) -> Option<Part> {
    let &open = bytes.get(start)?;
    let close = match open {
        b'"' | b'\'' => open,
        b'(' => b')',
        _ => return None,
    };
    let mut last = None;
    let mut index = start + 1;
    let mut is_escaped = false;
    while let Some(&byte) = bytes.get(index) {
        if byte == close {
            last = Some(index);
        }
        if !is_escaped && (byte == close || byte == open) {
            break;
        }
        is_escaped = !is_escaped && byte == b'\\';
        index += 1;
    }
    budget.steps += index - start;
    last.map(|last| Part { text: start + 1..last, end: last + 1 })
}

pub(super) struct Target {
    pub(super) destination: Range<usize>,
    pub(super) title: Range<usize>,
}

pub(super) fn inline(bytes: &[u8], open: usize, strings: &mut Vec<u8>, budget: &mut Budget) -> Option<(Target, usize)> {
    if bytes.get(open) != Some(&b'(') {
        return None;
    }
    let destination = destination(bytes, after_spaces(bytes, open + 1), budget)?;
    let mut end = after_spaces(bytes, destination.end);
    let mut title_text = 0..0;
    if end > destination.end
        && let Some(title) = title(bytes, end, budget)
    {
        title_text = title.text;
        end = after_spaces(bytes, title.end);
    }
    if bytes.get(end) != Some(&b')') {
        return None;
    }
    let target = Target {
        destination: push_unescaped(strings, bytes, destination.text),
        title: push_unescaped(strings, bytes, title_text),
    };
    Some((target, end + 1))
}

pub(super) struct References {
    limit: usize,
    used: usize,
    targets: HashMap<Vec<u8>, Target>,
    attributes: HashSet<Vec<u8>>,
    strings: Vec<u8>,
}

impl References {
    pub(super) fn new(size: usize) -> Self {
        Self {
            limit: size.max(LEAST_USE),
            used: 0,
            targets: HashMap::new(),
            attributes: HashSet::new(),
            strings: Vec::new(),
        }
    }

    pub(super) fn target(&mut self, label: &[u8]) -> Option<(&[u8], &[u8])> {
        if self.targets.is_empty() {
            return None;
        }
        let target = self.targets.get(&key(label))?;
        self.used += target.destination.len() + target.title.len();
        (self.used <= self.limit)
            .then_some((&self.strings[target.destination.clone()], &self.strings[target.title.clone()]))
    }

    pub(super) fn has_attribute(&self, label: &[u8]) -> bool {
        !self.attributes.is_empty() && self.attributes.contains(&key(label))
    }

    pub(super) fn take(&mut self, content: &[u8], budget: &mut Budget) -> Result<usize, Refused> {
        let mut start = 0;
        while let Some(end) = self.take_one(content, start, budget) {
            budget.spend(end - start)?;
            start = end;
        }
        Ok(start)
    }

    fn take_one(&mut self, bytes: &[u8], start: usize, budget: &mut Budget) -> Option<usize> {
        let is_attribute = bytes.get(start) == Some(&b'^');
        let label = label(bytes, start + usize::from(is_attribute))?;
        if bytes.get(label.end + 1) != Some(&b':') {
            return None;
        }
        let from = after_spaces(bytes, label.end + 2);
        if is_attribute {
            let key = key(&bytes[label]);
            if key.is_empty() || from == bytes.len() {
                return None;
            }
            self.attributes.insert(key);
            return Some(find(bytes, from, |byte| byte == b'\n').map_or(bytes.len(), |end| end + 1));
        }
        let destination = destination(bytes, from, budget).filter(|part| part.end > from)?;
        let mut end = line_end(bytes, destination.end);
        let mut title_text = 0..0;
        let next = after_spaces(bytes, destination.end);
        if next > destination.end
            && let Some(title) = title(bytes, next, budget)
        {
            title_text = title.text;
            end = line_end(bytes, title.end).or(end);
        }
        let end = end?;
        let key = key(&bytes[label]);
        if key.is_empty() {
            return None;
        }
        let strings = &mut self.strings;
        self.targets.entry(key).or_insert_with(|| Target {
            destination: push_unescaped(strings, bytes, destination.text),
            title: push_unescaped(strings, bytes, title_text),
        });
        Some(end)
    }
}

fn key(label: &[u8]) -> Vec<u8> {
    let words: Vec<&[u8]> = label.split(|&byte| is_space(byte)).filter(|word| !word.is_empty()).collect();
    folded(&words.join(&b' '))
}

fn line_end(bytes: &[u8], index: usize) -> Option<usize> {
    match find(bytes, index, |byte| !is_blank(byte)) {
        None => Some(bytes.len()),
        Some(end) => (bytes[end] == b'\n').then_some(end + 1),
    }
}
