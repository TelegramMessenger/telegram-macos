use std::collections::HashMap;

use crate::panel::{is_panel_candidate, key, split, stable};
use crate::sequences;

pub const BUNDLED_VERSION: u32 = 1;

const ORDERING: &str = include_str!("ordering.txt");
const SHORTCUTS: &str = include_str!("shortcuts.txt");

pub fn bundled() -> (Vec<&'static str>, &'static str) {
    let mut rows: Vec<_> = ORDERING.lines().collect();
    let excluded = rows.pop().unwrap_or_default();
    (rows, excluded)
}

pub fn shortcuts() -> Vec<(String, String)> {
    let mut table: Vec<(String, String)> = SHORTCUTS
        .lines()
        .filter_map(|line| line.split_once(' '))
        .map(|(alias, emoji)| (alias.to_owned(), emoji.to_owned()))
        .collect();
    for hour in 1..=12 {
        for (suffix, first) in [("", 0x1f54f), ("30", 0x1f55b)] {
            if let Some(clock) = char::from_u32(first + hour) {
                table.push((format!(":clock{hour}{suffix}:"), clock.to_string()));
            }
        }
    }
    let flags = bundled().0.last().map(|row| split(row)).unwrap_or_default();
    for flag in flags {
        let letters: Vec<u8> = flag
            .chars()
            .filter_map(|c| u8::try_from(u32::from(c).wrapping_sub(0x1f185)).ok())
            .collect();
        if letters.len() == 2 {
            let code = String::from_utf8_lossy(&letters);
            table.push((format!(":flag_{code}:"), flag.to_owned()));
        }
    }
    table
}

const TONES: [char; 5] = [
    '\u{1f3fb}',
    '\u{1f3fc}',
    '\u{1f3fd}',
    '\u{1f3fe}',
    '\u{1f3ff}',
];

fn join(scalars: &[char], tone_first: usize, tone_last: usize) -> String {
    let mut out = String::new();
    for (index, &scalar) in scalars.iter().enumerate() {
        if index > 0 {
            out.push('\u{200d}');
        }
        out.push(scalar);
        let tone = if index == 0 {
            tone_first
        } else if index == scalars.len() - 1 {
            tone_last
        } else {
            0
        };
        if tone > 0 {
            out.push(TONES[tone - 1]);
        } else if scalar == '\u{2764}' {
            out.push('\u{fe0f}');
        }
    }
    out
}

pub fn structural(skin_tones: bool) -> Vec<String> {
    const PERSON: char = '\u{1f9d1}';
    const MAN: char = '\u{1f468}';
    const WOMAN: char = '\u{1f469}';
    const BOY: char = '\u{1f466}';
    const GIRL: char = '\u{1f467}';
    const CHILD: char = '\u{1f9d2}';
    const HEART: char = '\u{2764}';
    const KISS: char = '\u{1f48b}';
    let mut tones = vec![(0, 0)];
    if skin_tones {
        tones.extend((1..=5).flat_map(|a| (1..=5).map(move |b| (a, b))));
    }
    let mut result = Vec::with_capacity(if skin_tones { 310 } else { 60 });
    for (first, second) in [(PERSON, PERSON), (WOMAN, MAN), (MAN, MAN), (WOMAN, WOMAN)] {
        for &(a, b) in &tones {
            result.push(join(&[first, HEART, second], a, b));
            result.push(join(&[first, HEART, KISS, second], a, b));
        }
    }
    for &(a, b) in &tones {
        result.push(join(&[PERSON, '\u{1f91d}', PERSON], a, b));
    }
    let adults: [&[char]; 7] = [
        &[MAN],
        &[WOMAN],
        &[MAN, WOMAN],
        &[MAN, MAN],
        &[WOMAN, WOMAN],
        &[PERSON],
        &[PERSON, PERSON],
    ];
    let children: [&[char]; 7] = [
        &[BOY],
        &[GIRL],
        &[GIRL, BOY],
        &[BOY, BOY],
        &[GIRL, GIRL],
        &[CHILD],
        &[CHILD, CHILD],
    ];
    for parents in adults {
        for kids in children {
            result.push(join(&[parents, kids].concat(), 0, 0));
        }
    }
    if skin_tones {
        for &(a, b) in tones.iter().filter(|(a, b)| a != b) {
            result.push(join(&['\u{1faf1}', '\u{1faf2}'], a, b));
        }
    }
    result
}

pub fn spellings(categories: &[&str], names: &[&str], panel_only: bool) -> Vec<Vec<String>> {
    let mut canonical = HashMap::new();
    for value in categories.iter().flat_map(|row| split(row)) {
        canonical.insert(stable(key(value)), value);
    }
    let skip_skin_tones = panel_only && canonical.keys().all(|key| is_panel_candidate(key));
    let named = sequences(names, skip_skin_tones);
    let mut start = 0;
    let named = named.ends.iter().map(|&end| {
        let value = &named.text[start..end];
        start = end;
        value
    });
    let built = structural(!skip_skin_tones);
    let mut slots = HashMap::new();
    let mut groups: Vec<Vec<String>> = Vec::new();
    for value in named
        .filter(|value| !value.is_empty())
        .chain(built.iter().map(String::as_str))
    {
        let found = stable(key(value)).into_owned();
        let ordered = canonical.get(found.as_str()).copied();
        if panel_only && ordered.is_none() && !is_panel_candidate(value) {
            continue;
        }
        let slot = *slots.entry(found).or_insert_with(|| {
            groups.push(Vec::new());
            groups.len() - 1
        });
        for spelling in [ordered.unwrap_or(value), value] {
            if !groups[slot].iter().any(|known| known == spelling) {
                groups[slot].push(spelling.to_owned());
            }
        }
    }
    groups
}
