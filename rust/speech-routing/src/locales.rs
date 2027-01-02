use crate::languages::LANGUAGES;
use std::borrow::Cow;

const REGIONAL_INDICATOR_A: u32 = 0x1F1E6;

fn primary_region(name: &str) -> &str {
    match name {
        "en" => "us",
        "pt" => "br",
        "zh" | "yue" | "wuu" => "cn",
        "ar" => "sa",
        "uk" => "ua",
        "ja" => "jp",
        "ko" => "kr",
        "sv" => "se",
        "da" => "dk",
        "he" => "il",
        "el" => "gr",
        "cs" => "cz",
        "hi" => "in",
        "vi" => "vn",
        "ms" => "my",
        "ca" => "es",
        "nb" => "no",
        "fa" => "ir",
        "kk" => "kz",
        "et" => "ee",
        _ => name,
    }
}

fn alias(name: &str) -> Option<&'static str> {
    match name {
        "no" => Some("nb"),
        "tl" => Some("fil"),
        "iw" => Some("he"),
        _ => None,
    }
}

fn normalized_cow<'a>(identifier: &'a str) -> Cow<'a, str> {
    let base = identifier.split_once('@').map_or(identifier, |(head, _)| head);
    if base.is_ascii() {
        let bytes = base.as_bytes();
        if let Some(first) = bytes.iter().position(|&b| b == b'_' || b.is_ascii_uppercase()) {
            let mut out = String::with_capacity(base.len());
            out.push_str(&base[..first]);
            for &b in &bytes[first..] {
                out.push(if b == b'_' { '-' } else { char::from(b.to_ascii_lowercase()) });
            }
            return Cow::Owned(out);
        }
        return Cow::Borrowed(base);
    }
    Cow::Owned(base.replace('_', "-").chars().flat_map(char::to_lowercase).collect())
}

fn normalized_into<'a, 'b>(identifier: &'a str, stack: &'b mut [u8; 64]) -> Cow<'b, str>
where
    'a: 'b,
{
    let base = identifier.split_once('@').map_or(identifier, |(head, _)| head);
    if base.is_ascii() && base.len() <= stack.len() {
        let bytes = base.as_bytes();
        if let Some(first) = bytes.iter().position(|&b| b == b'_' || b.is_ascii_uppercase()) {
            let out = &mut stack[..bytes.len()];
            out[..first].copy_from_slice(&bytes[..first]);
            for (dst, &src) in out[first..].iter_mut().zip(&bytes[first..]) {
                *dst = if src == b'_' { b'-' } else { src.to_ascii_lowercase() };
            }
            if let Ok(text) = std::str::from_utf8(out) {
                return Cow::Borrowed(text);
            }
        } else {
            return Cow::Borrowed(base);
        }
    }
    normalized_cow(identifier)
}

fn parts(key: &str) -> impl DoubleEndedIterator<Item = &str> {
    key.split('-').filter(|part| !part.is_empty())
}

fn language_range(key: &str) -> (usize, usize) {
    let bytes = key.as_bytes();
    let Some(start) = bytes.iter().position(|&b| b != b'-') else {
        return (0, 0);
    };
    let end = bytes[start..].iter().position(|&b| b == b'-').map_or(bytes.len(), |n| start + n);
    (start, end)
}

fn language(key: &str) -> &str {
    parts(key).next().unwrap_or(key)
}

/// The flag of the region an identifier names.
pub fn flag(identifier: &str) -> Option<String> {
    let base = identifier.split_once('@').map_or(identifier, |(head, _)| head);
    let region: [u8; 2] = if base.is_ascii() {
        let bytes = base.as_bytes();
        let first_start = bytes.iter().position(|&b| !matches!(b, b'-' | b'_'))?;
        let first_end = first_start
            + bytes[first_start..].iter().position(|&b| matches!(b, b'-' | b'_'))?;
        let mut end = bytes.len();
        loop {
            while end > first_end && matches!(bytes[end - 1], b'-' | b'_') {
                end -= 1;
            }
            if end <= first_end {
                return None;
            }
            let mut start = end;
            while start > first_end && !matches!(bytes[start - 1], b'-' | b'_') {
                start -= 1;
            }
            if end - start == 2
                && bytes[start].is_ascii_alphabetic()
                && bytes[start + 1].is_ascii_alphabetic()
            {
                break [bytes[start].to_ascii_lowercase(), bytes[start + 1].to_ascii_lowercase()];
            }
            end = start;
        }
    } else {
        let key = normalized_cow(base);
        let is_region = |part: &&str| matches!(part.as_bytes(), [a, b] if a.is_ascii_lowercase() && b.is_ascii_lowercase());
        let mut iter = parts(&key);
        iter.next()?;
        let part = iter.rfind(is_region)?;
        let [a, b] = part.as_bytes() else {
            return None;
        };
        [*a, *b]
    };
    let mut out = String::with_capacity(8);
    out.push(char::from_u32(REGIONAL_INDICATOR_A + u32::from(region[0] - b'a'))?);
    out.push(char::from_u32(REGIONAL_INDICATOR_A + u32::from(region[1] - b'a'))?);
    Some(out)
}

#[derive(Clone, Copy)]
enum KeyRef<'a> {
    Borrowed(&'a str),
    Arena(usize, usize),
}

impl<'a> KeyRef<'a> {
    fn as_str(self, arena: &'a str) -> &'a str {
        match self {
            KeyRef::Borrowed(s) => s,
            KeyRef::Arena(start, end) => &arena[start..end],
        }
    }
}

struct Entry<'a> {
    name: &'a str,
    key: KeyRef<'a>,
    lang_start: usize,
    lang_end: usize,
}

impl<'a> Entry<'a> {
    fn new(name: &'a str, arena: &mut String, remain_hint: usize) -> (Self, bool) {
        let base = name.split_once('@').map_or(name, |(head, _)| head);
        let mut is_contiguous = true;
        let key = if base.is_ascii() {
            let bytes = base.as_bytes();
            let mut first_dirty = None;
            for (i, &b) in bytes.iter().enumerate() {
                if first_dirty.is_none() && (b == b'_' || b.is_ascii_uppercase()) {
                    first_dirty = Some(i);
                }
                is_contiguous &= b >= b'-';
            }
            if let Some(first) = first_dirty {
                if arena.capacity() == 0 {
                    arena.reserve(remain_hint);
                }
                let start = arena.len();
                arena.push_str(&base[..first]);
                for &b in &bytes[first..] {
                    arena.push(if b == b'_' { '-' } else { char::from(b.to_ascii_lowercase()) });
                }
                KeyRef::Arena(start, arena.len())
            } else {
                KeyRef::Borrowed(base)
            }
        } else {
            if arena.capacity() == 0 {
                arena.reserve(remain_hint);
            }
            let start = arena.len();
            for ch in base.chars() {
                if ch == '_' {
                    arena.push('-');
                } else {
                    for lower in ch.to_lowercase() {
                        arena.push(lower);
                    }
                }
            }
            is_contiguous = arena.as_bytes()[start..].iter().all(|&b| b >= b'-');
            KeyRef::Arena(start, arena.len())
        };
        let key_str = key.as_str(arena);
        let (lang_start, lang_end) = language_range(key_str);
        (Self { name, key, lang_start, lang_end }, is_contiguous)
    }

    fn key_str<'s>(&'s self, arena: &'s str) -> &'s str {
        self.key.as_str(arena)
    }

    fn lang<'s>(&'s self, arena: &'s str) -> &'s str {
        &self.key_str(arena)[self.lang_start..self.lang_end]
    }
}

struct LangGroup {
    lang_entry: usize,
    members: (usize, usize),
    bare: Option<usize>,
    primary: Option<usize>,
    min_index: usize,
}

/// The locales that the system recognizes speech in.
pub struct Locales<'a> {
    arena: String,
    supported: Vec<Entry<'a>>,
    order: Vec<usize>,
    lang_members: Vec<usize>,
    lang_groups: Vec<LangGroup>,
    letter_buckets: [(u32, u32); 26],
    system: Vec<(Entry<'a>, Option<usize>)>,
}

fn build_groups(
    sup_entries: &[Entry<'_>],
    arena: &str,
    members: &[usize],
    skip_invalid: bool,
) -> (Vec<LangGroup>, [(u32, u32); 26]) {
    let mut lang_groups: Vec<LangGroup> = Vec::with_capacity(members.len());
    let mut letter_buckets = [(0u32, 0u32); 26];
    let mut start = 0;
    while start < members.len() {
        let first_entry = members[start];
        if skip_invalid && (sup_entries[first_entry].lang_start != 0 || sup_entries[first_entry].lang_end == 0) {
            start += 1;
            continue;
        }
        let lang = sup_entries[first_entry].lang(arena);
        let mut end = start + 1;
        while end < members.len() {
            let entry = &sup_entries[members[end]];
            if skip_invalid && (entry.lang_start != 0 || entry.lang_end == 0) {
                break;
            }
            if entry.lang(arena) != lang {
                break;
            }
            end += 1;
        }
        let pr = primary_region(lang);
        let expected_len = lang.len() + 1 + pr.len();
        let mut bare = None;
        let mut bare_idx = usize::MAX;
        let mut primary = None;
        let mut primary_idx = usize::MAX;
        let mut min_index = first_entry;
        let mut min_name = sup_entries[first_entry].name;
        for &idx in &members[start..end] {
            let entry = &sup_entries[idx];
            let key = entry.key_str(arena);
            if idx < bare_idx && key.len() == lang.len() {
                bare = Some(idx);
                bare_idx = idx;
            }
            if idx < primary_idx
                && key.len() == expected_len
                && key.as_bytes()[lang.len()] == b'-'
                && key.ends_with(pr)
            {
                primary = Some(idx);
                primary_idx = idx;
            }
            if entry.name < min_name {
                min_name = entry.name;
                min_index = idx;
            }
        }
        let group_idx = lang_groups.len();
        if let Some(&b) = lang.as_bytes().first() {
            let slot = b.wrapping_sub(b'a');
            if slot < 26 && group_idx < u32::MAX as usize {
                let bucket = &mut letter_buckets[usize::from(slot)];
                if bucket.1 == 0 {
                    bucket.0 = group_idx as u32;
                }
                bucket.1 = (group_idx + 1) as u32;
            }
        }
        lang_groups.push(LangGroup { lang_entry: first_entry, members: (start, end), bare, primary, min_index });
        start = end;
    }
    (lang_groups, letter_buckets)
}

impl<'a> Locales<'a> {
    pub fn new(supported: &[&'a str], system: &[&'a str]) -> Self {
        let mut arena = String::new();
        let mut total_hint: usize = supported.iter().chain(system.iter()).map(|s| s.len()).sum();
        let mut sup_entries = Vec::with_capacity(supported.len());
        let mut contiguous = true;
        for &name in supported {
            let (entry, ok) = Entry::new(name, &mut arena, total_hint);
            total_hint = total_hint.saturating_sub(name.len());
            contiguous &= ok;
            sup_entries.push(entry);
        }
        let mut sys_raw = Vec::with_capacity(system.len());
        for &name in system {
            let (entry, _) = Entry::new(name, &mut arena, total_hint);
            total_hint = total_hint.saturating_sub(name.len());
            sys_raw.push(entry);
        }

        let mut order: Vec<usize> = (0..sup_entries.len()).collect();
        order.sort_unstable_by(|&a, &b| {
            sup_entries[a].key_str(&arena).cmp(sup_entries[b].key_str(&arena)).then_with(|| a.cmp(&b))
        });

        let (lang_members, lang_groups, letter_buckets) = if contiguous {
            let (groups, buckets) = build_groups(&sup_entries, &arena, &order, true);
            (Vec::new(), groups, buckets)
        } else {
            let mut members: Vec<usize> = (0..sup_entries.len())
                .filter(|&i| {
                    let entry = &sup_entries[i];
                    entry.lang_start == 0 && entry.lang_end > 0
                })
                .collect();
            members.sort_unstable_by(|&a, &b| {
                sup_entries[a].lang(&arena).cmp(sup_entries[b].lang(&arena)).then_with(|| a.cmp(&b))
            });
            let (groups, buckets) = build_groups(&sup_entries, &arena, &members, false);
            (members, groups, buckets)
        };

        let mut locales = Self {
            arena,
            supported: sup_entries,
            order,
            lang_members,
            lang_groups,
            letter_buckets,
            system: Vec::new(),
        };
        let mut sys = Vec::with_capacity(sys_raw.len());
        for entry in sys_raw {
            let resolved = locales.resolved_index(entry.key_str(&locales.arena));
            sys.push((entry, resolved));
        }
        locales.system = sys;
        locales
    }

    fn exact_index(&self, key: &str) -> Option<usize> {
        let arena = self.arena.as_str();
        let mut pos = self.order.binary_search_by(|&idx| self.supported[idx].key_str(arena).cmp(key)).ok()?;
        while pos > 0 && self.supported[self.order[pos - 1]].key_str(arena) == key {
            pos -= 1;
        }
        Some(self.order[pos])
    }

    fn group(&self, lang: &str) -> Option<&LangGroup> {
        let arena = self.arena.as_str();
        let slice = if let Some(&b) = lang.as_bytes().first() {
            let slot = b.wrapping_sub(b'a');
            if slot < 26 {
                let (lo, hi) = self.letter_buckets[usize::from(slot)];
                if lo == hi {
                    return None;
                }
                &self.lang_groups[lo as usize..hi as usize]
            } else {
                &self.lang_groups
            }
        } else {
            return None;
        };
        if slice.len() == 1 {
            let g = &slice[0];
            return (self.supported[g.lang_entry].lang(arena) == lang).then_some(g);
        }
        let pos = slice.binary_search_by(|g| self.supported[g.lang_entry].lang(arena).cmp(lang)).ok()?;
        Some(&slice[pos])
    }

    fn resolved_index(&self, key: &str) -> Option<usize> {
        if !key.is_empty() && !key.contains('-') {
            let group = self.group(key)?;
            return Some(group.bare.or(group.primary).unwrap_or(group.min_index));
        }
        if let Some(exact) = self.exact_index(key) {
            return Some(exact);
        }
        let mut iter = parts(key);
        let lang = iter.next()?;
        let group = self.group(lang)?;
        if let Some(region) = iter.next_back() {
            let arena = self.arena.as_str();
            let members = if self.lang_members.is_empty() { &self.order } else { &self.lang_members };
            let mut best = None;
            for &idx in &members[group.members.0..group.members.1] {
                if self.supported[idx].key_str(arena).strip_suffix(region).is_some_and(|rest| rest.ends_with('-'))
                    && best.is_none_or(|b| idx < b)
                {
                    best = Some(idx);
                }
            }
            if best.is_some() {
                return best;
            }
        }
        Some(group.primary.unwrap_or(group.min_index))
    }

    fn resolve_single_index(&self, key: &str) -> Option<usize> {
        let is_regional = key.contains('-');
        if !is_regional {
            let lang = language(key);
            let arena = self.arena.as_str();
            for (sys, resolved) in &self.system {
                if sys.lang(arena) == lang
                    && let Some(idx) = resolved
                {
                    return Some(*idx);
                }
            }
        }
        self.resolved_index(key)
    }

    fn of_language_index(&self, codes: &[&str]) -> Option<usize> {
        let mut stack = [0u8; 64];
        for &code in codes {
            let key = normalized_into(code, &mut stack);
            if let Some(idx) = self.resolve_single_index(&key) {
                return Some(idx);
            }
            if let Some(aliased) = alias(&key)
                && let Some(idx) = self.resolve_single_index(aliased)
            {
                return Some(idx);
            }
        }
        None
    }

    /// The supported locale of a language, in the region that the system prefers for it.
    pub fn of_language(&self, codes: &[&str]) -> Option<&'a str> {
        self.of_language_index(codes).map(|idx| self.supported[idx].name)
    }

    /// The locales to listen in when no language is chosen: of the suggested languages, the chat and the system.
    pub fn automatic(&self, suggested: &[&str], chat: &str) -> Vec<&'a str> {
        let arena = self.arena.as_str();
        let mut languages: Vec<&str> = Vec::new();
        let mut result = Vec::new();
        let mut push_index = |idx: usize| {
            let entry = &self.supported[idx];
            let own = entry.lang(arena);
            if !languages.contains(&own) {
                languages.push(own);
                result.push(entry.name);
            }
        };
        let mut stack = [0u8; 64];
        for &name in suggested {
            let key = normalized_into(name, &mut stack);
            if let Some(idx) = self.resolved_index(&key).or_else(|| self.resolved_index(alias(&key)?)) {
                push_index(idx);
            }
        }
        if !chat.is_empty() {
            let key = normalized_into(chat, &mut stack);
            let chat_key = match self.resolved_index(&key) {
                None => alias(&key).unwrap_or(&key),
                Some(_) => &key,
            };
            let chat_lang = language(chat_key);
            let regional = self.system.iter().find(|(sys, _)| sys.lang(arena) == chat_lang);
            let resolved = match regional {
                Some((_, idx)) => *idx,
                None => self.resolved_index(chat_key),
            };
            if let Some(idx) = resolved {
                push_index(idx);
            }
        }
        for (_, resolved) in &self.system {
            if let Some(idx) = resolved {
                push_index(*idx);
            }
        }
        result
    }

    /// The translated languages that speech is recognized in: their places in `LANGUAGES` and their locales.
    pub fn menu(&self) -> Vec<(usize, &'a str)> {
        let mut menu: Vec<(usize, &str)> = Vec::new();
        let mut seen_low = 0u64;
        for (place, (_, codes)) in LANGUAGES.iter().enumerate() {
            if let Some(idx) = self.of_language_index(codes) {
                let locale = self.supported[idx].name;
                if idx < 64 {
                    let bit = 1u64 << idx;
                    if seen_low & bit != 0 {
                        continue;
                    }
                    seen_low |= bit;
                    if self.supported.len() <= 64 || menu.iter().all(|(_, known)| *known != locale) {
                        menu.push((place, locale));
                    }
                } else if menu.iter().all(|(_, known)| *known != locale) {
                    menu.push((place, locale));
                }
            }
        }
        menu
    }
}
