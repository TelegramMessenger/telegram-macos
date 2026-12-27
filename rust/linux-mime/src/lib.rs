#![forbid(unsafe_code)]

mod globs;

use globs::Globs;
use std::collections::{HashMap, HashSet};

const MAX_FILE: usize = 16 << 20;
const MAX_TYPES: usize = 128;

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
    aliases: HashMap<String, String>,
    icons: HashMap<String, String>,
    parents: HashMap<String, Vec<String>>,
    generic: HashMap<String, String>,
    globs: Globs,
}

fn valid_name(name: &str) -> bool {
    !matches!(name, "" | "." | "..")
        && name.len() <= 255
        && name.bytes().all(|b| b.is_ascii_alphanumeric() || b".+-_".contains(&b))
}

fn valid_type(mime: &str) -> bool {
    mime.len() <= 255 && mime.split_once('/').is_some_and(|(a, b)| valid_name(a) && valid_name(b))
}

fn lines(text: &str) -> impl Iterator<Item = &str> {
    text.split(['\n', '\r', '\u{b}', '\u{c}', '\u{85}', '\u{2028}', '\u{2029}'])
}

fn pairs(bytes: &[u8], icon: bool, mut add: impl FnMut(String, String)) {
    for line in lines(&String::from_utf8_lossy(bytes)) {
        let row = line.split('#').next().unwrap_or_default();
        let (key, value) = if icon {
            let Some((key, value)) = row.split_once(':') else {
                continue;
            };
            (key.trim(), value.trim())
        } else {
            let mut fields = row.split_whitespace();
            let (Some(key), Some(value), None) = (fields.next(), fields.next(), fields.next()) else {
                continue;
            };
            (key, value)
        };
        let key = key.to_lowercase();
        if valid_type(&key) {
            if icon && valid_name(value) {
                add(key, value.to_owned());
            } else if !icon && valid_type(value) {
                add(key, value.to_ascii_lowercase());
            }
        }
    }
}

impl Database {
    pub fn load(directories: &[Directory<'_>]) -> Option<Self> {
        let mut db = Self::default();
        let mut deleted = HashSet::new();
        for (index, dir) in directories.iter().enumerate() {
            if [dir.aliases, dir.icons, dir.subclasses, dir.generic_icons, dir.globs]
                .iter()
                .any(|file| file.len() > MAX_FILE)
            {
                return None;
            }
            pairs(dir.aliases, false, |key, value| {
                db.aliases.entry(key).or_insert(value);
            });
            pairs(dir.icons, true, |key, value| {
                db.icons.entry(key).or_insert(value);
            });
            pairs(dir.subclasses, false, |key, value| {
                db.parents.entry(key).or_default().push(value);
            });
            pairs(dir.generic_icons, true, |key, value| {
                db.generic.entry(key).or_insert(value);
            });
            db.globs.read(dir.globs, index, &mut deleted);
        }
        Some(db)
    }

    fn canonical<'a>(&'a self, mime: &'a str) -> &'a str {
        let mut current = mime;
        let mut visited = HashSet::new();
        while let Some(next) = self.aliases.get(current) {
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
        let media = format!("{}-x-generic", mime.split_once('/').unwrap().0);
        let mut queue = vec![mime];
        let mut names = Vec::new();
        let mut append = |name: String| {
            if !names.contains(&name) {
                names.push(name);
            }
        };
        let mut index = 0;
        while let Some(&current) = queue.get(index) {
            index += 1;
            if let Some(icon) = self.icons.get(current) {
                append(icon.clone());
            }
            append(current.replace('/', "-"));
            if let Some(generic) = self.generic.get(current) {
                append(generic.clone());
            } else if current == mime && media != "application-x-generic" {
                append(media.clone());
            }
            for parent in self.parents.get(current).into_iter().flatten() {
                if queue.len() == MAX_TYPES {
                    break;
                }
                let next = self.canonical(parent);
                if !queue.contains(&next) {
                    queue.push(next);
                }
            }
        }
        append(media);
        append("unknown".into());
        names
    }

    pub fn mime_type(&self, name: &str) -> Option<&str> {
        self.globs.find(name, true)
    }

    pub fn mime_type_for_extension(&self, extension: &str) -> Option<&str> {
        let ext = extension.strip_prefix('.').unwrap_or(extension);
        if ext.is_empty() || ext.len() > 255 || ext.contains(['/', '\\', '\0']) {
            return None;
        }
        self.globs.find(&format!("file.{ext}"), false)
    }

    pub fn filename_extension(&self, mime: &str) -> Option<&str> {
        let mime = mime.to_lowercase();
        if !valid_type(&mime) {
            return None;
        }
        let canonical = self.canonical(&mime);
        self.globs.extension(canonical).or_else(|| self.globs.extension(&mime))
    }
}
