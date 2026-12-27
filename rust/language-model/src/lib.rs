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

use telegram_characters::canonical;

include!(concat!(env!("OUT_DIR"), "/models.rs"));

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

impl Model {
    fn entries<'a>(&'a self, word: &'a str) -> impl Iterator<Item = &'a Listing> {
        let key = canonical(word);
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

    pub fn probabilities(&self, words: &[&str]) -> Vec<f64> {
        const LISTED: f64 = 0.8;
        const BORROWED: f64 = 0.03;
        const TRUST: f64 = 0.65;

        let n = self.languages.len();
        let mut scores = vec![0.0; n];
        let mut likelihoods = vec![0.0; n];
        let mut unknown = 0.0;
        for &word in words {
            likelihoods.fill(1.0);
            let mut previous = 0;
            let mut length = 0usize;
            for letter in word.chars().chain([' ']) {
                let next = self.numbers.get(letter as usize).map_or(self.width - 1, |&i| i as usize);
                let row = self.rows[previous * self.width + next] as usize * n;
                let counts = &self.pairs[row..][..n];
                let prior = &self.letters[next * n..][..n];
                let openings = &self.openings[previous * n..][..n];
                for i in 0..n {
                    likelihoods[i] *= (f64::from(counts[i]) + prior[i]) / f64::from(openings[i]);
                }
                previous = next;
                length += 1;
            }
            for value in &mut likelihoods {
                *value *= 1.0 - LISTED;
            }
            for &(_, _, language, probability) in self.entries(word) {
                likelihoods[language as usize] += probability * LISTED;
            }
            let borrowed = likelihoods.iter().sum::<f64>() / n as f64 * BORROWED;
            for (score, value) in scores.iter_mut().zip(&likelihoods) {
                *score += (value * (1.0 - BORROWED) + borrowed).ln();
            }
            unknown -= 26.0f64.ln() * length as f64;
        }
        let best = scores.iter().copied().fold(unknown, f64::max);
        let mut sum = ((unknown - best) * TRUST).exp();
        for score in &mut scores {
            *score = ((*score - best) * TRUST).exp();
            sum += *score;
        }
        for score in &mut scores {
            *score /= sum;
        }
        scores
    }
}
