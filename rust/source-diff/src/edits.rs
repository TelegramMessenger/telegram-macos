use std::borrow::Cow;
use std::collections::HashMap;

use telegram_characters::canonical;

use crate::MAX_CELLS;
use crate::table::Table;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Same,
    Removed,
    Added,
}

pub type Edit<'a> = (Kind, &'a str);

fn key(line: &str) -> Cow<'_, str> {
    if line.is_ascii() || !line.contains(['\u{105C9}', '\u{105E4}']) {
        return canonical(line);
    }
    let apart = line.replace('\u{105C9}', "\u{105D2}\u{307}").replace('\u{105E4}', "\u{105DA}\u{307}");
    canonical(&apart).into_owned().into()
}

fn is_same(left: &str, right: &str) -> bool {
    left == right || key(left) == key(right)
}

pub(super) fn shared_ends(old: &[&str], new: &[&str]) -> (usize, usize) {
    let prefix = old.iter().zip(new).take_while(|(old, new)| is_same(old, new)).count();
    let rest = old[prefix..].iter().rev().zip(new[prefix..].iter().rev());
    let suffix = rest.take_while(|(old, new)| is_same(old, new)).count();
    (prefix, suffix)
}

pub fn between<'a>(old: &[&'a str], new: &[&'a str]) -> Vec<Edit<'a>> {
    let (prefix, suffix) = shared_ends(old, new);
    let removed = &old[prefix..old.len() - suffix];
    let added = &new[prefix..new.len() - suffix];
    let mut edits = Vec::with_capacity(old.len() + added.len());
    edits.extend(old[..prefix].iter().map(|&line| (Kind::Same, line)));
    let cells = removed.len().checked_mul(added.len());
    if cells.is_some_and(|cells| cells > 0 && cells <= MAX_CELLS) {
        common(removed, added, &mut edits);
    } else {
        edits.extend(removed.iter().map(|&line| (Kind::Removed, line)));
        edits.extend(added.iter().map(|&line| (Kind::Added, line)));
    }
    edits.extend(old[old.len() - suffix..].iter().map(|&line| (Kind::Same, line)));
    edits
}

pub(super) fn common<'a>(removed: &[&'a str], added: &[&'a str], edits: &mut Vec<Edit<'a>>) {
    let mut numbers: HashMap<Cow<str>, usize> = HashMap::with_capacity(added.len());
    let mut written: HashMap<&str, usize> = HashMap::new();
    let mut number = |line: &'a str| {
        let next = numbers.len();
        if line.is_ascii() {
            return *numbers.entry(line.into()).or_insert(next);
        }
        *written.entry(line).or_insert_with(|| *numbers.entry(key(line)).or_insert(next))
    };
    let added_numbers: Vec<usize> = added.iter().map(|&line| number(line)).collect();
    let removed_numbers: Vec<usize> = removed.iter().map(|&line| number(line)).collect();
    let added_kinds = added_numbers.iter().max().map_or(0, |&number| number + 1);
    if removed_numbers.iter().all(|&number| number >= added_kinds) {
        edits.extend(removed.iter().map(|&line| (Kind::Removed, line)));
        edits.extend(added.iter().map(|&line| (Kind::Added, line)));
        return;
    }
    let table = Table::new(&removed_numbers, &added_numbers);
    let (mut i, mut j) = (0, 0);
    while i < removed.len() && j < added.len() {
        let (rows, columns) = (removed.len() - i, added.len() - j);
        if removed_numbers[i] == added_numbers[j] {
            edits.push((Kind::Same, removed[i]));
            (i, j) = (i + 1, j + 1);
        } else if table.length(rows - 1, columns) >= table.length(rows, columns - 1) {
            edits.push((Kind::Removed, removed[i]));
            i += 1;
        } else {
            edits.push((Kind::Added, added[j]));
            j += 1;
        }
    }
    edits.extend(removed[i..].iter().map(|&line| (Kind::Removed, line)));
    edits.extend(added[j..].iter().map(|&line| (Kind::Added, line)));
}
