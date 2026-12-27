const SYMBOLS: &str = "\t\n\u{b}\u{c}\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

#[derive(PartialEq, Eq, PartialOrd, Ord)]
pub enum Unit<'a> {
    Symbol(usize),
    Digits(usize, &'a str),
    Letter(char),
}

struct Units<'a>(&'a str);

impl<'a> Iterator for Units<'a> {
    type Item = (Unit<'a>, usize);

    fn next(&mut self) -> Option<Self::Item> {
        loop {
            let first = self.0.chars().next()?;
            #[cfg(test)]
            STEPS.set(STEPS.get() + 1);
            if first.is_ascii_digit() {
                let end = self.0.find(|c: char| !c.is_ascii_digit()).unwrap_or(self.0.len());
                let (run, rest) = self.0.split_at(end);
                self.0 = rest;
                let value = run.trim_start_matches('0');
                return Some((Unit::Digits(value.len(), value), run.len() - value.len()));
            }
            self.0 = &self.0[first.len_utf8()..];
            if let Some(rank) = SYMBOLS.find(first) {
                return Some((Unit::Symbol(rank), 0));
            }
            if !first.is_ascii_control() {
                return Some((Unit::Letter(first.to_ascii_lowercase()), usize::from(first.is_ascii_uppercase())));
            }
        }
    }
}

#[derive(PartialEq, Eq, PartialOrd, Ord)]
pub struct Key<'a> {
    units: Vec<Unit<'a>>,
    variants: Vec<usize>,
    text: &'a str,
}

pub fn key(text: &str) -> Key<'_> {
    let (units, variants) = Units(text).unzip();
    Key { units, variants, text }
}

#[cfg(test)]
thread_local! {
    pub static STEPS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}
