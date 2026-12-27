use std::collections::HashMap;

use telegram_characters::canonical;

use crate::letters::{is_in_an_anchor, lowercase};

#[derive(Default)]
pub(crate) struct Anchors {
    suffixes: HashMap<String, u32>,
}

impl Anchors {
    pub(crate) fn add(&mut self, heading: &str) -> Option<String> {
        let mut name = lowercase(heading);
        name.retain(|letter| letter == ' ' || is_in_an_anchor(letter));
        let name = name.replace(' ', "-");
        if name.is_empty() {
            return None;
        }
        let key = canonical(&name).into_owned();
        let Some(mut suffix) = self.suffixes.get(&key).copied() else {
            self.suffixes.insert(key, 0);
            return Some(name);
        };
        let free = loop {
            suffix += 1;
            let key = format!("{key}-{suffix}");
            if !self.suffixes.contains_key(&key) {
                break key;
            }
        };
        self.suffixes.insert(key, suffix);
        self.suffixes.insert(free, 0);
        Some(format!("{name}-{suffix}"))
    }
}
