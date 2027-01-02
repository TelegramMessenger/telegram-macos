#![forbid(unsafe_code)]

mod globs;

use globs::Globs;
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};

const MAX_FILE: usize = 16 << 20;
const MAX_TYPES: usize = 128;
const HASH_SEED: u64 = 0x51_7c_c1_b7_27_22_0a_95;

#[derive(Default)]
pub(crate) struct QuickHasher(u64);

impl QuickHasher {
    #[inline]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(HASH_SEED);
    }
}

impl Hasher for QuickHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let (words, tail) = bytes.as_chunks::<8>();
        for word in words {
            self.add(u64::from_le_bytes(*word));
        }
        if !tail.is_empty() {
            let mut last = [0; 8];
            last[..tail.len()].copy_from_slice(tail);
            self.add(u64::from_le_bytes(last) ^ (tail.len() as u64) << 56);
        }
    }

    #[inline]
    fn write_u8(&mut self, byte: u8) {
        self.add(u64::from(byte));
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ self.0 >> 29
    }
}

pub(crate) type Quick = BuildHasherDefault<QuickHasher>;
pub(crate) type QuickMap<K, V> = HashMap<K, V, Quick>;
pub(crate) type QuickSet<K> = HashSet<K, Quick>;

#[derive(Default)]
pub struct Directory<'a> {
    pub aliases: &'a [u8],
    pub icons: &'a [u8],
    pub subclasses: &'a [u8],
    pub generic_icons: &'a [u8],
    pub globs: &'a [u8],
}

#[derive(Default)]
pub struct Database {
    aliases: QuickMap<String, String>,
    icons: QuickMap<String, String>,
    parents: QuickMap<String, Vec<String>>,
    generic: QuickMap<String, String>,
    globs: Globs,
}

#[inline]
fn is_name_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'.' | b'+' | b'-' | b'_')
}

fn valid_name(name: &str) -> bool {
    !matches!(name, "" | "." | "..") && name.len() <= 255 && name.bytes().all(is_name_byte)
}

fn valid_type(mime: &str) -> bool {
    mime.len() <= 255 && mime.split_once('/').is_some_and(|(a, b)| valid_name(a) && valid_name(b))
}

fn parse_ascii_type_lower(bytes: &[u8], buf: &mut [u8; 255]) -> Option<bool> {
    if bytes.len() > 255 {
        return None;
    }
    let mut slash = None;
    let mut has_upper = false;
    for (i, &b) in bytes.iter().enumerate() {
        if b == b'/' && slash.is_none() {
            slash = Some(i);
            buf[i] = b'/';
        } else if is_name_byte(b) {
            has_upper |= b.is_ascii_uppercase();
            buf[i] = b.to_ascii_lowercase();
        } else {
            return None;
        }
    }
    let s = slash?;
    let a = &bytes[..s];
    let b = &bytes[s + 1..];
    if matches!(a, b"" | b"." | b"..") || matches!(b, b"" | b"." | b"..") {
        return None;
    }
    Some(has_upper)
}

fn for_each_line(text: &str, mut f: impl FnMut(&str)) {
    if text.is_ascii() {
        let bytes = text.as_bytes();
        let mut start = 0;
        while let Some(rel) = bytes[start..].iter().position(|&b| matches!(b, b'\n' | b'\r' | 0x0b | 0x0c)) {
            f(&text[start..start + rel]);
            start += rel + 1;
        }
        f(&text[start..]);
        return;
    }
    for line in text.split(['\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}']) {
        f(line);
    }
}

fn lowercase_into<'a>(text: &str, buf: &'a mut String) -> &'a str {
    buf.clear();
    if text.is_ascii() {
        buf.push_str(text);
        buf.make_ascii_lowercase();
    } else {
        buf.reserve(text.len());
        for ch in text.chars() {
            if ch.is_ascii() {
                buf.push(ch.to_ascii_lowercase());
            } else {
                buf.extend(ch.to_lowercase());
            }
        }
    }
    buf.as_str()
}

fn pairs(bytes: &[u8], icon: bool, mut add: impl FnMut(&str, &str)) {
    let text = String::from_utf8_lossy(bytes);
    let mut key_buf = String::new();
    let mut val_buf = String::new();
    for_each_line(&text, |line| {
        let row = line.split_once('#').map_or(line, |(before, _)| before);
        let (key, value) = if icon {
            let Some((key, value)) = row.split_once(':') else {
                return;
            };
            (key.trim(), value.trim())
        } else {
            let mut fields = row.split_whitespace();
            let (Some(key), Some(value), None) = (fields.next(), fields.next(), fields.next()) else {
                return;
            };
            (key, value)
        };
        let key = if key.is_ascii() && !key.bytes().any(|b| b.is_ascii_uppercase()) {
            key
        } else {
            lowercase_into(key, &mut key_buf)
        };
        if valid_type(key) {
            if icon && valid_name(value) {
                add(key, value);
            } else if !icon && valid_type(value) {
                let value = if value.bytes().any(|b| b.is_ascii_uppercase()) {
                    val_buf.clear();
                    val_buf.push_str(value);
                    val_buf.make_ascii_lowercase();
                    val_buf.as_str()
                } else {
                    value
                };
                add(key, value);
            }
        }
    });
}

fn estimate_entries(bytes: &[u8]) -> usize {
    (bytes.len() / 48).min(8192)
}

impl Database {
    pub fn load(directories: &[Directory<'_>]) -> Option<Self> {
        let mut db = Self::default();
        let mut deleted = QuickSet::default();
        for (index, dir) in directories.iter().enumerate() {
            if [dir.aliases, dir.icons, dir.subclasses, dir.generic_icons, dir.globs]
                .iter()
                .any(|file| file.len() > MAX_FILE)
            {
                return None;
            }
            if !dir.aliases.is_empty() {
                db.aliases.reserve(estimate_entries(dir.aliases));
            }
            pairs(dir.aliases, false, |key, value| {
                if !db.aliases.contains_key(key) {
                    db.aliases.insert(key.to_owned(), value.to_owned());
                }
            });
            if !dir.icons.is_empty() {
                db.icons.reserve(estimate_entries(dir.icons));
            }
            pairs(dir.icons, true, |key, value| {
                if !db.icons.contains_key(key) {
                    db.icons.insert(key.to_owned(), value.to_owned());
                }
            });
            if !dir.subclasses.is_empty() {
                db.parents.reserve(estimate_entries(dir.subclasses));
            }
            pairs(dir.subclasses, false, |key, value| {
                if let Some(list) = db.parents.get_mut(key) {
                    list.push(value.to_owned());
                } else {
                    db.parents.insert(key.to_owned(), vec![value.to_owned()]);
                }
            });
            if !dir.generic_icons.is_empty() {
                db.generic.reserve(estimate_entries(dir.generic_icons));
            }
            pairs(dir.generic_icons, true, |key, value| {
                if !db.generic.contains_key(key) {
                    db.generic.insert(key.to_owned(), value.to_owned());
                }
            });
            db.globs.read(dir.globs, index, &mut deleted);
        }
        Some(db)
    }

    fn canonical<'a>(&'a self, mime: &'a str) -> &'a str {
        let Some(mut current) = self.aliases.get(mime).map(String::as_str) else {
            return mime;
        };
        let first = current;
        let Some(next) = self.aliases.get(current).map(String::as_str) else {
            return current;
        };
        if next == mime || next == first {
            return mime;
        }
        current = next;
        let mut visited = QuickSet::default();
        visited.insert(mime);
        visited.insert(first);
        while let Some(next) = self.aliases.get(current).map(String::as_str) {
            if !visited.insert(current) {
                return mime;
            }
            current = next;
        }
        current
    }

    pub fn icon_names(&self, mime: &str) -> Vec<String> {
        if !valid_type(mime) {
            return vec!["unknown".into()];
        }
        let mime = self.canonical(mime);
        let top = mime.split_once('/').unwrap().0;
        let mut media = String::with_capacity(top.len() + 10);
        media.push_str(top);
        media.push_str("-x-generic");
        let mut queue = vec![mime];
        let mut names: Vec<String> = Vec::new();
        let mut dashed = String::new();
        let mut append = |name: &str| {
            if !names.iter().any(|existing| existing == name) {
                names.push(name.to_owned());
            }
        };
        let mut index = 0;
        while let Some(&current) = queue.get(index) {
            index += 1;
            if let Some(icon) = self.icons.get(current) {
                append(icon);
            }
            dashed.clear();
            if let Some((a, b)) = current.split_once('/') {
                dashed.reserve(current.len());
                dashed.push_str(a);
                dashed.push('-');
                dashed.push_str(b);
                append(&dashed);
            } else {
                append(current);
            }
            if let Some(generic) = self.generic.get(current) {
                append(generic);
            } else if current == mime && media != "application-x-generic" {
                append(&media);
            }
            if let Some(parents) = self.parents.get(current) {
                for parent in parents {
                    if queue.len() == MAX_TYPES {
                        break;
                    }
                    let next = self.canonical(parent);
                    if !queue.contains(&next) {
                        queue.push(next);
                    }
                }
            }
        }
        append(&media);
        append("unknown");
        names
    }

    pub fn mime_type(&self, name: &str) -> Option<&str> {
        self.globs.find(name, true)
    }

    pub fn mime_type_for_extension(&self, extension: &str) -> Option<&str> {
        let ext = extension.strip_prefix('.').unwrap_or(extension);
        if ext.is_empty() || ext.len() > 255 || ext.bytes().any(|b| matches!(b, b'/' | b'\\' | b'\0')) {
            return None;
        }
        self.globs.find_extension(ext)
    }

    pub fn filename_extension(&self, mime: &str) -> Option<&str> {
        if mime.is_ascii() {
            let mut buf = [0u8; 255];
            let has_upper = parse_ascii_type_lower(mime.as_bytes(), &mut buf)?;
            let lower = if has_upper {
                std::str::from_utf8(&buf[..mime.len()]).ok()?
            } else {
                mime
            };
            let canonical = self.canonical(lower);
            return self.globs.extension(canonical).or_else(|| {
                (canonical != lower).then(|| self.globs.extension(lower)).flatten()
            });
        }
        let mime = mime.to_lowercase();
        if !valid_type(&mime) {
            return None;
        }
        let canonical = self.canonical(&mime);
        self.globs.extension(canonical).or_else(|| {
            (canonical != mime).then(|| self.globs.extension(&mime)).flatten()
        })
    }
}
