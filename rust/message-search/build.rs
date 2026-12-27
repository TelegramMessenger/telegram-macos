#![forbid(unsafe_code)]

mod decompositions {
    include!("../characters/src/decompositions.rs");
}

#[path = "src/marks.rs"]
mod marks;

use marks::{ALONE, STEADY, WORD, is_word};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt::Write;
use std::{env, fs, path::PathBuf};
use telegram_characters::{combining_class, joins_the_last, joins_the_next};

const LETTERS: u32 = 0x2_0000;
const PAGE: usize = 64;
const KINDS: usize = 256;

fn main() {
    println!("cargo:rerun-if-changed=../characters/src/decompositions.rs");
    let mut composed = BTreeMap::new();
    for &(code, parts) in &decompositions::DECOMPOSITIONS {
        if parts.chars().count() > 1 && !excluded(code) {
            composed.entry(parts).or_insert(char::from_u32(code).unwrap());
        }
    }
    let mut pairs = Vec::new();
    for (&parts, &result) in &composed {
        let (end, mark) = parts.char_indices().next_back().unwrap();
        let base = &parts[..end];
        let starter = composed.get(base).copied().unwrap_or_else(|| {
            assert_eq!(base.chars().count(), 1);
            base.chars().next().unwrap()
        });
        pairs.push(((starter, mark), result));
    }
    pairs.sort_unstable();
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let mut check = [0u8; 65536 / 8];
    let mut mark = |code: u32| {
        if let Some(byte) = check.get_mut(code as usize / 8) {
            *byte |= 1 << (code % 8);
        }
    };
    for c in '\0'..='\u{ffff}' {
        if telegram_characters::combining_class(c) != 0 {
            mark(c as u32);
        }
    }
    for code in 0x1161..=0x11c2 {
        mark(code);
    }
    for &((_, second), _) in &pairs {
        mark(second as u32);
    }
    for &(code, parts) in &decompositions::DECOMPOSITIONS {
        if composed.get(parts).copied() != char::from_u32(code) {
            mark(code);
        }
    }
    fs::write(out.join("normalization.bin"), check).unwrap();
    fs::write(out.join("pairs.rs"), format!("&{pairs:?}")).unwrap();
    let seconds: HashSet<_> = pairs.iter().map(|&((_, second), _)| second).collect();
    let is_steady = |letter: char| {
        let index = decompositions::DECOMPOSITIONS.binary_search_by_key(&letter.into(), |&(code, _)| code);
        let parts = index.map(|index| decompositions::DECOMPOSITIONS[index].1);
        let first = parts.ok().and_then(|parts| parts.chars().next()).unwrap_or(letter);
        combining_class(letter) == 0
            && !matches!(first, '\u{1161}'..='\u{1175}' | '\u{11a8}'..='\u{11c2}')
            && !seconds.contains(&first)
            && parts.map_or(true, |parts| composed.get(parts) == Some(&letter))
    };
    fs::write(out.join("letters.rs"), letters(is_steady)).unwrap();
}

fn excluded(code: u32) -> bool {
    matches!(code,
        0x344 | 0x958..=0x95f | 0x9dc..=0x9dd | 0x9df | 0xa33 | 0xa36 | 0xa59..=0xa5b | 0xa5e |
        0xb5c..=0xb5d | 0xf43 | 0xf4d | 0xf52 | 0xf57 | 0xf5c | 0xf69 | 0xf73 | 0xf75..=0xf76 |
        0xf78 | 0xf81 | 0xf93 | 0xf9d | 0xfa2 | 0xfa7 | 0xfac | 0xfb9 | 0x2adc |
        0xfb1d..=0xfb4e | 0x1d15e..=0x1d164 | 0x1d1bb..=0x1d1c0)
}

fn letters(is_steady: impl Fn(char) -> bool) -> String {
    let mut kinds = vec![(0, 0), (0, WORD)];
    let mut pages = Vec::new();
    let mut places = Vec::new();
    let mut numbers = HashMap::new();
    for start in (0..LETTERS).step_by(PAGE) {
        let page: Vec<_> = (start..).take(PAGE).map(|code| kind(code, &is_steady)).collect();
        let place = *numbers.entry(page).or_insert_with_key(|page| {
            pages.push(page.iter().map(|&kind| number(kind, &mut kinds)).collect::<Vec<_>>());
            pages.len() - 1
        });
        places.push(place);
    }
    kinds.resize(KINDS, (0, 0));
    let mut output = String::new();
    writeln!(output, "static KINDS: [(u16, u8); {KINDS}] = {kinds:?};").unwrap();
    writeln!(output, "static PLACES: [u16; {}] = {places:?};", places.len()).unwrap();
    writeln!(output, "static PAGES: [[u8; {PAGE}]; {}] = {pages:?};", pages.len()).unwrap();
    output
}

fn number(kind: (u16, u8), kinds: &mut Vec<(u16, u8)>) -> u8 {
    let known = kinds.iter().position(|&known| known == kind);
    let place = known.or_else(|| {
        (kinds.len() < KINDS).then(|| {
            kinds.push(kind);
            kinds.len() - 1
        })
    });
    place.unwrap_or(usize::from(kind.1 & WORD != 0)) as u8
}

fn kind(code: u32, is_steady: impl Fn(char) -> bool) -> (u16, u8) {
    let Some(letter) = char::from_u32(code) else { return (0, 0) };
    let word = if is_word(letter) { WORD } else { 0 };
    let mut lowercase = letter.to_lowercase();
    let (Some(lower), None) = (lowercase.next(), lowercase.next()) else { return (0, word) };
    let Ok(change) = u16::try_from(code ^ u32::from(lower)) else { return (0, word) };
    let steady = if is_steady(lower) { STEADY } else { 0 };
    let alone = if stands_alone(letter) && stands_alone(lower) { ALONE } else { 0 };
    (change, steady | alone | word)
}

fn stands_alone(letter: char) -> bool {
    let is_part = matches!(letter, '\u{1100}'..='\u{11ff}' | '\u{a960}'..='\u{a97c}' | '\u{d7b0}'..='\u{d7fb}');
    let is_flag = matches!(letter, '\u{1f1e6}'..='\u{1f1ff}');
    letter != '\r' && !is_part && !is_flag && !joins_the_last(letter) && !joins_the_next(letter)
}
