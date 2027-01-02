#![forbid(unsafe_code)]

mod tables;

use std::borrow::Cow;

use tables::{APPLE_LETTERS, LINES, NEWER, SUBSTITUTIONS, WORDS};
use telegram_characters::{canonical, cluster_end};

const ASCII_LINE_COUNT: usize = 15;
const CYRILLIC_LINE_COUNT: usize = 4;

const fn make_sub_targets() -> [u32; 128] {
    let mut table = [0u32; 128];
    let mut i = 0;
    while i < SUBSTITUTIONS.len() {
        let (sign, letters) = SUBSTITUTIONS[i];
        let s = sign as usize;
        assert!(s < 128);
        let bytes = letters.as_bytes();
        let mut j = 0;
        while j < bytes.len() {
            let b = bytes[j];
            assert!(b >= b'a' && b <= b'z');
            table[s] |= 1u32 << (b - b'a');
            j += 1;
        }
        i += 1;
    }
    table
}

const fn cyrillic_slot_u32(code: u32) -> Option<usize> {
    if code >= 0x0430 && code <= 0x044F {
        Some((code - 0x0430) as usize)
    } else if code == 0x0451 {
        Some(32)
    } else {
        None
    }
}

const fn cyrillic_slot(ch: char) -> Option<usize> {
    cyrillic_slot_u32(ch as u32)
}

const fn decode_cyrillic_at(bytes: &[u8], pos: usize) -> (usize, usize) {
    let b0 = bytes[pos];
    let b1 = bytes[pos + 1];
    let code = ((b0 as u32 & 0x1F) << 6) | (b1 as u32 & 0x3F);
    match cyrillic_slot_u32(code) {
        Some(slot) => (slot, pos + 2),
        None => panic!("unexpected non-Cyrillic char"),
    }
}

const fn make_ascii_line_tables() -> ([u16; 128], [[i8; 128]; ASCII_LINE_COUNT]) {
    let mut mask = [0u16; 128];
    let mut pos = [[-1i8; 128]; ASCII_LINE_COUNT];
    let mut line = 0;
    while line < ASCII_LINE_COUNT {
        let bytes = LINES[line].as_bytes();
        let mut j = 0;
        while j < bytes.len() {
            let b = bytes[j] as usize;
            assert!(b < 128 && j < 128);
            mask[b] |= 1u16 << line;
            pos[line][b] = j as i8;
            j += 1;
        }
        line += 1;
    }
    (mask, pos)
}

const fn make_cyrillic_line_tables() -> ([u8; 33], [[i8; 33]; CYRILLIC_LINE_COUNT]) {
    assert!(LINES.len() == ASCII_LINE_COUNT + CYRILLIC_LINE_COUNT);
    let mut mask = [0u8; 33];
    let mut pos = [[-1i8; 33]; CYRILLIC_LINE_COUNT];
    let mut c_line = 0;
    while c_line < CYRILLIC_LINE_COUNT {
        let bytes = LINES[ASCII_LINE_COUNT + c_line].as_bytes();
        let mut byte_idx = 0;
        let mut char_idx = 0;
        while byte_idx < bytes.len() {
            let (slot, next) = decode_cyrillic_at(bytes, byte_idx);
            mask[slot] |= 1u8 << c_line;
            pos[c_line][slot] = char_idx as i8;
            byte_idx = next;
            char_idx += 1;
        }
        c_line += 1;
    }
    (mask, pos)
}

const fn make_line_lens() -> [usize; LINES.len()] {
    let mut lens = [0usize; LINES.len()];
    let mut line = 0;
    while line < LINES.len() {
        let bytes = LINES[line].as_bytes();
        let mut j = 0;
        let mut count = 0;
        while j < bytes.len() {
            if bytes[j] & 0xC0 != 0x80 {
                count += 1;
            }
            j += 1;
        }
        lens[line] = count;
        line += 1;
    }
    lens
}

const fn count_chars(bytes: &[u8]) -> usize {
    let mut j = 0;
    let mut count = 0;
    while j < bytes.len() {
        if bytes[j] & 0xC0 != 0x80 {
            count += 1;
        }
        j += 1;
    }
    count
}

struct WordTables {
    order: [u8; WORDS.len()],
    char_lens: [u8; WORDS.len()],
    ascii_buckets: [(u8, u8); 26],
    cyrillic_buckets: [(u8, u8); 33],
}

const fn make_word_tables() -> WordTables {
    assert!(WORDS.len() <= u8::MAX as usize);
    let mut order = [0u8; WORDS.len()];
    let mut char_lens = [0u8; WORDS.len()];
    let mut ascii_buckets = [(0u8, 0u8); 26];
    let mut cyrillic_buckets = [(0u8, 0u8); 33];
    let mut out = 0usize;

    let mut letter = 0usize;
    while letter < 26 {
        let start = out as u8;
        let target = b'a' + letter as u8;
        let mut i = 0;
        while i < WORDS.len() {
            let bytes = WORDS[i].as_bytes();
            if bytes[0] == target {
                order[out] = i as u8;
                out += 1;
            }
            i += 1;
        }
        ascii_buckets[letter] = (start, out as u8);
        letter += 1;
    }

    let mut slot = 0usize;
    while slot < 33 {
        let start = out as u8;
        let mut i = 0;
        while i < WORDS.len() {
            let bytes = WORDS[i].as_bytes();
            if bytes[0] >= 128 {
                let (w_slot, _) = decode_cyrillic_at(bytes, 0);
                if w_slot == slot {
                    order[out] = i as u8;
                    out += 1;
                }
            }
            i += 1;
        }
        cyrillic_buckets[slot] = (start, out as u8);
        slot += 1;
    }

    assert!(out == WORDS.len());
    let mut i = 0;
    while i < WORDS.len() {
        let len = count_chars(WORDS[i].as_bytes());
        assert!(len >= 4 && len <= u8::MAX as usize);
        char_lens[i] = len as u8;
        i += 1;
    }

    WordTables { order, char_lens, ascii_buckets, cyrillic_buckets }
}

const SUB_TARGETS: [u32; 128] = make_sub_targets();
const ASCII_LINE_TABLES: ([u16; 128], [[i8; 128]; ASCII_LINE_COUNT]) = make_ascii_line_tables();
const CYRILLIC_LINE_TABLES: ([u8; 33], [[i8; 33]; CYRILLIC_LINE_COUNT]) = make_cyrillic_line_tables();
const LINE_LEN: [usize; LINES.len()] = make_line_lens();
const WORD_TABLES: WordTables = make_word_tables();

#[inline]
fn ascii_bits(byte: u8) -> f64 {
    match byte {
        b'a'..=b'z' => 26f64.log2(),
        b'A'..=b'Z' => 26f64.log2() + 1.0,
        b'0'..=b'9' => 10f64.log2(),
        _ => 33f64.log2(),
    }
}

#[inline]
fn substitutes(same: &str, letter: char) -> bool {
    if let &[byte] = same.as_bytes()
        && letter.is_ascii_lowercase()
    {
        (SUB_TARGETS[usize::from(byte)] & (1u32 << (letter as u8 - b'a'))) != 0
    } else {
        false
    }
}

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
    let bytes = passcode.as_bytes();
    if passcode.is_ascii() && !bytes.contains(&b'\r') {
        return bits_ascii(bytes);
    }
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

fn bits_ascii(bytes: &[u8]) -> f64 {
    let (mut total, mut index) = (0.0, 0);
    while index < bytes.len() {
        match best_token_ascii(index, bytes) {
            Some(token)
                if token.bits < bytes[index..index + token.length].iter().fold(0.0, |sum, &b| sum + ascii_bits(b)) =>
            {
                total += token.bits;
                index += token.length;
            }
            _ => {
                total += ascii_bits(bytes[index]);
                index += 1;
            }
        }
    }
    total
}

fn best_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let candidates = [
        repeat_token_ascii(index, bytes),
        sequence_token_ascii(index, bytes),
        word_token_ascii(index, bytes),
        year_token_ascii(index, bytes),
        reference_token_ascii(index, bytes),
    ];
    candidates.into_iter().flatten().reduce(better)
}

fn repeat_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let first = bytes[index];
    let length = 1 + bytes[index + 1..].iter().take_while(|&&b| b == first).count();
    (length >= 3).then(|| Token { length, bits: ascii_bits(first) + (length as f64).log2() })
}

fn sequence_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let rest = &bytes[index..];
    if rest.len() < 3 {
        return None;
    }
    let first = rest[0].to_ascii_lowercase();
    let second = rest[1].to_ascii_lowercase();
    let mut mask = ASCII_LINE_TABLES.0[usize::from(first)] & ASCII_LINE_TABLES.0[usize::from(second)];
    if mask == 0 {
        return None;
    }
    let mut best: Option<Token> = None;
    while mask != 0 {
        let line = mask.trailing_zeros() as usize;
        mask &= mask - 1;
        let table = &ASCII_LINE_TABLES.1[line];
        let start = table[usize::from(first)];
        let mut previous = table[usize::from(second)];
        let step = previous - start;
        if step != 1 && step != -1 {
            continue;
        }
        let mut length = 2;
        while length < rest.len() {
            let next = table[usize::from(rest[length].to_ascii_lowercase())];
            if next < 0 || next - previous != step {
                break;
            }
            previous = next;
            length += 1;
        }
        if length >= 3 {
            let shifted = if rest[..length].iter().any(|b| b.is_ascii_uppercase()) { 1.0 } else { 0.0 };
            let reversed = if step < 0 { 1.0 } else { 0.0 };
            let bits = (LINE_LEN[line] as f64).log2() + (length as f64).log2() + reversed + shifted;
            let candidate = Token { length, bits };
            best = Some(match best {
                Some(current) => better(current, candidate),
                None => candidate,
            });
        }
    }
    best
}

fn check_word_bucket_ascii(
    bucket: (u8, u8),
    rest: &[u8],
    best: &mut Option<(usize, usize, f64)>,
) {
    let (start, end) = (usize::from(bucket.0), usize::from(bucket.1));
    'words: for &idx_u8 in &WORD_TABLES.order[start..end] {
        let idx = usize::from(idx_u8);
        let wlen = usize::from(WORD_TABLES.char_lens[idx]);
        if wlen > rest.len() {
            continue;
        }
        if let Some(&(best_len, best_idx, _)) = best.as_ref()
            && (wlen < best_len || (wlen == best_len && idx >= best_idx))
        {
            continue;
        }
        let word = WORDS[idx].as_bytes();
        let mut substituted = 0usize;
        let mut shifted = false;
        for (&wb, &cb) in word.iter().zip(rest) {
            let lower = cb.to_ascii_lowercase();
            if lower == wb {
                shifted |= cb.is_ascii_uppercase();
            } else if wb.is_ascii_lowercase() && (SUB_TARGETS[usize::from(cb)] & (1u32 << (wb - b'a'))) != 0 {
                substituted += 1;
            } else {
                continue 'words;
            }
        }
        let bits = (WORDS.len() as f64).log2() + if shifted { 1.0 } else { 0.0 } + substituted as f64;
        *best = Some((wlen, idx, bits));
    }
}

fn word_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let rest = &bytes[index..];
    if rest.len() < 4 {
        return None;
    }
    let first = rest[0];
    let lower = first.to_ascii_lowercase();
    let mut best: Option<(usize, usize, f64)> = None;
    if lower.is_ascii_lowercase() {
        check_word_bucket_ascii(WORD_TABLES.ascii_buckets[usize::from(lower - b'a')], rest, &mut best);
    } else {
        let mut mask = SUB_TARGETS[usize::from(first)];
        while mask != 0 {
            let letter = mask.trailing_zeros() as usize;
            mask &= mask - 1;
            check_word_bucket_ascii(WORD_TABLES.ascii_buckets[letter], rest, &mut best);
        }
    }
    best.map(|(length, _, bits)| Token { length, bits })
}

fn year_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let &[c0, c1, c2, c3] = bytes.get(index..index + 4)? else { return None };
    let is_century = (c0 == b'1' && c1 == b'9') || (c0 == b'2' && c1 == b'0');
    (is_century && c2.is_ascii_digit() && c3.is_ascii_digit()).then(|| Token { length: 4, bits: 200f64.log2() })
}

fn reference_token_ascii(index: usize, bytes: &[u8]) -> Option<Token> {
    let rest = &bytes[index..];
    if index == 0 || rest.len() < 3 {
        return None;
    }
    let (b0, b1, b2) = (rest[0], rest[1], rest[2]);
    let mut longest = 0usize;
    for start in 0..index {
        if bytes[start] != b0 || bytes[start + 1] != b1 || bytes[start + 2] != b2 {
            continue;
        }
        if longest >= 3 && bytes[start + longest] != rest[longest] {
            continue;
        }
        let mut len = 3;
        while len < rest.len() && bytes[start + len] == rest[len] {
            len += 1;
        }
        if len > longest {
            longest = len;
            if longest == rest.len() {
                break;
            }
        }
    }
    (longest >= 3).then(|| Token { length: longest, bits: 2f64.max((index as f64).log2() + (longest as f64).log2()) })
}

fn characters(text: &str) -> Vec<Character<'_>> {
    let mut characters = Vec::with_capacity(text.len());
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
            let letter = Some(char::from(byte.to_ascii_lowercase()));
            return Self { same: text.into(), letter, bits: ascii_bits(byte), uppercase: byte.is_ascii_uppercase() };
        }
        if text.len() == 2
            && let Some(ch) = text.chars().next()
        {
            match ch {
                'а'..='и' | 'к'..='я' => {
                    return Self { same: Cow::Borrowed(text), letter: Some(ch), bits: 33f64.log2(), uppercase: false };
                }
                'А'..='И' | 'К'..='Я' => {
                    let lower = char::from_u32(ch as u32 + 0x20);
                    return Self { same: Cow::Borrowed(text), letter: lower, bits: 33f64.log2() + 1.0, uppercase: true };
                }
                _ => {}
            }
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
    let (Some(first_ch), Some(second_ch)) = (first.letter, second.letter) else { return None };
    let mut best: Option<Token> = None;
    if first_ch.is_ascii() && second_ch.is_ascii() {
        let f = first_ch as usize;
        let s = second_ch as usize;
        let mut mask = ASCII_LINE_TABLES.0[f] & ASCII_LINE_TABLES.0[s];
        while mask != 0 {
            let line = mask.trailing_zeros() as usize;
            mask &= mask - 1;
            let table = &ASCII_LINE_TABLES.1[line];
            let start = table[f];
            let mut previous = table[s];
            let step = previous - start;
            if step != 1 && step != -1 {
                continue;
            }
            let mut length = 2;
            while let Some(next_ch) = rest.get(length).and_then(|c| c.letter) {
                if !next_ch.is_ascii() {
                    break;
                }
                let next = table[next_ch as usize];
                if next < 0 || next - previous != step {
                    break;
                }
                previous = next;
                length += 1;
            }
            if length >= 3 {
                let shifted = if rest[..length].iter().any(|c| c.uppercase) { 1.0 } else { 0.0 };
                let reversed = if step < 0 { 1.0 } else { 0.0 };
                let bits = (LINE_LEN[line] as f64).log2() + (length as f64).log2() + reversed + shifted;
                let candidate = Token { length, bits };
                best = Some(match best {
                    Some(current) => better(current, candidate),
                    None => candidate,
                });
            }
        }
        return best;
    }
    if let (Some(f), Some(s)) = (cyrillic_slot(first_ch), cyrillic_slot(second_ch)) {
        let mut mask = CYRILLIC_LINE_TABLES.0[f] & CYRILLIC_LINE_TABLES.0[s];
        while mask != 0 {
            let c_line = mask.trailing_zeros() as usize;
            mask &= mask - 1;
            let line = ASCII_LINE_COUNT + c_line;
            let table = &CYRILLIC_LINE_TABLES.1[c_line];
            let start = table[f];
            let mut previous = table[s];
            let step = previous - start;
            if step != 1 && step != -1 {
                continue;
            }
            let mut length = 2;
            while let Some(next_slot) = rest.get(length).and_then(|c| c.letter).and_then(cyrillic_slot) {
                let next = table[next_slot];
                if next < 0 || next - previous != step {
                    break;
                }
                previous = next;
                length += 1;
            }
            if length >= 3 {
                let shifted = if rest[..length].iter().any(|c| c.uppercase) { 1.0 } else { 0.0 };
                let reversed = if step < 0 { 1.0 } else { 0.0 };
                let bits = (LINE_LEN[line] as f64).log2() + (length as f64).log2() + reversed + shifted;
                let candidate = Token { length, bits };
                best = Some(match best {
                    Some(current) => better(current, candidate),
                    None => candidate,
                });
            }
        }
    }
    best
}

fn check_word_bucket(
    bucket: (u8, u8),
    rest: &[Character],
    best: &mut Option<(usize, usize, f64)>,
) {
    let (start, end) = (usize::from(bucket.0), usize::from(bucket.1));
    'words: for &idx_u8 in &WORD_TABLES.order[start..end] {
        let idx = usize::from(idx_u8);
        let wlen = usize::from(WORD_TABLES.char_lens[idx]);
        if wlen > rest.len() {
            continue;
        }
        if let Some(&(best_len, best_idx, _)) = best.as_ref()
            && (wlen < best_len || (wlen == best_len && idx >= best_idx))
        {
            continue;
        }
        let mut substituted = 0usize;
        let mut length = 0usize;
        for letter in WORDS[idx].chars() {
            let c = &rest[length];
            length += 1;
            if c.letter == Some(letter) {
                continue;
            }
            if substitutes(&c.same, letter) {
                substituted += 1;
            } else {
                continue 'words;
            }
        }
        let shifted = if rest[..length].iter().any(|c| c.uppercase) { 1.0 } else { 0.0 };
        let bits = (WORDS.len() as f64).log2() + shifted + substituted as f64;
        *best = Some((wlen, idx, bits));
    }
}

fn word_token(index: usize, characters: &[Character]) -> Option<Token> {
    let rest = &characters[index..];
    if rest.len() < 4 {
        return None;
    }
    let first = &rest[0];
    let mut best: Option<(usize, usize, f64)> = None;
    if let Some(letter) = first.letter {
        if letter.is_ascii_lowercase() {
            check_word_bucket(WORD_TABLES.ascii_buckets[usize::from(letter as u8 - b'a')], rest, &mut best);
        } else if let Some(slot) = cyrillic_slot(letter) {
            check_word_bucket(WORD_TABLES.cyrillic_buckets[slot], rest, &mut best);
        }
    }
    if let &[byte] = first.same.as_bytes() {
        let mut mask = SUB_TARGETS[usize::from(byte)];
        while mask != 0 {
            let letter = mask.trailing_zeros() as usize;
            mask &= mask - 1;
            check_word_bucket(WORD_TABLES.ascii_buckets[letter], rest, &mut best);
        }
    }
    best.map(|(length, _, bits)| Token { length, bits })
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
    if index == 0 || rest.len() < 3 {
        return None;
    }
    let (s0, s1, s2) = (&rest[0].same, &rest[1].same, &rest[2].same);
    let mut longest = 0usize;
    for start in 0..index {
        if characters[start].same != *s0
            || characters[start + 1].same != *s1
            || characters[start + 2].same != *s2
        {
            continue;
        }
        if longest >= 3 && characters[start + longest].same != rest[longest].same {
            continue;
        }
        let mut len = 3;
        while len < rest.len() && characters[start + len].same == rest[len].same {
            len += 1;
        }
        if len > longest {
            longest = len;
            if longest == rest.len() {
                break;
            }
        }
    }
    (longest >= 3).then(|| Token { length: longest, bits: 2f64.max((index as f64).log2() + (longest as f64).log2()) })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bits_general(passcode: &str) -> f64 {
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

    #[test]
    fn trustno_digit_suffix_matches_general_path() {
        for input in ["trustno1", "trustno2", "trustno!", "trustnoa", "TRUSTNO2", "trustno2xyz"] {
            assert_eq!(bits_ascii(input.as_bytes()).to_bits(), bits_general(input).to_bits(), "{input}");
            assert_eq!(bits(input).to_bits(), bits_general(input).to_bits(), "{input}");
        }
    }
}
