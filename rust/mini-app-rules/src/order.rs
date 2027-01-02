const SYMBOLS: &[u8] = b"\t\n\x0b\x0c\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

const SYMBOL_RANK: [i8; 128] = {
    let mut table = [-1i8; 128];
    let mut i = 0;
    while i < SYMBOLS.len() {
        table[SYMBOLS[i] as usize] = i as i8;
        i += 1;
    }
    table
};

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
            let bytes = self.0.as_bytes();
            let &first_byte = bytes.first()?;
            #[cfg(test)]
            STEPS.set(STEPS.get() + 1);
            if first_byte < 128 {
                if first_byte.is_ascii_digit() {
                    let mut end = 1;
                    while end < bytes.len() && bytes[end].is_ascii_digit() {
                        end += 1;
                    }
                    let (run, rest) = self.0.split_at(end);
                    self.0 = rest;
                    let mut nz = 0;
                    while nz < run.len() && run.as_bytes()[nz] == b'0' {
                        nz += 1;
                    }
                    let value = &run[nz..];
                    return Some((Unit::Digits(value.len(), value), nz));
                }
                self.0 = &self.0[1..];
                let rank = SYMBOL_RANK[usize::from(first_byte)];
                if rank >= 0 {
                    return Some((Unit::Symbol(rank as usize), 0));
                }
                if first_byte >= 0x20 && first_byte != 0x7f {
                    let lower = first_byte.to_ascii_lowercase();
                    return Some((Unit::Letter(char::from(lower)), usize::from(first_byte.is_ascii_uppercase())));
                }
            } else {
                let first = self.0.chars().next()?;
                self.0 = &self.0[first.len_utf8()..];
                return Some((Unit::Letter(first), 0));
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
    let mut units = Vec::with_capacity(text.len());
    let mut variants = Vec::with_capacity(text.len());
    for (unit, variant) in Units(text) {
        units.push(unit);
        variants.push(variant);
    }
    Key { units, variants, text }
}

#[cfg(test)]
thread_local! {
    pub static STEPS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// The order of `key(left)` and `key(right)`, found without building either key.
pub fn compare(left: &str, right: &str) -> std::cmp::Ordering {
    use std::cmp::Ordering;
    let (mut left_units, mut right_units) = (Units(left), Units(right));
    let mut variants = Ordering::Equal;
    loop {
        match (left_units.next(), right_units.next()) {
            (None, None) => return variants.then_with(|| left.cmp(right)),
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
            (Some((a, a_variant)), Some((b, b_variant))) => {
                let order = a.cmp(&b);
                if order != Ordering::Equal {
                    return order;
                }
                if variants == Ordering::Equal {
                    variants = a_variant.cmp(&b_variant);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn comparing_keys_agrees_with_building_them() {
        let parts = ["a", "B", "b", "10", "9", "09", "\u{e9}", "e\u{301}", "z/y", "a b", "A", "_x", "\u{65e5}", "", "\n", "7", "007"];
        let mut words = Vec::new();
        for first in parts {
            for second in parts {
                words.push(format!("{first}{second}"));
                words.push(format!("{first}{second}{first}"));
            }
        }
        for left in &words {
            for right in &words {
                assert_eq!(compare(left, right), key(left).cmp(&key(right)), "{left:?} against {right:?}");
            }
        }
    }
}
