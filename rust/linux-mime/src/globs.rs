use super::{lines, valid_type};
use std::cmp::Reverse;
use std::collections::{HashMap, HashSet};
use telegram_characters::{canonical, cluster_end, is_same};

struct Rule {
    mime: String,
    weight: u8,
    exact: Option<String>,
    directory: usize,
}

#[derive(Default)]
pub(super) struct Globs {
    rules: HashMap<String, Vec<Rule>>,
    extensions: HashMap<String, (u8, String)>,
    lengths: HashSet<usize>,
}

fn lowercased(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    let mut lower = String::with_capacity(text.len());
    for letter in text.chars() {
        if letter.is_ascii() {
            lower.push(letter.to_ascii_lowercase());
        } else {
            lower.extend(letter.to_lowercase());
        }
    }
    lower
}

fn folded(text: &str) -> String {
    let lower = lowercased(text);
    if lower.is_ascii() { lower } else { canonical(&lower).into_owned() }
}

fn characters(text: &str) -> impl Iterator<Item = (usize, &str)> {
    let ascii = text.is_ascii() && !text.contains("\r\n");
    let mut at = 0;
    std::iter::from_fn(move || {
        if at == text.len() {
            return None;
        }
        let start = at;
        at = if ascii { start + 1 } else { cluster_end(text, start) };
        Some((start, &text[start..at]))
    })
}

impl Globs {
    pub(super) fn read(&mut self, data: &[u8], directory: usize, deleted: &mut HashSet<String>) {
        let mut removed = Vec::new();
        for line in lines(&String::from_utf8_lossy(data)) {
            if line.starts_with('#') {
                continue;
            }
            let mut fields = line.split(':');
            let (Some(weight), Some(mime), Some(pattern)) = (fields.next(), fields.next(), fields.next()) else {
                continue;
            };
            let Ok(weight @ 0..=100) = weight.parse::<i64>() else {
                continue;
            };
            let weight = weight as u8;
            let mime = mime.to_lowercase();
            if !valid_type(&mime) || deleted.contains(&mime) {
                continue;
            }
            if pattern == "__NOGLOBS__" {
                removed.push(mime);
                continue;
            }
            let suffix = pattern.strip_prefix('*').filter(|_| cluster_end(pattern, 0) == 1);
            let body = suffix.unwrap_or(pattern);
            if body.is_empty()
                || pattern == "*."
                || characters(body).any(|(_, ch)| matches!(ch, "*" | "?" | "[" | "\\" | "/"))
            {
                continue;
            }
            let sensitive = fields.next().is_some_and(|flags| flags.split(',').any(|flag| flag == "cs"));
            if let Some(value) = suffix {
                if let Some(ext) = value.strip_prefix('.').filter(|_| cluster_end(value, 0) == 1) {
                    let ext = if sensitive { ext.to_owned() } else { lowercased(ext) };
                    let named = ext.len() <= 4 && mime.split_once('/').is_some_and(|(_, subtype)| subtype == ext);
                    if self.extensions.get(&mime).is_none_or(|(old, _)| *old < weight || (*old == weight && named)) {
                        self.extensions.insert(mime.clone(), (weight, ext));
                    }
                } else {
                    self.lengths.insert(characters(value).count());
                }
            }
            let exact = sensitive.then(|| pattern.to_owned());
            self.rules.entry(folded(pattern)).or_default().push(Rule { mime, weight, exact, directory });
        }
        deleted.extend(removed);
    }

    pub(super) fn find(&self, name: &str, literal: bool) -> Option<&str> {
        if name.len() > 260 {
            return None;
        }
        let ascii = name.is_ascii() && !name.contains("\r\n");
        let mut best = None;
        let mut result = None;
        let mut key = String::new();
        let mut consider = |star: bool, text: &str| {
            let length = usize::from(star) + text.len();
            let rules = if text.is_ascii() {
                key.clear();
                key.push_str(if star { "*" } else { "" });
                key.push_str(text);
                key.make_ascii_lowercase();
                self.rules.get(&key)
            } else {
                let pattern = if star { format!("*{text}") } else { text.to_owned() };
                self.rules.get(&folded(&pattern))
            };
            let Some(rules) = rules else {
                return false;
            };
            let mut matched = false;
            for rule in rules {
                if let Some(exact) = &rule.exact {
                    let is_equal = if star { is_same(exact, &format!("*{text}")) } else { is_same(exact, text) };
                    if !is_equal {
                        continue;
                    }
                }
                matched = true;
                let rank = (rule.weight, length, rule.exact.is_some(), Reverse(rule.directory));
                if Some(rank) > best {
                    best = Some(rank);
                    result = Some(rule.mime.as_str());
                } else if Some(rank) == best && result != Some(rule.mime.as_str()) {
                    result = None;
                }
            }
            matched
        };
        if literal && !name.contains('*') && consider(false, name) {
            return result;
        }
        if ascii {
            let bytes = name.as_bytes();
            let mut from = 0;
            while let Some(dot) = bytes[from..].iter().position(|&byte| byte == b'.') {
                let index = from + dot;
                consider(true, &name[index..]);
                from = index + 1;
            }
            if literal {
                for length in &self.lengths {
                    consider(true, &name[name.len().saturating_sub(*length)..]);
                }
            }
            return result;
        }
        let mut starts = Vec::new();
        for (index, ch) in characters(name) {
            if ch == "." {
                consider(true, &name[index..]);
            }
            if literal && !self.lengths.is_empty() {
                starts.push(index);
            }
        }
        if literal {
            for length in &self.lengths {
                let start = starts.get(starts.len().saturating_sub(*length)).copied().unwrap_or(0);
                consider(true, &name[start..]);
            }
        }
        result
    }

    pub(super) fn extension(&self, mime: &str) -> Option<&str> {
        Some(&self.extensions.get(mime)?.1)
    }
}
