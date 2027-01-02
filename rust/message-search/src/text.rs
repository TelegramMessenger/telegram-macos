use crate::letters::{Needle, lowered, words};
use std::borrow::Cow;
use std::cell::OnceCell;
use telegram_characters::{canonical, cluster_end, combining_class};

pub fn lower(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    let prefix = text.bytes().take_while(u8::is_ascii).count();
    let mut result = String::with_capacity(text.len());
    result.push_str(&text[..prefix]);
    result.make_ascii_lowercase();
    result.extend(text[prefix..].chars().flat_map(char::to_lowercase));
    result
}

static PAIRS: &[((char, char), char)] = include!(concat!(env!("OUT_DIR"), "/pairs.rs"));

fn simple(text: &str) -> bool {
    text.is_ascii() || text.chars().all(|c| matches!(c as u32, 0..=0x2ff | 0x400..=0x482))
}

pub(crate) fn normalized(text: &str) -> Cow<'_, str> {
    if simple(text)
        || text.chars().all(|c| matches!(c as u32, 0..=127 | 0x200d | 0x4e00..=0x9fff | 0xfe0f | 0x1f000..=0x1faff))
    {
        return text.into();
    }
    static CHECK: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/normalization.bin"));
    if text.chars().all(|c| {
        let v = c as usize;
        CHECK.get(v / 8).is_some_and(|byte| byte & (1 << (v % 8)) == 0)
    }) {
        return text.into();
    }
    Cow::Owned(normalize(text))
}

fn normalize(text: &str) -> String {
    let mut result = Vec::with_capacity(text.len());
    let mut starter = None;
    let mut last_class = 0;
    for c in canonical(text).chars() {
        let class = combining_class(c);
        if (last_class == 0 || last_class < class)
            && let Some(index) = starter
            && let Some(composed) = compose(result[index], c)
        {
            result[index] = composed;
            continue;
        }
        if class == 0 {
            starter = Some(result.len());
        }
        result.push(c);
        last_class = class;
    }
    result.into_iter().collect()
}

#[cfg(test)]
pub(crate) fn second_parts() -> std::collections::HashSet<char> {
    PAIRS.iter().map(|pair| pair.0.1).chain('\u{1161}'..='\u{1175}').chain('\u{11a8}'..='\u{11c2}').collect()
}

fn compose(left: char, right: char) -> Option<char> {
    match (left as u32, right as u32) {
        (l @ 0x1100..=0x1112, v @ 0x1161..=0x1175) => char::from_u32(0xac00 + ((l - 0x1100) * 21 + v - 0x1161) * 28),
        (s @ 0xac00..=0xd7a3, t @ 0x11a8..=0x11c2) if (s - 0xac00).is_multiple_of(28) => char::from_u32(s + t - 0x11a7),
        _ => PAIRS.binary_search_by_key(&(left, right), |p| p.0).ok().map(|i| PAIRS[i].1),
    }
}

pub(crate) fn boundaries(text: &str) -> impl Iterator<Item = usize> {
    std::iter::successors(Some(0), move |&i| (i < text.len()).then(|| cluster_end(text, i))).skip(1)
}

pub(crate) fn count(text: &str) -> usize {
    boundaries(text).count()
}

pub(crate) fn long_enough(word: &str, stand_alone: bool) -> bool {
    let third =
        |word: &str| if stand_alone { word.chars().nth(2).is_some() } else { boundaries(word).nth(2).is_some() };
    word.len() >= 3 && (word.is_ascii() || third(word))
}

pub(crate) struct Body<'a> {
    pub text: Cow<'a, str>,
    pub stand_alone: bool,
    original: Option<String>,
    offsets: Option<OnceCell<Vec<usize>>>,
}

pub(crate) fn ranking_words(text: &str) -> impl Iterator<Item = &str> {
    words(text)
        .map(|word| {
            if matches!(word.as_bytes().first(), Some(0xe2 | 0xef)) {
                word.trim_start_matches(|c| matches!(c, '\u{fe00}'..='\u{fe0f}' | '\u{20dd}'..='\u{20e4}'))
            } else {
                word
            }
        })
        .filter(|word| !word.is_empty())
}

fn hebrew(letter: Option<char>) -> bool {
    matches!(letter, Some('\u{591}'..='\u{5f2}'))
}

pub(crate) fn statistics_words(text: &str) -> impl Iterator<Item = &str> {
    let place = move |word: &str| word.as_ptr() as usize - text.as_ptr() as usize;
    let joins = text.contains('\u{5f4}');
    let mut words = ranking_words(text).peekable();
    std::iter::from_fn(move || {
        let mut word = words.next()?;
        while joins
            && let Some(&next) = words.peek()
            && text[place(word) + word.len()..place(next)] == *"\u{5f4}"
            && hebrew(word.chars().next_back())
            && hebrew(next.chars().next())
        {
            word = &text[place(word)..place(next) + next.len()];
            words.next();
        }
        Some(word)
    })
}

pub(crate) fn ranking_key(text: &str) -> Cow<'_, str> {
    let mut key = normalized(text);
    if key.contains('ς') {
        key = key.replace('ς', "σ").into();
    }
    if key.contains('µ') {
        key = key.replace('µ', "μ").into();
    }
    if key.contains("i\u{307}") {
        key = key.replace("i\u{307}", "i").into();
    }
    key
}

impl<'a> Body<'a> {
    pub fn new(text: &'a str, buffer: &'a mut String, fold_greek: bool) -> Self {
        let key = if fold_greek { lowered::<true>(text, buffer) } else { lowered::<false>(text, buffer) };
        match key {
            Some(lowered) => Self {
                text: lowered.text.into(),
                stand_alone: lowered.stand_alone,
                original: None,
                offsets: None,
            },
            None => {
                let original = lower(text);
                let (text, original) = match ranking_key(&original) {
                    Cow::Borrowed(_) => (original, None),
                    Cow::Owned(key) => (key, Some(original)),
                };
                Self { text: text.into(), stand_alone: false, original, offsets: None }
            }
        }
    }

    pub fn for_terms(mut self, count: usize) -> Self {
        if count >= 4 && !self.stand_alone && self.text.len() <= 16 * 1024 {
            self.offsets = Some(OnceCell::new());
        }
        self
    }

    pub fn original_words(&self) -> Option<impl Iterator<Item = Cow<'_, str>>> {
        self.original.as_deref().map(|original| ranking_words(original).map(ranking_key))
    }

    pub fn direct_words(&self) -> impl Iterator<Item = &str> {
        ranking_words(&self.text)
    }

    pub fn position(&self, needle: &Needle) -> Option<usize> {
        let text = self.text.as_ref();
        if !needle.has_double_s() {
            return self.place(text, needle);
        }
        let has_sharp_s = text.contains('ß');
        if !has_sharp_s && !needle.text().contains('ß') {
            return self.place(text, needle);
        }
        let folded = needle.text().replace('ß', "ss");
        let haystack = if has_sharp_s { Cow::Owned(text.replace('ß', "ss")) } else { Cow::Borrowed(text) };
        self.place(&haystack, &Needle::new(&folded))
    }

    fn place(&self, haystack: &str, needle: &Needle) -> Option<usize> {
        let text = self.text.as_ref();
        let mut found = needle.find(haystack)?;
        if self.stand_alone && std::ptr::eq(haystack, text) {
            return Some(text[..found].chars().count());
        }
        if let Some(offsets) = &self.offsets {
            let offsets = offsets.get_or_init(|| std::iter::once(0).chain(boundaries(text)).collect());
            loop {
                let index = offsets.partition_point(|&offset| offset < found);
                let aligned = *offsets.get(index)? == found;
                if aligned && offsets[index..].binary_search(&(found + needle.text().len())).is_ok() {
                    return Some(index);
                }
                let start = *offsets.get(index + usize::from(aligned))?;
                found = start + needle.find(&haystack[start..])?;
            }
        }
        let mut end = 0;
        for (position, start) in std::iter::once(0).chain(boundaries(text)).enumerate() {
            if start > found {
                found = start + needle.find(&haystack[start..])?;
            }
            if start == found {
                let target = start + needle.text().len();
                end = end.max(start);
                while end < target {
                    end = cluster_end(text, end);
                }
                if end == target {
                    return Some(position);
                }
            }
        }
        None
    }
}

#[test]
fn matches_start_and_end_on_character_boundaries() {
    for (text, needle, expected) in [
        ("आः", "आ", None),
        ("👨‍👩‍👧", "👩", None),
        ("e\u{301}", "e", None),
        ("a\u{200d}", "a", None),
        ("🇩🇪🇫🇷", "🇫🇷", Some(1)),
        ("🇦🇧🇧🇧", "🇧🇧", Some(1)),
        ("q\u{301}", "\u{301}", None),
        ("\u{301}q", "\u{301}", Some(0)),
        ("\r\n", "\n", None),
        ("a\u{200d}a", "a", Some(1)),
        ("👨‍👩‍👧👩", "👩", Some(1)),
        ("q\u{301}q", "q", Some(1)),
    ] {
        let needle = normalized(needle);
        for terms in [1, 60] {
            assert_eq!(
                Body::new(text, &mut String::new(), false).for_terms(terms).position(&Needle::new(&needle)),
                expected,
                "{needle:?} in {text:?}"
            );
        }
    }
}

pub(crate) fn snippet(text: &str, position: usize) -> Cow<'_, str> {
    if text.len() <= 140 || boundaries(text).nth(140).is_none() {
        return text.into();
    }
    let skip = position.saturating_sub(40);
    let start = if simple(text) && !text.contains('\r') {
        text.char_indices().nth(skip).map_or(text.len(), |(offset, _)| offset)
    } else {
        boundaries(text).take(skip).last().unwrap_or(0)
    };
    let rest = &text[start..];
    let end = boundaries(rest).nth(139).unwrap_or(rest.len());
    let prefix = if start == 0 { "" } else { "…" };
    let suffix = if end == rest.len() { "" } else { "…" };
    format!("{prefix}{}{suffix}", &rest[..end]).into()
}

#[test]
fn already_composed_text() {
    for s in ["حالت چطوره؟", "今日は雨です。", "메시지", "Καλημέρα"] {
        assert!(matches!(normalized(s), Cow::Borrowed(_)));
    }
    for c in '\0'..='\u{ffff}' {
        let text = format!("。{c}");
        assert_eq!(normalized(&text), normalize(&text), "U+{:04X}", c as u32);
    }
    for s in ["か\u{3099}", "가", "각", "ا\u{654}", "কো", "ো", "q\u{307}\u{323}", "K", "Ω", "👩‍💻"]
    {
        assert_eq!(normalized(s), normalize(s));
    }
}
