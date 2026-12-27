#![forbid(unsafe_code)]

#[path = "src/index.rs"]
mod index;

use std::collections::HashSet;
use std::env;
use std::fmt::Write;
use std::fs;
use std::path::Path;
use telegram_characters::canonical;

const SOURCE: &str = "../../packages/PlatformServices/Sources/PlatformServices/LanguageWords.swift";

fn main() {
    println!("cargo:rerun-if-changed={SOURCE}");
    let source = fs::read_to_string(SOURCE).unwrap();
    let mut output = String::new();
    for script in ["latin", "cyrillic", "arabic", "devanagari"] {
        let header = format!("static let {script}: [(language: String, words: String)] = [");
        let (_, section) = source.split_once(&header).expect("missing language list");
        let (body, _) = section.split_once(']').expect("unterminated language list");
        let lists: Vec<_> = body
            .trim()
            .lines()
            .map(|line| {
                let tuple = line.trim().strip_prefix("(\"").unwrap().strip_suffix("\"),").unwrap();
                assert!(!tuple.contains('\\'), "expected literal language words");
                tuple.split_once("\", \"").unwrap()
            })
            .collect();
        write_model(&mut output, &script.to_uppercase(), &lists);
    }
    fs::write(Path::new(&env::var_os("OUT_DIR").unwrap()).join("models.rs"), output).unwrap();
}

fn write_model(output: &mut String, name: &str, lists: &[(&str, &str)]) {
    const PAIR_SMOOTHING: usize = 80;
    const LETTER_SMOOTHING: f64 = 0.5;

    let n = lists.len();
    let mut alphabet = vec![' '];
    let mut entries = Vec::new();
    let mut texts = Vec::new();
    for (language, &(_, list)) in lists.iter().enumerate() {
        let words: Vec<_> = list.split_ascii_whitespace().collect();
        let rank = |i: usize| 1.0 / (i as f64 + 6.0);
        let sum: f64 = (0..words.len()).map(rank).sum();
        let originals: HashSet<_> = words.iter().map(|word| canonical(word)).collect();
        let mut text = vec![0];
        for (i, word) in words.iter().enumerate() {
            let probability = rank(i) / sum;
            entries.push((canonical(word).into_owned(), language, probability));
            let plain: String = word.chars().map(without_accent).collect();
            let key = canonical(&plain);
            if !originals.contains(&key) {
                entries.push((key.into_owned(), language, probability));
            }
            for letter in word.chars() {
                let index = alphabet.iter().position(|&c| c == letter).unwrap_or_else(|| {
                    alphabet.push(letter);
                    alphabet.len() - 1
                });
                text.push(index);
            }
            text.push(0);
        }
        texts.push(text);
    }
    entries.sort_by_key(|(word, _, _)| index::bucket(word));
    let offsets: Vec<_> = (0..=index::BUCKETS)
        .map(|bucket| entries.partition_point(|(word, _, _)| index::bucket(word) < bucket))
        .collect();
    let mut keys = String::new();
    let mut listings = Vec::new();
    for (word, language, probability) in entries {
        let start = keys.len();
        keys.push_str(&word);
        listings.push((start, word.len(), language, probability));
    }

    let width = alphabet.len() + 1;
    let mut numbers = vec![width - 1; *alphabet.iter().max().unwrap() as usize + 1];
    for (i, &letter) in alphabet.iter().enumerate() {
        numbers[letter as usize] = i;
    }
    let mut rows = vec![0; width * width];
    let mut pairs = vec![0usize; n];
    let mut openings = vec![PAIR_SMOOTHING; width * n];
    let mut letters = vec![LETTER_SMOOTHING; width * n];
    for (language, text) in texts.iter().enumerate() {
        for pair in text.windows(2) {
            let row = &mut rows[pair[0] * width + pair[1]];
            if *row == 0 {
                *row = pairs.len() / n;
                pairs.resize(pairs.len() + n, 0);
            }
            pairs[*row * n + language] += 1;
            openings[pair[0] * n + language] += 1;
            letters[pair[1] * n + language] += 1.0;
        }
        let total = (text.len() - 1) as f64 + LETTER_SMOOTHING * width as f64;
        for value in letters[language..].iter_mut().step_by(n) {
            *value = *value / total * PAIR_SMOOTHING as f64;
        }
    }
    let languages: Vec<_> = lists.iter().map(|&(code, _)| code).collect();
    writeln!(
        output,
        "pub static {name}: Model = Model {{
        languages: &{languages:?}, keys: {keys:?}, offsets: &{offsets:?}, listings: &{listings:?},
        width: {width}, numbers: &{numbers:?}, rows: &{rows:?}, pairs: &{pairs:?},
        openings: &{openings:?}, letters: &{letters:?}
    }};"
    )
    .unwrap();
}

fn without_accent(letter: char) -> String {
    match letter {
        'ł' => "l".into(),
        'đ' | 'ð' => "d".into(),
        'ı' => "i".into(),
        'ø' => "o".into(),
        'æ' => "ae".into(),
        'ß' => "ss".into(),
        'ё' => "е".into(),
        '\u{c0}'..='\u{2af}' | '\u{1e00}'..='\u{1eff}' => canonical(&letter.to_string()).chars().take(1).collect(),
        _ => letter.to_string(),
    }
}
