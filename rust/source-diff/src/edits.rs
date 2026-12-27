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

pub fn between<'a>(old: &[&'a str], new: &[&'a str]) -> Vec<Edit<'a>> {
    let prefix = old.iter().zip(new).take_while(|(old, new)| is_same(old, new)).count();
    let rest = old[prefix..].iter().rev().zip(new[prefix..].iter().rev());
    let suffix = rest.take_while(|(old, new)| is_same(old, new)).count();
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

fn common<'a>(removed: &[&'a str], added: &[&'a str], edits: &mut Vec<Edit<'a>>) {
    let index_old = removed.len() <= added.len();
    let (short, long) = if index_old { (removed, added) } else { (added, removed) };
    let mut numbers: HashMap<Cow<str>, usize> = HashMap::with_capacity(short.len());
    let mut written: HashMap<&str, usize> = HashMap::new();
    let mut number = |line: &'a str, insert: bool| {
        let mut lookup = |text| {
            if insert {
                let next = numbers.len() + 1;
                *numbers.entry(text).or_insert(next)
            } else {
                numbers.get(&text).copied().unwrap_or(0)
            }
        };
        if line.is_ascii() {
            return lookup(line.into());
        }
        *written.entry(line).or_insert_with(|| lookup(key(line)))
    };
    let indexed: Vec<_> = short.iter().map(|&line| number(line, true)).collect();
    let other: Vec<_> = long.iter().map(|&line| number(line, false)).collect();
    let (removed_numbers, added_numbers) = if index_old { (indexed, other) } else { (other, indexed) };
    let table = Table::new(&removed_numbers, &added_numbers, numbers.len());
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
