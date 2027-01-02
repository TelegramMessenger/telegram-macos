use std::borrow::{Borrow, Cow};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};
use std::ops::{Bound, Range};
use std::sync::Arc;

/// Multiply-rotate hasher over eight-byte words for the screen-name sets of one search.
#[derive(Default)]
struct ScreenHasher(u64);

impl ScreenHasher {
    #[inline(always)]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

impl Hasher for ScreenHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let (words, tail) = bytes.as_chunks::<8>();
        for &word in words {
            self.add(u64::from_le_bytes(word));
        }
        if !tail.is_empty() {
            let word = if let Some(last) = bytes.last_chunk::<8>() {
                u64::from_le_bytes(*last)
            } else if let Some(low) = tail.first_chunk::<4>() {
                let high = tail.last_chunk::<4>().unwrap_or(low);
                u64::from(u32::from_le_bytes(*low)) | u64::from(u32::from_le_bytes(*high)) << 32
            } else {
                let (first, middle, last) = (tail[0], tail[tail.len() / 2], tail[tail.len() - 1]);
                u64::from(first) | u64::from(middle) << 8 | u64::from(last) << 16
            };
            self.add(word);
        }
    }

    #[inline]
    fn write_u8(&mut self, value: u8) {
        self.add(u64::from(value));
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0.rotate_left(26)
    }
}

type ScreenSet<'a> = HashSet<&'a str, BuildHasherDefault<ScreenHasher>>;

pub struct File<'a> {
    pub screens: &'a [&'a str],
    pub line_lengths: &'a [usize],
    pub uses: &'a [KeyUses<'a>],
}

pub struct KeyUses<'a> {
    pub key: &'a str,
    pub shown: &'a [&'a [i64]],
    pub more: &'a [i64],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Example<'a> {
    pub screen: &'a str,
    pub file: usize,
    pub line_index: usize,
    pub line: i64,
    pub uses: i64,
    pub key: &'a str,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Found<'a> {
    pub keys: Vec<&'a str>,
    pub examples: Vec<Example<'a>>,
    pub other_screens: Vec<&'a str>,
    pub screen_count: usize,
    pub suggestions: Vec<&'a str>,
}

#[derive(Default)]
struct Entry<'a> {
    examples: Vec<(usize, Example<'a>)>,
    others: Vec<&'a str>,
}

impl Entry<'_> {
    fn count(&self) -> usize {
        self.examples.len() + self.others.len()
    }
}

struct SearchEntry<'a> {
    start: usize,
    len: usize,
    mask: u64,
    count: u16,
    shape: u8,
    key: &'a str,
}

struct WordQuery {
    range: Range<usize>,
    mask: u64,
    in_bare: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Key<'a>(&'a str);

impl Borrow<str> for Key<'_> {
    fn borrow(&self) -> &str {
        self.0
    }
}

pub struct Index<'a> {
    keys: BTreeMap<Key<'a>, Entry<'a>>,
    lower_buf: Vec<u8>,
    searchable: Vec<SearchEntry<'a>>,
    literal_buf: Vec<u8>,
    literals: HashMap<String, Vec<(Range<usize>, &'a str)>>,
}

const BYTE_BITS: [u64; 256] = {
    let mut table = [0u64; 256];
    let mut i = 0usize;
    while i < 256 {
        let b = i as u8;
        let bit = if b >= b'a' && b <= b'z' {
            b - b'a'
        } else if b >= b'0' && b <= b'9' {
            26 + (b - b'0')
        } else {
            match b {
                b'.' => 36,
                b'_' => 37,
                b' ' => 38,
                b'-' => 39,
                b':' => 40,
                _ => 41 + (b % 23),
            }
        };
        table[i] = 1u64 << bit;
        i += 1;
    }
    table
};

fn signature(bytes: &[u8]) -> u64 {
    let mut mask = 0u64;
    for &b in bytes {
        mask |= BYTE_BITS[usize::from(b)];
    }
    mask
}

fn contains_bytes(haystack: &[u8], needle: &[u8]) -> bool {
    let Some((&first, rest)) = needle.split_first() else {
        return true;
    };
    let Some(limit) = haystack.len().checked_sub(needle.len()) else {
        return false;
    };
    let Some((&last, middle)) = rest.split_last() else {
        return haystack.contains(&first);
    };
    let last_off = needle.len() - 1;
    let mut pos = 0;
    while pos <= limit {
        if haystack[pos] == first
            && haystack[pos + last_off] == last
            && haystack[pos + 1..pos + last_off] == *middle
        {
            return true;
        }
        pos += 1;
    }
    false
}

fn top_insert<K>(top: &mut Vec<(usize, K)>, rank: usize, key: K) {
    if top.len() == 8 && rank <= top[7].0 {
        return;
    }
    let pos = top.iter().position(|(r, _)| rank > *r).unwrap_or(top.len());
    if top.len() == 8 {
        top.pop();
    }
    top.insert(pos, (rank, key));
}

fn is_plain(text: &str) -> bool {
    text.is_ascii() && !text.contains(['\r', '\0'])
}

fn is_space(c: char) -> bool {
    c == ' ' || c == '\t'
}

fn is_space_or_newline(c: char) -> bool {
    is_space(c) || matches!(c, '\n' | '\x0b' | '\x0c' | '\r')
}

fn starts_uppercase(text: &str) -> bool {
    text.starts_with(|c: char| c.is_ascii_uppercase())
}

impl<'a> Index<'a> {
    pub fn new(files: &[File<'a>]) -> Option<Self> {
        let mut keys: BTreeMap<Key<'a>, Entry<'a>> = BTreeMap::new();
        for (file, content) in files.iter().enumerate() {
            let screen = |index: i64| content.screens.get(usize::try_from(index).ok()?).copied();
            if !content.screens.iter().all(|name| is_plain(name)) {
                return None;
            }
            for uses in content.uses {
                if !is_plain(uses.key) {
                    return None;
                }
                let mut local = Entry::default();
                for item in uses.shown {
                    let &[screen_index, line, line_index, count] = *item else {
                        continue;
                    };
                    let line_index = usize::try_from(line_index).ok();
                    let line_index = line_index.filter(|index| *index < content.line_lengths.len());
                    let (Some(screen), Some(line_index)) = (screen(screen_index), line_index)
                    else {
                        continue;
                    };
                    let example = Example {
                        screen,
                        file,
                        line_index,
                        line,
                        uses: count,
                        key: uses.key,
                    };
                    let length = content.line_lengths[line_index];
                    local.examples.push((length, example));
                }
                for name in uses.more.iter().filter_map(|index| screen(*index)) {
                    local.others.push(name);
                }
                if !local.examples.is_empty() || !local.others.is_empty() {
                    let slot = keys.entry(Key(uses.key)).or_default();
                    if slot.examples.is_empty() && slot.others.is_empty() {
                        *slot = local;
                    } else {
                        slot.examples.extend(local.examples);
                        slot.others.extend(local.others);
                    }
                }
            }
        }
        let mut lower_buf = Vec::new();
        let mut searchable = Vec::with_capacity(keys.len());
        let mut literal_buf = Vec::new();
        let mut literals: HashMap<String, Vec<(Range<usize>, &'a str)>> = HashMap::new();
        for (&Key(key), entry) in &keys {
            if key.as_bytes().contains(&b':') {
                let base = literal_buf.len();
                literal_buf.extend(key.bytes().map(|b| b.to_ascii_lowercase()));
                let end = literal_buf.len();
                let full = &literal_buf[base..end];
                for (rel, &b) in full.iter().enumerate() {
                    if b == b':' {
                        let prefix = std::str::from_utf8(&full[..rel]).unwrap_or("");
                        literals
                            .entry(prefix.to_owned())
                            .or_default()
                            .push((base + rel + 1..end, key));
                    }
                }
            } else {
                let start = lower_buf.len();
                lower_buf.extend(key.bytes().map(|b| b.to_ascii_lowercase()));
                let end = lower_buf.len();
                let mask = signature(&lower_buf[start..end]);
                searchable.push(SearchEntry {
                    start,
                    len: end - start,
                    mask,
                    count: entry.count().min(999) as u16,
                    shape: shape(key),
                    key,
                });
            }
        }
        Some(Self {
            keys,
            lower_buf,
            searchable,
            literal_buf,
            literals,
        })
    }

    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }

    pub fn screens(&self, key: &str) -> Vec<&'a str> {
        let Some(entry) = self.keys.get(key) else {
            return Vec::new();
        };
        entry
            .examples
            .iter()
            .map(|(_, example)| example.screen)
            .chain(entry.others.iter().copied())
            .collect()
    }

    pub fn keys_for(&self, query: &str) -> Option<(Vec<&'a str>, Vec<&'a str>)> {
        if !is_plain(query) {
            return None;
        }
        let (symbol, literal) = parse(query);
        if symbol.is_empty() {
            return Some(Default::default());
        }
        let exact = |name: &str| self.keys.get_key_value(name).map(|(key, _)| key.0);
        let mut keys: Vec<&str> = exact(&symbol).into_iter().collect();
        if !symbol.starts_with('.') && !symbol.starts_with("on ") {
            if symbol.contains('.') {
                if keys.is_empty() {
                    let mut prefix = String::with_capacity(symbol.len() + 1);
                    prefix.push_str(&symbol);
                    prefix.push('.');
                    keys = self
                        .keys
                        .range::<str, _>((Bound::Included(prefix.as_str()), Bound::Unbounded))
                        .take_while(|(key, _)| key.0.starts_with(prefix.as_str()))
                        .map(|(key, _)| key.0)
                        .collect();
                }
            } else if !starts_uppercase(&symbol) {
                keys.clear();
                let mut buf = String::with_capacity(symbol.len() + 3);
                buf.push('.');
                buf.push_str(&symbol);
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
                buf.clear();
                buf.push(symbol.as_bytes()[0].to_ascii_uppercase() as char);
                buf.push_str(&symbol[1..]);
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
                buf.clear();
                buf.push_str("on ");
                buf.push_str(&symbol);
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
            }
        }
        if let Some(needle) = literal.map(str::to_ascii_lowercase) {
            let needle = needle.as_bytes();
            let mut matched = Vec::new();
            let mut lower_key = String::new();
            for key in keys {
                lower_key.clear();
                lower_key.extend(key.bytes().map(|b| b.to_ascii_lowercase() as char));
                if let Some(list) = self.literals.get(lower_key.as_str()) {
                    for (range, full_key) in list {
                        if contains_bytes(&self.literal_buf[range.clone()], needle) {
                            matched.push(*full_key);
                        }
                    }
                }
            }
            keys = matched;
        }
        let suggestions = if keys.is_empty() {
            self.suggestions(&symbol)
        } else {
            Vec::new()
        };
        Some((keys, suggestions))
    }

    fn suggestions(&self, symbol: &str) -> Vec<&'a str> {
        let bare = symbol.trim_matches('.');
        if bare.len() < 3 {
            return Vec::new();
        }
        let bare_bytes: Vec<u8> = bare.bytes().map(|b| b.to_ascii_lowercase()).collect();
        let bare_mask = signature(&bare_bytes);
        let (word_buf, words) = collect_words_ascii(symbol, &bare_bytes);
        let words_in_bare = words.iter().filter(|w| w.in_bare).count();
        let wanted = shape(symbol);
        let max_with_bare = (words.len() + 5) * 1000;
        let max_without_bare = (words.len() + 1) * 1000;
        let mut top: Vec<(usize, &'a str)> = Vec::with_capacity(8);
        for entry in &self.searchable {
            let count = usize::from(entry.count);
            if top.len() == 8 && max_with_bare + count <= top[7].0 {
                continue;
            }
            let lower = &self.lower_buf[entry.start..entry.start + entry.len];
            let has_bare = (entry.mask & bare_mask) == bare_mask
                && contains_bytes(lower, &bare_bytes);
            if !has_bare && top.len() == 8 && max_without_bare + count <= top[7].0 {
                continue;
            }
            let mut found = 0usize;
            if has_bare {
                found += words_in_bare;
                for w in &words {
                    if !w.in_bare && (entry.mask & w.mask) == w.mask {
                        let wb = &word_buf[w.range.clone()];
                        if contains_bytes(lower, wb) {
                            found += 1;
                        }
                    }
                }
            } else {
                for w in &words {
                    if !(w.in_bare && w.range.len() == bare_bytes.len())
                        && (entry.mask & w.mask) == w.mask
                    {
                        let wb = &word_buf[w.range.clone()];
                        if contains_bytes(lower, wb) {
                            found += 1;
                        }
                    }
                }
            }
            let score = found + if has_bare { 4 } else { 0 };
            if score > 0 {
                let score = score + usize::from(entry.shape == wanted);
                top_insert(&mut top, score * 1000 + count, entry.key);
            }
        }
        top.into_iter().map(|(_, key)| key).collect()
    }

    pub fn search(&self, query: &str, limit: usize, others: usize) -> Option<Found<'a>> {
        let (keys, suggestions) = self.keys_for(query)?;
        if keys.is_empty() {
            return Some(Found {
                keys,
                examples: Vec::new(),
                other_screens: Vec::new(),
                screen_count: 0,
                suggestions,
            });
        }
        let mut seen = ScreenSet::default();
        let mut unique = Vec::new();
        for key in &keys {
            if let Some(entry) = self.keys.get(*key) {
                for item in &entry.examples {
                    if seen.insert(item.1.screen) {
                        unique.push(item);
                    }
                }
            }
        }
        let cmp = |a: &&(usize, Example<'_>), b: &&(usize, Example<'_>)| {
            a.0.cmp(&b.0).then(a.1.screen.cmp(b.1.screen))
        };
        let examples: Vec<Example> = if limit == 0 || unique.is_empty() {
            Vec::new()
        } else {
            if unique.len() > limit {
                unique.select_nth_unstable_by(limit - 1, cmp);
                unique.truncate(limit);
            }
            unique.sort_by(cmp);
            unique.into_iter().map(|(_, example)| *example).collect()
        };
        let mut other_screens = Vec::new();
        let screen_count = if others == 0 {
            for key in &keys {
                if let Some(entry) = self.keys.get(*key) {
                    for &screen in &entry.others {
                        seen.insert(screen);
                    }
                }
            }
            seen.len()
        } else {
            let shown_set: Option<ScreenSet> = (examples.len() > 8)
                .then(|| examples.iter().map(|example| example.screen).collect());
            seen.clear();
            for key in &keys {
                if let Some(entry) = self.keys.get(*key) {
                    for screen in entry
                        .examples
                        .iter()
                        .map(|(_, example)| example.screen)
                        .chain(entry.others.iter().copied())
                    {
                        if seen.insert(screen) && other_screens.len() < others {
                            let is_shown = match &shown_set {
                                Some(set) => set.contains(screen),
                                None => examples.iter().any(|e| e.screen == screen),
                            };
                            if !is_shown {
                                other_screens.push(screen);
                            }
                        }
                    }
                }
            }
            seen.len()
        };
        Some(Found {
            keys,
            examples,
            other_screens,
            screen_count,
            suggestions,
        })
    }
}

fn collect_words_ascii(symbol: &str, bare_bytes: &[u8]) -> (Vec<u8>, Vec<WordQuery>) {
    let mut buf = Vec::with_capacity(symbol.len());
    let mut words = Vec::new();
    let mut start = 0usize;
    let mut previous = None;
    let flush = |buf: &mut Vec<u8>, words: &mut Vec<WordQuery>, start: usize| {
        if buf.len() - start >= 3 {
            let slice = &buf[start..];
            words.push(WordQuery {
                range: start..buf.len(),
                mask: signature(slice),
                in_bare: contains_bytes(bare_bytes, slice),
            });
        } else {
            buf.truncate(start);
        }
    };
    for b in symbol.bytes() {
        if matches!(b, b' ' | b'.' | b'_') {
            if buf.len() > start {
                flush(&mut buf, &mut words, start);
                start = buf.len();
            }
            previous = Some(b);
            continue;
        }
        if b.is_ascii_uppercase() && previous.is_some_and(|p: u8| !p.is_ascii_uppercase()) && buf.len() > start {
            flush(&mut buf, &mut words, start);
            start = buf.len();
        }
        buf.push(b.to_ascii_lowercase());
        previous = Some(b);
    }
    if buf.len() > start {
        flush(&mut buf, &mut words, start);
    }
    (buf, words)
}

fn shape(key: &str) -> u8 {
    match key {
        _ if key.starts_with('.') => 0,
        _ if key.starts_with("on ") => 1,
        _ if starts_uppercase(key) => 2,
        _ => 3,
    }
}

fn parse(raw: &str) -> (Cow<'_, str>, Option<&str>) {
    let mut text = raw.trim_matches(is_space_or_newline).trim_matches('`');
    let mut literal = None;
    if let Some((head, rest)) = text.split_once('(') {
        if let Some(body) = rest.trim_matches(is_space).strip_prefix('"') {
            let body = body.split('"').next().unwrap_or_default();
            literal = (!body.is_empty()).then_some(body);
        }
        text = head;
    }
    let text = text.trim_matches([' ', '{', '}', '(', ')']);
    if let Some(rest) = text.strip_prefix("on ") {
        let trimmed = rest.trim_matches(is_space);
        let symbol = if trimmed.len() == rest.len() {
            Cow::Borrowed(text)
        } else {
            Cow::Owned(format!("on {trimmed}"))
        };
        return (symbol, literal);
    }
    let is_modifier = literal.is_some()
        && !text.contains('.')
        && text.starts_with(|c: char| c.is_ascii_lowercase());
    (
        if is_modifier {
            Cow::Owned(format!(".{text}"))
        } else {
            Cow::Borrowed(text)
        },
        literal,
    )
}

pub struct OwnedKeyUses {
    pub key: Arc<str>,
    pub shown: Vec<[i64; 4]>,
    pub more: Vec<i64>,
}

pub struct OwnedFile {
    pub screens: Vec<Arc<str>>,
    pub line_lengths: Vec<usize>,
    pub uses: Vec<OwnedKeyUses>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OwnedExample {
    pub screen: Arc<str>,
    pub file: usize,
    pub line_index: usize,
    pub line: i64,
    pub uses: i64,
    pub key: Arc<str>,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct OwnedFound {
    pub keys: Vec<Arc<str>>,
    pub examples: Vec<OwnedExample>,
    pub other_screens: Vec<Arc<str>>,
    pub screen_count: usize,
    pub suggestions: Vec<Arc<str>>,
}

#[derive(Default)]
struct OwnedEntry {
    examples: Vec<(usize, OwnedExample)>,
    others: Vec<Arc<str>>,
}

impl OwnedEntry {
    fn count(&self) -> usize {
        self.examples.len() + self.others.len()
    }
}

struct OwnedSearchEntry {
    start: usize,
    len: usize,
    mask: u64,
    count: u16,
    shape: u8,
    key: Arc<str>,
}

pub struct OwnedIndex {
    keys: BTreeMap<Arc<str>, OwnedEntry>,
    lower_buf: Vec<u8>,
    searchable: Vec<OwnedSearchEntry>,
    literal_buf: Vec<u8>,
    literals: HashMap<String, Vec<(Range<usize>, Arc<str>)>>,
}

fn is_upper(c: char) -> bool {
    c.is_uppercase()
}

fn collect_words_unicode(symbol: &str, bare_bytes: &[u8]) -> (Vec<u8>, Vec<WordQuery>) {
    if symbol.is_ascii() {
        return collect_words_ascii(symbol, bare_bytes);
    }
    let mut buf = Vec::with_capacity(symbol.len());
    let mut words = Vec::new();
    let mut word_start = 0usize;
    let mut previous = None;
    let flush = |start: usize, end: usize, buf: &mut Vec<u8>, words: &mut Vec<WordQuery>| {
        let part = &symbol[start..end];
        if part.is_empty() {
            return;
        }
        let lowered = part.to_lowercase();
        if lowered.chars().count() >= 3 {
            let start = buf.len();
            let bytes = lowered.as_bytes();
            buf.extend_from_slice(bytes);
            words.push(WordQuery {
                range: start..buf.len(),
                mask: signature(bytes),
                in_bare: contains_bytes(bare_bytes, bytes),
            });
        }
    };
    for (idx, c) in symbol.char_indices() {
        if matches!(c, ' ' | '.' | '_') {
            flush(word_start, idx, &mut buf, &mut words);
            word_start = idx + c.len_utf8();
            previous = Some(c);
            continue;
        }
        if is_upper(c) && previous.is_some_and(|p: char| !is_upper(p)) {
            flush(word_start, idx, &mut buf, &mut words);
            word_start = idx;
        }
        previous = Some(c);
    }
    flush(word_start, symbol.len(), &mut buf, &mut words);
    (buf, words)
}

fn shape_unicode(key: &str) -> u8 {
    if key.starts_with('.') {
        0
    } else if key.starts_with("on ") {
        1
    } else if key.chars().next().is_some_and(is_upper) {
        2
    } else {
        3
    }
}

fn parse_unicode(raw: &str) -> (Cow<'_, str>, Option<&str>) {
    let mut text = raw.trim_matches(char::is_whitespace).trim_matches('`');
    let mut literal = None;
    if let Some((head, rest)) = text.split_once('(') {
        if let Some(body) = rest
            .trim_matches(|c: char| c.is_whitespace() && c != '\n' && c != '\r')
            .strip_prefix('"')
        {
            let body = body.split('"').next().unwrap_or_default();
            literal = (!body.is_empty()).then_some(body);
        }
        text = head;
    }
    let text = text.trim_matches([' ', '{', '}', '(', ')']);
    if let Some(rest) = text.strip_prefix("on ") {
        let trimmed = rest.trim_matches(|c: char| c.is_whitespace() && c != '\n' && c != '\r');
        let symbol = if trimmed.len() == rest.len() {
            Cow::Borrowed(text)
        } else {
            Cow::Owned(format!("on {trimmed}"))
        };
        return (symbol, literal);
    }
    let is_modifier = literal.is_some()
        && !text.contains('.')
        && text.chars().next().is_some_and(char::is_lowercase);
    (
        if is_modifier {
            Cow::Owned(format!(".{text}"))
        } else {
            Cow::Borrowed(text)
        },
        literal,
    )
}

impl OwnedIndex {
    pub fn new(files: Vec<OwnedFile>) -> Self {
        let mut keys: BTreeMap<Arc<str>, OwnedEntry> = BTreeMap::new();
        for (file, content) in files.into_iter().enumerate() {
            let screen = |index: i64| {
                usize::try_from(index)
                    .ok()
                    .and_then(|i| content.screens.get(i))
                    .cloned()
            };
            for uses in content.uses {
                let mut local = OwnedEntry::default();
                let key = uses.key;
                for [screen_index, line, line_index, count] in uses.shown {
                    let line_index = usize::try_from(line_index)
                        .ok()
                        .filter(|index| *index < content.line_lengths.len());
                    let (Some(screen), Some(line_index)) = (screen(screen_index), line_index)
                    else {
                        continue;
                    };
                    let example = OwnedExample {
                        screen,
                        file,
                        line_index,
                        line,
                        uses: count,
                        key: Arc::clone(&key),
                    };
                    let length = content.line_lengths[line_index];
                    local.examples.push((length, example));
                }
                for name in uses.more.into_iter().filter_map(&screen) {
                    local.others.push(name);
                }
                if !local.examples.is_empty() || !local.others.is_empty() {
                    let slot = keys.entry(key).or_default();
                    if slot.examples.is_empty() && slot.others.is_empty() {
                        *slot = local;
                    } else {
                        slot.examples.extend(local.examples);
                        slot.others.extend(local.others);
                    }
                }
            }
        }
        let mut lower_buf = Vec::new();
        let mut searchable = Vec::with_capacity(keys.len());
        let mut literal_buf = Vec::new();
        let mut literals: HashMap<String, Vec<(Range<usize>, Arc<str>)>> = HashMap::new();
        let mut scratch = String::new();
        for (key, entry) in &keys {
            let lower_str: &str = if key.is_ascii() {
                scratch.clear();
                scratch.reserve(key.len());
                for b in key.bytes() {
                    scratch.push(b.to_ascii_lowercase() as char);
                }
                scratch.as_str()
            } else {
                scratch = key.to_lowercase();
                scratch.as_str()
            };
            let bytes = lower_str.as_bytes();
            if bytes.contains(&b':') {
                let base = literal_buf.len();
                literal_buf.extend_from_slice(bytes);
                let end = literal_buf.len();
                for (rel, &b) in bytes.iter().enumerate() {
                    if b == b':' {
                        literals
                            .entry(lower_str[..rel].to_owned())
                            .or_default()
                            .push((base + rel + 1..end, Arc::clone(key)));
                    }
                }
            } else {
                let start = lower_buf.len();
                lower_buf.extend_from_slice(bytes);
                let mask = signature(bytes);
                searchable.push(OwnedSearchEntry {
                    start,
                    len: bytes.len(),
                    mask,
                    count: entry.count().min(999) as u16,
                    shape: shape_unicode(key),
                    key: Arc::clone(key),
                });
            }
        }
        Self {
            keys,
            lower_buf,
            searchable,
            literal_buf,
            literals,
        }
    }

    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }

    pub fn screens(&self, key: &str) -> Vec<Arc<str>> {
        let Some(entry) = self.keys.get(key) else {
            return Vec::new();
        };
        entry
            .examples
            .iter()
            .map(|(_, example)| Arc::clone(&example.screen))
            .chain(entry.others.iter().cloned())
            .collect()
    }

    pub fn keys_for(&self, query: &str) -> (Vec<Arc<str>>, Vec<Arc<str>>) {
        let (symbol, literal) = parse_unicode(query);
        if symbol.is_empty() {
            return Default::default();
        }
        let exact = |name: &str| {
            self.keys
                .get_key_value(name)
                .map(|(key, _)| Arc::clone(key))
        };
        let mut keys: Vec<Arc<str>> = exact(&symbol).into_iter().collect();
        if !symbol.starts_with('.') && !symbol.starts_with("on ") {
            if symbol.contains('.') {
                if keys.is_empty() {
                    let mut prefix = String::with_capacity(symbol.len() + 1);
                    prefix.push_str(&symbol);
                    prefix.push('.');
                    keys = self
                        .keys
                        .range::<str, _>((Bound::Included(prefix.as_str()), Bound::Unbounded))
                        .take_while(|(key, _)| key.starts_with(prefix.as_str()))
                        .map(|(key, _)| Arc::clone(key))
                        .collect();
                }
            } else if !symbol.chars().next().is_some_and(is_upper) {
                keys.clear();
                let mut buf = String::with_capacity(symbol.len() + 3);
                buf.push('.');
                buf.push_str(&symbol);
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
                buf.clear();
                if symbol.is_ascii() {
                    buf.push(symbol.as_bytes()[0].to_ascii_uppercase() as char);
                    buf.push_str(&symbol[1..]);
                } else {
                    let mut chars = symbol.chars();
                    if let Some(first) = chars.next() {
                        for uc in first.to_uppercase() {
                            buf.push(uc);
                        }
                        buf.push_str(chars.as_str());
                    }
                }
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
                buf.clear();
                buf.push_str("on ");
                buf.push_str(&symbol);
                if let Some(key) = exact(&buf) {
                    keys.push(key);
                }
            }
        }
        if let Some(needle) = literal.map(str::to_lowercase) {
            let needle = needle.as_bytes();
            let mut matched = Vec::new();
            let mut lower_key = String::new();
            for key in keys {
                let prefix = if key.is_ascii() {
                    lower_key.clear();
                    lower_key.extend(key.bytes().map(|b| b.to_ascii_lowercase() as char));
                    lower_key.as_str()
                } else {
                    lower_key = key.to_lowercase();
                    lower_key.as_str()
                };
                if let Some(list) = self.literals.get(prefix) {
                    for (range, full_key) in list {
                        if contains_bytes(&self.literal_buf[range.clone()], needle) {
                            matched.push(Arc::clone(full_key));
                        }
                    }
                }
            }
            keys = matched;
        }
        let suggestions = if keys.is_empty() {
            self.suggestions(&symbol)
        } else {
            Vec::new()
        };
        (keys, suggestions)
    }

    fn suggestions(&self, symbol: &str) -> Vec<Arc<str>> {
        let bare = symbol.trim_matches('.').to_lowercase();
        if bare.chars().count() < 3 {
            return Vec::new();
        }
        let bare_bytes = bare.as_bytes();
        let bare_mask = signature(bare_bytes);
        let (word_buf, words) = collect_words_unicode(symbol, bare_bytes);
        let words_in_bare = words.iter().filter(|w| w.in_bare).count();
        let wanted = shape_unicode(symbol);
        let max_with_bare = (words.len() + 5) * 1000;
        let max_without_bare = (words.len() + 1) * 1000;
        let mut top: Vec<(usize, &Arc<str>)> = Vec::with_capacity(8);
        for entry in &self.searchable {
            let count = usize::from(entry.count);
            if top.len() == 8 && max_with_bare + count <= top[7].0 {
                continue;
            }
            let lower = &self.lower_buf[entry.start..entry.start + entry.len];
            let has_bare = (entry.mask & bare_mask) == bare_mask
                && contains_bytes(lower, bare_bytes);
            if !has_bare && top.len() == 8 && max_without_bare + count <= top[7].0 {
                continue;
            }
            let mut found = 0usize;
            if has_bare {
                found += words_in_bare;
                for w in &words {
                    if !w.in_bare && (entry.mask & w.mask) == w.mask {
                        let wb = &word_buf[w.range.clone()];
                        if contains_bytes(lower, wb) {
                            found += 1;
                        }
                    }
                }
            } else {
                for w in &words {
                    if !(w.in_bare && w.range.len() == bare_bytes.len())
                        && (entry.mask & w.mask) == w.mask
                    {
                        let wb = &word_buf[w.range.clone()];
                        if contains_bytes(lower, wb) {
                            found += 1;
                        }
                    }
                }
            }
            let score = found + if has_bare { 4 } else { 0 };
            if score > 0 {
                let score = score + usize::from(entry.shape == wanted);
                top_insert(&mut top, score * 1000 + count, &entry.key);
            }
        }
        top.into_iter().map(|(_, key)| Arc::clone(key)).collect()
    }

    pub fn search(&self, query: &str, limit: usize, others: usize) -> OwnedFound {
        let (keys, suggestions) = self.keys_for(query);
        if keys.is_empty() {
            return OwnedFound {
                keys,
                examples: Vec::new(),
                other_screens: Vec::new(),
                screen_count: 0,
                suggestions,
            };
        }
        let mut seen: HashSet<&str> = HashSet::new();
        let mut unique = Vec::new();
        for key in &keys {
            if let Some(entry) = self.keys.get(key.as_ref()) {
                for item in &entry.examples {
                    if seen.insert(item.1.screen.as_ref()) {
                        unique.push(item);
                    }
                }
            }
        }
        let cmp = |a: &&(usize, OwnedExample), b: &&(usize, OwnedExample)| {
            a.0.cmp(&b.0).then(a.1.screen.cmp(&b.1.screen))
        };
        let examples: Vec<OwnedExample> = if limit == 0 || unique.is_empty() {
            Vec::new()
        } else {
            if unique.len() > limit {
                unique.select_nth_unstable_by(limit - 1, cmp);
                unique.truncate(limit);
            }
            unique.sort_by(cmp);
            unique
                .into_iter()
                .map(|(_, example)| example.clone())
                .collect()
        };
        let mut other_screens = Vec::new();
        let screen_count = if others == 0 {
            for key in &keys {
                if let Some(entry) = self.keys.get(key.as_ref()) {
                    for screen in &entry.others {
                        seen.insert(screen.as_ref());
                    }
                }
            }
            seen.len()
        } else {
            let shown_set: Option<HashSet<&str>> = (examples.len() > 8)
                .then(|| examples.iter().map(|example| example.screen.as_ref()).collect());
            seen.clear();
            for key in &keys {
                if let Some(entry) = self.keys.get(key.as_ref()) {
                    for screen in entry
                        .examples
                        .iter()
                        .map(|(_, example)| &example.screen)
                        .chain(entry.others.iter())
                    {
                        let s = screen.as_ref();
                        if seen.insert(s) && other_screens.len() < others {
                            let is_shown = match &shown_set {
                                Some(set) => set.contains(s),
                                None => examples.iter().any(|e| e.screen.as_ref() == s),
                            };
                            if !is_shown {
                                other_screens.push(Arc::clone(screen));
                            }
                        }
                    }
                }
            }
            seen.len()
        };
        OwnedFound {
            keys,
            examples,
            other_screens,
            screen_count,
            suggestions,
        }
    }
}
