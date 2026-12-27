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
use telegram_characters::composed;

include!(concat!(env!("OUT_DIR"), "/models.rs"));

const MAX_MODEL_LANGUAGES: usize = 23;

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
    fn entries<'a>(&'a self, word: &'a str) -> impl Iterator<Item = &'a Listing> {
        let key = composed_key(word);
        let bucket = index::bucket(&key);
        let start = usize::from(self.offsets[bucket]);
        let end = usize::from(self.offsets[bucket + 1]);
        self.listings[start..end].iter().filter(move |&&(start, len, _, _)| {
            &self.keys.as_bytes()[start as usize..][..len as usize] == key.as_bytes()
        })
    }

    pub fn lists(&self, word: &str) -> bool {
        self.entries(word).next().is_some()
    }

    fn probabilities_into<'a>(&self, words: impl Iterator<Item = &'a str>, scores: &mut [f64]) {
        const LISTED: f64 = 0.8;
        const BORROWED: f64 = 0.03;
        const TRUST: f64 = 0.65;

        let n = self.languages.len();
        let scores = &mut scores[..n];
        scores.fill(0.0);
        let mut likelihoods_buf = [0.0; MAX_MODEL_LANGUAGES];
        let likelihoods = &mut likelihoods_buf[..n];
        let mut unknown = 0.0;
        for word in words {
            likelihoods.fill(1.0);
            let mut previous = 0;
            let mut length = 0usize;
            for letter in word.chars().chain([' ']) {
                let next = self.numbers.get(letter as usize).map_or(self.width - 1, |&i| i as usize);
                let row = self.rows[previous * self.width + next] as usize;
                let prior = &self.letters[next * n..][..n];
                let openings = &self.openings[previous * n..][..n];
                if row == 0 {
                    for i in 0..n {
                        likelihoods[i] *= prior[i] / f64::from(openings[i]);
                    }
                } else {
                    let counts = &self.pairs[row * n..][..n];
                    for i in 0..n {
                        likelihoods[i] *= (f64::from(counts[i]) + prior[i]) / f64::from(openings[i]);
                    }
                }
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
            unknown -= 26.0f64.ln() * length as f64;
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
