#![forbid(unsafe_code)]

use std::borrow::Cow;
use std::collections::HashMap;
use telegram_characters::{canonical, joins_the_last, joins_the_next};

pub struct Face<'a> {
    pub families: &'a [&'a str],
    pub styles: &'a [&'a str],
    pub post_script: &'a [&'a str],
    pub true_type: bool,
    pub has_outlines: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Style {
    pub bold: bool,
    pub italic: bool,
}

#[derive(Default)]
struct Family {
    regular: Option<usize>,
    styled: Option<usize>,
    printable: Vec<usize>,
}

#[derive(Clone, Copy)]
struct Printable {
    index: usize,
    style: Style,
    plain: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    EmojiNameOrder,
}

#[derive(Default)]
pub struct Catalog<'a> {
    names: HashMap<Cow<'a, str>, Family>,
    printable: Vec<Printable>,
    emoji: Vec<usize>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Typeface {
    pub primary: usize,
    pub text: Option<usize>,
    pub emoji: Option<usize>,
}

fn contains_ascii_word(text: &str, word: &str) -> bool {
    if text.is_ascii() {
        return text.contains(word);
    }
    text.match_indices(word)
        .any(|(at, _)| !text[..at].ends_with(joins_the_next) && !text[at + word.len()..].starts_with(joins_the_last))
}

fn classify(name: &str) -> (Style, bool) {
    let (bold, italic) = match name {
        "Regular" | "Book" | "Roman" | "Normal" => (false, false),
        "Bold" => (true, false),
        "Italic" | "Oblique" => (false, true),
        "Bold Italic" | "Bold Oblique" => (true, true),
        _ => {
            let bold = contains_ascii_word(name, "Bold");
            let italic = contains_ascii_word(name, "Italic") || contains_ascii_word(name, "Oblique");
            return (Style { bold, italic }, false);
        }
    };
    (Style { bold, italic }, true)
}

fn emoji_name(name: &str) -> bool {
    if name.is_ascii() {
        name.as_bytes().windows(5).any(|part| part.eq_ignore_ascii_case(b"emoji"))
    } else {
        contains_ascii_word(&name.to_lowercase(), "emoji")
    }
}

impl<'a> Catalog<'a> {
    pub fn new(faces: &[Face<'a>]) -> Result<Self, Refusal> {
        Self::with_emoji_order(faces, None)
    }

    pub fn with_emoji_order(faces: &[Face<'a>], order: Option<&[&str]>) -> Result<Self, Refusal> {
        let mut catalog = Self {
            names: HashMap::with_capacity(faces.len()),
            printable: Vec::with_capacity(faces.len()),
            emoji: Vec::new(),
        };
        for (index, face) in faces.iter().enumerate() {
            let mut styles = face.styles.iter().copied();
            let (style, plain) = classify(styles.next().unwrap_or("Regular"));
            let styled = style != Style::default() || styles.any(|name| classify(name).0 != Style::default());
            let printable = if face.true_type && face.has_outlines {
                let id = catalog.printable.len();
                catalog.printable.push(Printable { index, style, plain });
                Some(id)
            } else {
                None
            };
            for (name, styled) in face
                .families
                .iter()
                .map(|&name| (name, styled))
                .chain(face.post_script.iter().map(|&name| (name, false)))
            {
                let family = catalog.names.entry(canonical(name)).or_default();
                if styled { &mut family.styled } else { &mut family.regular }.get_or_insert(index);
                if let Some(id) = printable
                    && family.printable.last() != Some(&id)
                {
                    family.printable.push(id);
                }
            }
        }
        if let Some(order) = order {
            catalog.emoji = order.iter().filter_map(|name| catalog.named(name)).collect();
            return Ok(catalog);
        }
        let mut emoji: Vec<_> = catalog
            .names
            .iter()
            .filter(|(name, _)| emoji_name(name))
            .filter_map(|(name, family)| Some((name.as_ref(), family.regular.or(family.styled)?)))
            .collect();
        if emoji.len() > 1 && emoji.iter().any(|(key, _)| !key.is_ascii()) {
            return Err(Refusal::EmojiNameOrder);
        }
        emoji.sort_unstable_by_key(|&(key, _)| key);
        catalog.emoji = emoji.into_iter().map(|(_, index)| index).collect();
        Ok(catalog)
    }

    pub fn into_owned(self) -> Catalog<'static> {
        Catalog {
            names: self.names.into_iter().map(|(name, family)| (Cow::Owned(name.into_owned()), family)).collect(),
            printable: self.printable,
            emoji: self.emoji,
        }
    }

    pub fn emoji_indices(&self) -> &[usize] {
        &self.emoji
    }

    pub fn named(&self, name: &str) -> Option<usize> {
        let family = self.names.get(&*canonical(name))?;
        family.regular.or(family.styled)
    }

    pub fn typeface(
        &self,
        name: Option<&str>,
        text_families: &[&str],
        emoji_families: &[&str],
        mut available: impl FnMut(usize) -> bool,
    ) -> Option<Typeface> {
        let is_emoji = name == Some("AppleColorEmoji");
        let text = name
            .filter(|_| !is_emoji)
            .into_iter()
            .chain(text_families.iter().copied())
            .filter_map(|name| self.named(name))
            .find(|&index| available(index));
        let emoji = emoji_families
            .iter()
            .filter_map(|name| self.named(name))
            .chain(self.emoji.iter().copied())
            .find(|&index| available(index));
        let primary = if is_emoji { emoji } else { text.or(emoji) }?;
        Some(Typeface { primary, text, emoji })
    }

    fn family(&self, name: &str) -> impl Iterator<Item = Printable> + '_ {
        self.names.get(&*canonical(name)).into_iter().flat_map(|family| &family.printable).map(|&id| self.printable[id])
    }

    pub fn file(&self, name: Option<&str>, families: &[&str], style: Style) -> Option<usize> {
        for name in name.into_iter().chain(families.iter().copied()) {
            let mut best = None;
            let mut rank = 4;
            for face in self.family(name) {
                let candidate = if face.style == style {
                    if face.plain {
                        return Some(face.index);
                    }
                    1
                } else if face.style == Style::default() && face.plain {
                    2
                } else {
                    3
                };
                if candidate < rank {
                    best = Some(face.index);
                    rank = candidate;
                }
            }
            if best.is_some() {
                return best;
            }
        }
        None
    }

    pub fn covering(
        &self,
        scalar: char,
        families: &[&str],
        style: Style,
        mut covers: impl FnMut(usize, char) -> bool,
    ) -> Option<usize> {
        for styled in [true, false] {
            let preferred = families.iter().flat_map(|name| self.family(name));
            for face in preferred.chain(self.printable.iter().copied()) {
                if (face.style == style) == styled && covers(face.index, scalar) {
                    return Some(face.index);
                }
            }
        }
        None
    }
}
