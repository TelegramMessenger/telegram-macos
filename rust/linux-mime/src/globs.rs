use super::{QuickMap, QuickSet, estimate_entries, for_each_line, lowercase_into, valid_type};
use std::cmp::Reverse;
use telegram_characters::{canonical, cluster_end, is_same};

const MAX_NAME: usize = 260;
const NONE: u32 = u32::MAX;

struct Rule {
    mime: u32,
    directory: u32,
    next: u32,
    exact: u32,
    weight: u8,
}

#[derive(Default)]
pub(super) struct Globs {
    mimes: Vec<String>,
    mime_ids: QuickMap<Box<str>, u32>,
    extensions: Vec<Option<(u8, String)>>,
    exacts: Vec<String>,
    rules: Vec<Rule>,
    literal_rules: QuickMap<Box<[u8]>, u32>,
    suffix_rules: QuickMap<Box<[u8]>, u32>,
    literal_lens: [u64; 5],
    nondot_last: [u64; 4],
    lengths: Vec<usize>,
    has_long_suffix: bool,
    has_combined_star: bool,
    has_nonascii_nondot: bool,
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

#[inline]
fn scan_ascii(bytes: &[u8]) -> (bool, bool, bool, bool, bool) {
    let mut has_upper = false;
    let mut has_star = false;
    let mut has_dot = false;
    let mut has_crlf = false;
    let mut prev = 0u8;
    for &b in bytes {
        if b >= 0x80 {
            return (false, false, false, false, false);
        }
        has_upper |= b.is_ascii_uppercase();
        has_star |= b == b'*';
        has_dot |= b == b'.';
        has_crlf |= prev == b'\r' && b == b'\n';
        prev = b;
    }
    (true, has_upper, has_star, has_dot, has_crlf)
}

#[inline]
fn set_bit<const N: usize>(mask: &mut [u64; N], bit: usize) {
    mask[bit >> 6] |= 1u64 << (bit & 63);
}

#[inline]
fn has_bit<const N: usize>(mask: &[u64; N], bit: usize) -> bool {
    (mask[bit >> 6] & (1u64 << (bit & 63))) != 0
}

fn matches_exact_ascii(exact: &str, raw: &str) -> bool {
    if exact.is_ascii() { exact == raw } else { is_same(exact, raw) }
}

fn matches_exact_dot_ext(exact: &str, ext: &str) -> bool {
    if exact.is_ascii() {
        exact.len() == ext.len() + 1 && exact.as_bytes()[0] == b'.' && &exact.as_bytes()[1..] == ext.as_bytes()
    } else {
        let mut dotted = String::with_capacity(ext.len() + 1);
        dotted.push('.');
        dotted.push_str(ext);
        is_same(exact, &dotted)
    }
}

impl Globs {
    fn intern_mime(&mut self, mime: &str) -> u32 {
        if let Some(&id) = self.mime_ids.get(mime) {
            return id;
        }
        let id = self.mimes.len() as u32;
        self.mimes.push(mime.to_owned());
        self.extensions.push(None);
        self.mime_ids.insert(mime.into(), id);
        id
    }

    fn insert_rule(
        rules: &mut Vec<Rule>,
        map: &mut QuickMap<Box<[u8]>, u32>,
        key: &[u8],
        mime: u32,
        weight: u8,
        exact: u32,
        directory: u32,
    ) {
        let index = rules.len() as u32;
        if let Some(head) = map.get_mut(key) {
            let next = *head;
            rules.push(Rule { mime, directory, next, exact, weight });
            *head = index;
        } else {
            rules.push(Rule { mime, directory, next: NONE, exact, weight });
            map.insert(key.into(), index);
        }
    }

    fn update_best(
        &self,
        mut index: u32,
        length: usize,
        raw: &str,
        best: &mut Option<(u8, usize, bool, Reverse<u32>)>,
        result: &mut Option<u32>,
        is_equal: impl Fn(&str, &str) -> bool,
    ) -> bool {
        let mut matched = false;
        while index != NONE {
            let rule = &self.rules[index as usize];
            index = rule.next;
            let is_exact = rule.exact != NONE;
            if is_exact && !is_equal(&self.exacts[rule.exact as usize], raw) {
                continue;
            }
            matched = true;
            let rank = (rule.weight, length, is_exact, Reverse(rule.directory));
            if Some(rank) > *best {
                *best = Some(rank);
                *result = Some(rule.mime);
            } else if Some(rank) == *best && *result != Some(rule.mime) {
                *result = None;
            }
        }
        matched
    }

    fn add_length(&mut self, length: usize) {
        if length > MAX_NAME {
            self.has_long_suffix = true;
            return;
        }
        if let Err(pos) = self.lengths.binary_search(&length) {
            self.lengths.insert(pos, length);
        }
    }

    pub(super) fn read(&mut self, data: &[u8], directory: usize, deleted: &mut QuickSet<String>) {
        if data.is_empty() {
            return;
        }
        let est = estimate_entries(data);
        self.suffix_rules.reserve(est);
        self.rules.reserve(est);
        self.mimes.reserve(est);
        self.mime_ids.reserve(est);
        self.extensions.reserve(est);
        let directory = directory as u32;
        let mut removed = Vec::new();
        let text = String::from_utf8_lossy(data);
        let mut mime_buf = String::new();
        let mut key_buf = String::new();
        for_each_line(&text, |line| {
            if line.starts_with('#') {
                return;
            }
            let mut fields = line.split(':');
            let (Some(weight), Some(mime), Some(pattern)) = (fields.next(), fields.next(), fields.next()) else {
                return;
            };
            let Ok(weight @ 0..=100) = weight.parse::<i64>() else {
                return;
            };
            let weight = weight as u8;
            let mime = if mime.is_ascii() && !mime.bytes().any(|b| b.is_ascii_uppercase()) {
                mime
            } else {
                lowercase_into(mime, &mut mime_buf)
            };
            if !valid_type(mime) || (!deleted.is_empty() && deleted.contains(mime)) {
                return;
            }
            if pattern == "__NOGLOBS__" {
                removed.push(mime.to_owned());
                return;
            }
            let pattern_ascii = pattern.is_ascii();
            let suffix = if pattern_ascii {
                pattern.strip_prefix('*')
            } else {
                pattern.strip_prefix('*').filter(|_| cluster_end(pattern, 0) == 1)
            };
            let body = suffix.unwrap_or(pattern);
            let bad = if body.is_empty() || pattern == "*." {
                true
            } else if pattern_ascii {
                body.bytes().any(|b| matches!(b, b'*' | b'?' | b'[' | b'\\' | b'/'))
            } else {
                characters(body).any(|(_, ch)| matches!(ch, "*" | "?" | "[" | "\\" | "/"))
            };
            if bad {
                return;
            }
            let sensitive = fields.next().is_some_and(|flags| flags.split(',').any(|flag| flag == "cs"));
            let mime_id = self.intern_mime(mime);
            if let Some(value) = suffix {
                let ext = if pattern_ascii {
                    value.strip_prefix('.')
                } else {
                    value.strip_prefix('.').filter(|_| cluster_end(value, 0) == 1)
                };
                if let Some(ext) = ext {
                    let slot = &mut self.extensions[mime_id as usize];
                    let should_replace = slot.is_none()
                        || slot.as_ref().is_some_and(|(old, _)| {
                            *old < weight
                                || (*old == weight && {
                                    let ext_cmp = if sensitive
                                        || (ext.is_ascii() && !ext.bytes().any(|b| b.is_ascii_uppercase()))
                                    {
                                        ext
                                    } else {
                                        lowercase_into(ext, &mut key_buf)
                                    };
                                    ext_cmp.len() <= 4
                                        && mime.split_once('/').is_some_and(|(_, subtype)| subtype == ext_cmp)
                                })
                        });
                    if should_replace {
                        let ext = if sensitive { ext.to_owned() } else { lowercased(ext) };
                        *slot = Some((weight, ext));
                    }
                } else {
                    let count = if pattern_ascii && !value.contains("\r\n") {
                        value.len()
                    } else {
                        characters(value).count()
                    };
                    self.add_length(count);
                }
                let exact = if sensitive {
                    let id = self.exacts.len() as u32;
                    self.exacts.push(value.to_owned());
                    id
                } else {
                    NONE
                };
                let is_nondot = ext.is_none();
                if pattern_ascii {
                    let key = if value.bytes().any(|b| b.is_ascii_uppercase()) {
                        key_buf.clear();
                        key_buf.push_str(value);
                        key_buf.make_ascii_lowercase();
                        key_buf.as_bytes()
                    } else {
                        value.as_bytes()
                    };
                    if is_nondot && let Some(&last) = key.last() {
                        set_bit(&mut self.nondot_last, last as usize);
                    }
                    Self::insert_rule(&mut self.rules, &mut self.suffix_rules, key, mime_id, weight, exact, directory);
                } else {
                    let key = folded(value);
                    if is_nondot {
                        if key.is_ascii() {
                            if let Some(&last) = key.as_bytes().last() {
                                set_bit(&mut self.nondot_last, last as usize);
                            }
                        } else {
                            self.has_nonascii_nondot = true;
                        }
                    }
                    Self::insert_rule(
                        &mut self.rules,
                        &mut self.suffix_rules,
                        key.as_bytes(),
                        mime_id,
                        weight,
                        exact,
                        directory,
                    );
                }
            } else {
                if pattern.starts_with('*') {
                    self.has_combined_star = true;
                }
                let exact = if sensitive {
                    let id = self.exacts.len() as u32;
                    self.exacts.push(pattern.to_owned());
                    id
                } else {
                    NONE
                };
                if pattern_ascii {
                    let key = if pattern.bytes().any(|b| b.is_ascii_uppercase()) {
                        key_buf.clear();
                        key_buf.push_str(pattern);
                        key_buf.make_ascii_lowercase();
                        key_buf.as_bytes()
                    } else {
                        pattern.as_bytes()
                    };
                    if key.len() <= MAX_NAME {
                        set_bit(&mut self.literal_lens, key.len());
                    }
                    Self::insert_rule(&mut self.rules, &mut self.literal_rules, key, mime_id, weight, exact, directory);
                } else {
                    let key = folded(pattern);
                    if key.len() <= MAX_NAME {
                        set_bit(&mut self.literal_lens, key.len());
                    }
                    Self::insert_rule(
                        &mut self.rules,
                        &mut self.literal_rules,
                        key.as_bytes(),
                        mime_id,
                        weight,
                        exact,
                        directory,
                    );
                }
            }
        });
        deleted.extend(removed);
    }

    pub(super) fn find_extension(&self, ext: &str) -> Option<&str> {
        let bytes = ext.as_bytes();
        let (is_ascii, has_upper, _, has_dot, has_crlf) = scan_ascii(bytes);
        if !is_ascii || has_crlf {
            return self.find(&format!("file.{ext}"), false);
        }
        let mut lower_buf = [0u8; 256];
        lower_buf[0] = b'.';
        if has_upper {
            for (dst, &src) in lower_buf[1..].iter_mut().zip(bytes) {
                *dst = src.to_ascii_lowercase();
            }
        } else {
            lower_buf[1..bytes.len() + 1].copy_from_slice(bytes);
        }
        let lower = &lower_buf[..bytes.len() + 1];
        let mut best = None;
        let mut result = None;
        if let Some(&head) = self.suffix_rules.get(lower) {
            self.update_best(head, 1 + lower.len(), ext, &mut best, &mut result, matches_exact_dot_ext);
        }
        if has_dot {
            let mut from = 1;
            while let Some(rel) = lower[from..].iter().position(|&b| b == b'.') {
                let index = from + rel;
                let tail = &lower[index..];
                if let Some(&head) = self.suffix_rules.get(tail) {
                    self.update_best(
                        head,
                        1 + tail.len(),
                        &ext[index - 1..],
                        &mut best,
                        &mut result,
                        matches_exact_ascii,
                    );
                }
                from = index + 1;
            }
        }
        result.map(|id| self.mimes[id as usize].as_str())
    }

    pub(super) fn find(&self, name: &str, literal: bool) -> Option<&str> {
        if name.len() > MAX_NAME {
            return None;
        }
        let bytes = name.as_bytes();
        let (is_ascii, has_upper, has_star, has_dot, has_crlf) = scan_ascii(bytes);
        if is_ascii && !has_crlf {
            let mut buf = [0u8; MAX_NAME];
            let lower = if has_upper {
                for (dst, &src) in buf.iter_mut().zip(bytes) {
                    *dst = src.to_ascii_lowercase();
                }
                &buf[..bytes.len()]
            } else {
                bytes
            };
            let mut best = None;
            let mut result = None;
            if literal
                && !has_star
                && has_bit(&self.literal_lens, lower.len())
                && let Some(&head) = self.literal_rules.get(lower)
                && self.update_best(head, name.len(), name, &mut best, &mut result, matches_exact_ascii)
            {
                return result.map(|id| self.mimes[id as usize].as_str());
            }
            if has_dot {
                let mut from = 0;
                while let Some(dot) = bytes[from..].iter().position(|&byte| byte == b'.') {
                    let index = from + dot;
                    let tail = &lower[index..];
                    if let Some(&head) = self.suffix_rules.get(tail) {
                        self.update_best(
                            head,
                            1 + tail.len(),
                            &name[index..],
                            &mut best,
                            &mut result,
                            matches_exact_ascii,
                        );
                    }
                    from = index + 1;
                }
            }
            if literal
                && (!self.lengths.is_empty() || self.has_long_suffix)
                && (self.has_nonascii_nondot
                    || lower
                        .last()
                        .is_some_and(|&last| has_bit(&self.nondot_last, last as usize)))
            {
                let mut checked_zero = false;
                for &length in &self.lengths {
                    let start = if length >= bytes.len() {
                        if checked_zero {
                            break;
                        }
                        checked_zero = true;
                        0
                    } else {
                        bytes.len() - length
                    };
                    let tail = &lower[start..];
                    if let Some(&head) = self.suffix_rules.get(tail) {
                        self.update_best(
                            head,
                            1 + tail.len(),
                            &name[start..],
                            &mut best,
                            &mut result,
                            matches_exact_ascii,
                        );
                    }
                    if checked_zero {
                        break;
                    }
                }
                if !checked_zero
                    && self.has_long_suffix
                    && let Some(&head) = self.suffix_rules.get(lower)
                {
                    self.update_best(head, 1 + lower.len(), name, &mut best, &mut result, matches_exact_ascii);
                }
            }
            return result.map(|id| self.mimes[id as usize].as_str());
        }
        self.find_unicode(name, literal)
    }

    fn find_unicode(&self, name: &str, literal: bool) -> Option<&str> {
        let mut best = None;
        let mut result = None;
        let mut consider = |star: bool, text: &str| {
            let length = usize::from(star) + text.len();
            if star {
                let pattern = format!("*{text}");
                if cluster_end(&pattern, 0) == 1 {
                    let Some(&head) = self.suffix_rules.get(folded(text).as_bytes()) else {
                        return false;
                    };
                    return self.update_best(head, length, text, &mut best, &mut result, is_same);
                }
                if !self.has_combined_star {
                    return false;
                }
                let Some(&head) = self.literal_rules.get(folded(&pattern).as_bytes()) else {
                    return false;
                };
                self.update_best(head, length, &pattern, &mut best, &mut result, is_same)
            } else {
                let Some(&head) = self.literal_rules.get(folded(text).as_bytes()) else {
                    return false;
                };
                self.update_best(head, length, text, &mut best, &mut result, is_same)
            }
        };
        if literal && !name.contains('*') && consider(false, name) {
            return result.map(|id| self.mimes[id as usize].as_str());
        }
        let need_starts = literal && (!self.lengths.is_empty() || self.has_long_suffix);
        let mut starts = Vec::new();
        for (index, ch) in characters(name) {
            if ch == "." {
                consider(true, &name[index..]);
            }
            if need_starts {
                starts.push(index);
            }
        }
        if need_starts {
            let mut checked_zero = false;
            for &length in &self.lengths {
                let start = if length >= starts.len() {
                    if checked_zero {
                        break;
                    }
                    checked_zero = true;
                    0
                } else {
                    starts[starts.len() - length]
                };
                consider(true, &name[start..]);
                if checked_zero {
                    break;
                }
            }
            if !checked_zero && self.has_long_suffix {
                consider(true, name);
            }
        }
        result.map(|id| self.mimes[id as usize].as_str())
    }

    pub(super) fn extension(&self, mime: &str) -> Option<&str> {
        let &id = self.mime_ids.get(mime)?;
        self.extensions[id as usize].as_ref().map(|(_, ext)| ext.as_str())
    }
}
