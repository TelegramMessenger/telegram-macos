#![forbid(unsafe_code)]

mod addresses;
mod index;
mod properties;
mod sentences;
#[cfg(test)]
mod tests;
mod words;

pub use sentences::sentences;
pub use words::{Sample, Script, Word, Words, prepare};

use std::borrow::Cow;
use std::sync::OnceLock;
use telegram_characters::composed;

include!(concat!(env!("OUT_DIR"), "/models.rs"));

const MAX_MODEL_LANGUAGES: usize = 23;

static LATIN_PROBS: OnceLock<Box<[f64]>> = OnceLock::new();
static CYRILLIC_PROBS: OnceLock<Box<[f64]>> = OnceLock::new();
static ARABIC_PROBS: OnceLock<Box<[f64]>> = OnceLock::new();
static DEVANAGARI_PROBS: OnceLock<Box<[f64]>> = OnceLock::new();

fn build_pair_probs(model: &Model) -> Box<[f64]> {
    let n = model.languages.len();
    let mut table = vec![0.0; model.pairs.len()];
    for previous in 0..model.width {
        let openings = &model.openings[previous * n..][..n];
        for next in 0..model.width {
            let row = model.rows[previous * model.width + next] as usize;
            if row == 0 {
                continue;
            }
            let counts = &model.pairs[row * n..][..n];
            let prior = &model.letters[next * n..][..n];
            let dst = &mut table[row * n..][..n];
            for i in 0..n {
                dst[i] = (f64::from(counts[i]) + prior[i]) / f64::from(openings[i]);
            }
        }
    }
    table.into_boxed_slice()
}

type Listing = (u32, u16, u8, f64);

pub struct Model {
    pub languages: &'static [&'static str],
    keys: &'static str,
    offsets: &'static [u16],
    listings: &'static [Listing],
    width: usize,
    numbers: &'static [u8],
    rows: &'static [u16],
    pairs: &'static [u16],
    openings: &'static [u16],
    letters: &'static [f64],
}

pub(crate) fn is_composed_starter(c: char) -> bool {
    matches!(
        c as u32,
        0x00..=0x02FF
            | 0x0400..=0x0482
            | 0x048A..=0x052F
            | 0x0620..=0x064A
            | 0x066E..=0x066F
            | 0x0671..=0x06D5
            | 0x0904..=0x0939
            | 0x093D
            | 0x0950
            | 0x0960..=0x0961
            | 0x0971..=0x097F
            | 0x1E00..=0x1EFF
    )
}

pub(crate) fn is_devanagari_inert_mark(c: char) -> bool {
    matches!(c as u32, 0x0900..=0x0903 | 0x093E..=0x094D)
}

fn composed_key(word: &str) -> Cow<'_, str> {
    if word.is_ascii() || word.chars().all(|c| is_composed_starter(c) || is_devanagari_inert_mark(c)) {
        Cow::Borrowed(word)
    } else {
        composed(word)
    }
}

impl Model {
    fn pair_probs(&self) -> Option<&[f64]> {
        let slot = if std::ptr::eq(self, &LATIN) {
            &LATIN_PROBS
        } else if std::ptr::eq(self, &CYRILLIC) {
            &CYRILLIC_PROBS
        } else if std::ptr::eq(self, &ARABIC) {
            &ARABIC_PROBS
        } else if std::ptr::eq(self, &DEVANAGARI) {
            &DEVANAGARI_PROBS
        } else {
            return None;
        };
        Some(slot.get_or_init(|| build_pair_probs(self)))
    }

    fn entries_for_key<'a>(&'a self, key: &'a str) -> impl Iterator<Item = &'a Listing> {
        let key_bytes = key.as_bytes();
        let key_len = key_bytes.len();
        let bucket = index::bucket(key);
        let start = usize::from(self.offsets[bucket]);
        let end = usize::from(self.offsets[bucket + 1]);
        let keys = self.keys.as_bytes();
        self.listings[start..end].iter().filter(move |&&(offset, len, _, _)| {
            len as usize == key_len && &keys[offset as usize..][..key_len] == key_bytes
        })
    }

    fn entries<'a>(&'a self, word: &'a str) -> impl Iterator<Item = &'a Listing> {
        let key = composed_key(word);
        let key_len = key.len();
        let bucket = index::bucket(&key);
        let start = usize::from(self.offsets[bucket]);
        let end = usize::from(self.offsets[bucket + 1]);
        let keys = self.keys.as_bytes();
        self.listings[start..end].iter().filter(move |&&(offset, len, _, _)| {
            len as usize == key_len && &keys[offset as usize..][..key_len] == key.as_bytes()
        })
    }

    pub fn lists(&self, word: &str) -> bool {
        self.entries(word).next().is_some()
    }

    fn step_transition(
        &self,
        pair_probs: Option<&[f64]>,
        previous: usize,
        next: usize,
        n: usize,
        likelihoods: &mut [f64],
    ) {
        let row = self.rows[previous * self.width + next] as usize;
        if row != 0
            && let Some(table) = pair_probs
        {
            let probs = &table[row * n..][..n];
            for (value, &prob) in likelihoods.iter_mut().zip(probs) {
                *value *= prob;
            }
            return;
        }
        let prior = &self.letters[next * n..][..n];
        let openings = &self.openings[previous * n..][..n];
        if row == 0 {
            for ((value, &p), &o) in likelihoods.iter_mut().zip(prior).zip(openings) {
                *value *= p / f64::from(o);
            }
        } else {
            let counts = &self.pairs[row * n..][..n];
            for (((value, &c), &p), &o) in likelihoods.iter_mut().zip(counts).zip(prior).zip(openings) {
                *value *= (f64::from(c) + p) / f64::from(o);
            }
        }
    }

    #[inline(always)]
    fn step_fixed<const N: usize>(
        &self,
        table: &[f64],
        previous: usize,
        next: usize,
        likelihoods: &mut [f64; N],
    ) {
        let row = self.rows[previous * self.width + next] as usize;
        if row != 0 {
            let probs = &table[row * N..][..N];
            for i in 0..N {
                likelihoods[i] *= probs[i];
            }
            return;
        }
        let prior = &self.letters[next * N..][..N];
        let openings = &self.openings[previous * N..][..N];
        for i in 0..N {
            likelihoods[i] *= prior[i] / f64::from(openings[i]);
        }
    }

    fn probabilities_fixed<'a, const N: usize>(
        &self,
        table: &[f64],
        words: impl Iterator<Item = &'a str>,
        scores: &mut [f64],
    ) {
        const LISTED: f64 = 0.8;
        const BORROWED: f64 = 0.03;
        const TRUST: f64 = 0.65;
        let ln_26 = 26.0f64.ln();

        let scores = &mut scores[..N];
        scores.fill(0.0);
        let numbers = self.numbers;
        let fallback = self.width - 1;
        let mut likelihoods = [0.0f64; N];
        let mut unknown = 0.0;
        for word in words {
            likelihoods.fill(1.0);
            let mut previous = 0;
            let is_ascii = word.is_ascii();
            let length = if is_ascii {
                for &byte in word.as_bytes() {
                    let next = numbers.get(byte as usize).map_or(fallback, |&i| i as usize);
                    self.step_fixed(table, previous, next, &mut likelihoods);
                    previous = next;
                }
                self.step_fixed(table, previous, 0, &mut likelihoods);
                word.len() + 1
            } else {
                let mut length = 0usize;
                for letter in word.chars() {
                    let next = numbers.get(letter as usize).map_or(fallback, |&i| i as usize);
                    self.step_fixed(table, previous, next, &mut likelihoods);
                    previous = next;
                    length += 1;
                }
                let next = numbers.get(b' ' as usize).map_or(fallback, |&i| i as usize);
                self.step_fixed(table, previous, next, &mut likelihoods);
                length + 1
            };
            for value in &mut likelihoods {
                *value *= 1.0 - LISTED;
            }
            if is_ascii {
                for &(_, _, language, probability) in self.entries_for_key(word) {
                    likelihoods[language as usize] += probability * LISTED;
                }
            } else {
                for &(_, _, language, probability) in self.entries(word) {
                    likelihoods[language as usize] += probability * LISTED;
                }
            }
            let borrowed = likelihoods.iter().sum::<f64>() / N as f64 * BORROWED;
            for i in 0..N {
                scores[i] += (likelihoods[i] * (1.0 - BORROWED) + borrowed).ln();
            }
            unknown -= ln_26 * length as f64;
        }
        let best = scores.iter().copied().fold(unknown, f64::max);
        let mut sum = ((unknown - best) * TRUST).exp();
        for score in scores.iter_mut() {
            *score = ((*score - best) * TRUST).exp();
            sum += *score;
        }
        for score in scores.iter_mut() {
            *score /= sum;
        }
    }

    fn probabilities_into<'a>(&self, words: impl Iterator<Item = &'a str>, scores: &mut [f64]) {
        if let Some(table) = self.pair_probs() {
            match self.languages.len() {
                23 => return self.probabilities_fixed::<23>(table, words, scores),
                5 => return self.probabilities_fixed::<5>(table, words, scores),
                3 => return self.probabilities_fixed::<3>(table, words, scores),
                2 => return self.probabilities_fixed::<2>(table, words, scores),
                _ => {}
            }
        }
        const LISTED: f64 = 0.8;
        const BORROWED: f64 = 0.03;
        const TRUST: f64 = 0.65;
        let ln_26 = 26.0f64.ln();

        let n = self.languages.len();
        let scores = &mut scores[..n];
        scores.fill(0.0);
        let numbers = self.numbers;
        let fallback = self.width - 1;
        let mut likelihoods_buf = [0.0; MAX_MODEL_LANGUAGES];
        let likelihoods = &mut likelihoods_buf[..n];
        let mut unknown = 0.0;
        for word in words {
            likelihoods.fill(1.0);
            let mut previous = 0;
            let mut length = 0usize;
            for letter in word.chars().chain([' ']) {
                let next = numbers.get(letter as usize).map_or(fallback, |&i| i as usize);
                self.step_transition(None, previous, next, n, likelihoods);
                previous = next;
                length += 1;
            }
            for value in likelihoods.iter_mut() {
                *value *= 1.0 - LISTED;
            }
            for &(_, _, language, probability) in self.entries(word) {
                likelihoods[language as usize] += probability * LISTED;
            }
            let borrowed = likelihoods.iter().sum::<f64>() / n as f64 * BORROWED;
            for (score, value) in scores.iter_mut().zip(likelihoods.iter()) {
                *score += (value * (1.0 - BORROWED) + borrowed).ln();
            }
            unknown -= ln_26 * length as f64;
        }
        let best = scores.iter().copied().fold(unknown, f64::max);
        let mut sum = ((unknown - best) * TRUST).exp();
        for score in scores.iter_mut() {
            *score = ((*score - best) * TRUST).exp();
            sum += *score;
        }
        for score in scores.iter_mut() {
            *score /= sum;
        }
    }

    pub fn probabilities(&self, words: &[&str]) -> Vec<f64> {
        let mut scores = vec![0.0; self.languages.len()];
        self.probabilities_into(words.iter().copied(), &mut scores);
        scores
    }
}

fn han_probabilities<'a>(words: impl Iterator<Item = &'a str>) -> (f64, f64, f64) {
    let (mut simplified, mut traditional, mut japanese, mut total) = (0usize, 0usize, 0usize, 0usize);
    for word in words {
        for c in word.chars() {
            total += 1;
            if SIMPLIFIED_HAN.binary_search(&c).is_ok() {
                simplified += 1;
            }
            if TRADITIONAL_HAN.binary_search(&c).is_ok() {
                traditional += 1;
            }
            if JAPANESE_HAN.binary_search(&c).is_ok() {
                japanese += 1;
            }
        }
    }
    let evidence = |count: usize, strength: f64| strength.powi(count.min(5) as i32);
    let zh_hans = 0.62 * evidence(simplified, 20.0);
    let zh_hant = 0.33 * evidence(traditional, 20.0);
    let ja = 0.05 * evidence(traditional, 8.0) * evidence(japanese, 400.0) * 0.6f64.powf(total as f64);
    let sum = zh_hans + zh_hant + ja;
    (zh_hans / sum, zh_hant / sum, ja / sum)
}

fn add_part<'a>(
    script: Script,
    weight_int: usize,
    words: impl Iterator<Item = &'a str>,
    sum: f64,
    totals: &mut [f64; LANGUAGES.len()],
) {
    let weight = weight_int as f64;
    let cyrillic = LATIN.languages.len();
    let arabic = cyrillic + CYRILLIC.languages.len();
    let devanagari = arabic + ARABIC.languages.len();
    let single = devanagari + DEVANAGARI.languages.len();
    let ja = single + SINGLE_LANGUAGES.len();
    let zh_hans = ja + 1;
    let zh_hant = ja + 2;
    let mut scores = [0.0; MAX_MODEL_LANGUAGES];
    let share = |value: f64| value * weight * weight / sum;
    match script {
        Script::Latin => {
            LATIN.probabilities_into(words, &mut scores);
            for i in 0..LATIN.languages.len() {
                totals[i] += share(scores[i]);
            }
        }
        Script::Cyrillic => {
            CYRILLIC.probabilities_into(words, &mut scores);
            for i in 0..CYRILLIC.languages.len() {
                totals[cyrillic + i] += share(scores[i]);
            }
        }
        Script::Arabic => {
            ARABIC.probabilities_into(words, &mut scores);
            for i in 0..ARABIC.languages.len() {
                totals[arabic + i] += share(scores[i]);
            }
        }
        Script::Devanagari => {
            DEVANAGARI.probabilities_into(words, &mut scores);
            for i in 0..DEVANAGARI.languages.len() {
                totals[devanagari + i] += share(scores[i]);
            }
        }
        Script::Han => {
            let (hans, hant, jp) = han_probabilities(words);
            totals[zh_hans] += share(hans);
            totals[zh_hant] += share(hant);
            totals[ja] += share(jp);
        }
        Script::Kana => totals[ja] += share(1.0),
        Script::Bopomofo => totals[zh_hant] += share(1.0),
        Script::Single(code) => {
            if let Ok(pos) = SINGLE_LANGUAGES.binary_search(&code) {
                totals[single + pos] += share(if weight_int > 1 { 1.0 } else { 0.6 });
            }
        }
    }
}

pub fn hypotheses_into(sample: Sample<'_>, out: &mut [(usize, f64)]) -> usize {
    if out.is_empty() {
        return 0;
    }
    let prepared = prepare(sample);
    let Some(first) = prepared.words.first() else {
        return 0;
    };
    let mut totals = [0.0f64; LANGUAGES.len()];
    let first_script = first.script;
    if prepared.words.iter().all(|w| w.script == first_script) {
        let weight_int: usize = prepared.words.iter().map(|w| w.length).sum::<usize>() * first_script.weight();
        let sum = (weight_int as f64) * (weight_int as f64);
        let words = prepared.words.iter().map(|w| &prepared.text[w.range.clone()]);
        add_part(first_script, weight_int, words, sum, &mut totals);
    } else {
        let groups = prepared.groups();
        let sum: f64 = groups.iter().map(|&(_, w, _)| (w as f64) * (w as f64)).sum();
        if sum == 0.0 {
            return 0;
        }
        for (script, weight_int, list) in groups {
            if weight_int > 0 {
                add_part(script, weight_int, list.into_iter(), sum, &mut totals);
            }
        }
    }
    let mut kept = [(0usize, 0.0f64); LANGUAGES.len()];
    let mut count = 0;
    for (index, &value) in totals.iter().enumerate() {
        if value >= 0.01 {
            kept[count] = (index, value);
            count += 1;
        }
    }
    kept[..count].sort_unstable_by(|a, b| b.1.total_cmp(&a.1).then_with(|| LANGUAGES[a.0].cmp(LANGUAGES[b.0])));
    let take = count.min(out.len());
    out[..take].copy_from_slice(&kept[..take]);
    take
}
