use crate::{Bytes, File, Lexer, Object, Stream, budget::Budget, names::GLYPHS};
use std::{
    cmp::Reverse,
    collections::{BinaryHeap, HashMap},
    rc::Rc,
};

const MOST_ENTRIES: usize = 1 << 18;
const MOST_TOKENS: usize = 1 << 20;
const SHIFT_JIS: u32 = 8;
const JAPANESE_EUC: u32 = 3;
const JIS: u32 = 0x208;
pub(super) const LONG_TEXT: usize = 1024;

struct Part {
    size: usize,
    low: i64,
    high: i64,
    start: i64,
}

impl Part {
    fn holds(&self, code: i64) -> bool {
        (0..self.size).all(|i| {
            let byte = |n: i64| (n >> (i * 8)) as u8;
            (byte(self.low)..=byte(self.high)).contains(&byte(code))
        })
    }
}

struct TextPart {
    low: i64,
    high: i64,
    units: Box<[u16]>,
}

#[derive(Clone, Copy)]
struct Span {
    low: i64,
    high: i64,
    index: usize,
}

fn index_ranges(ranges: impl Iterator<Item = (usize, i64, i64)>) -> Vec<Span> {
    let mut items: Vec<(usize, Span)> = ranges
        .filter_map(|(index, low, high)| (low <= high).then_some(Span { low, high, index }))
        .enumerate()
        .collect();
    if items.len() <= 1 {
        return items.into_iter().map(|(_, span)| span).collect();
    }
    items.sort_unstable_by_key(|(_, span)| (span.low, span.high));
    if items.windows(2).all(|pair| pair[0].1.high < pair[1].1.low) {
        return items.into_iter().map(|(_, span)| span).collect();
    }
    let mut events = Vec::with_capacity(items.len() * 2);
    for &(rank, span) in &items {
        events.push((i128::from(span.low), rank, span.index, true));
        events.push((i128::from(span.high) + 1, rank, span.index, false));
    }
    events.sort_unstable_by_key(|&(pos, ..)| pos);
    let mut active = vec![false; items.len()];
    let mut heap = BinaryHeap::new();
    let mut merged: Vec<Span> = Vec::new();
    let mut at = 0;
    while at < events.len() {
        let pos = events[at].0;
        while at < events.len() && events[at].0 == pos {
            let (_, rank, index, is_open) = events[at];
            active[rank] = is_open;
            if is_open {
                heap.push(Reverse((rank, index)));
            }
            at += 1;
        }
        while let Some(&Reverse((rank, _))) = heap.peek() {
            if active[rank] {
                break;
            }
            heap.pop();
        }
        if let (Some(&Reverse((_, index))), Some(&(next, ..))) = (heap.peek(), events.get(at)) {
            let (low, high) = (pos as i64, (next - 1) as i64);
            if let Some(last) = merged.last_mut()
                && last.index == index
                && i128::from(last.high) + 1 == pos
            {
                last.high = high;
            } else {
                merged.push(Span { low, high, index });
            }
        }
    }
    merged
}

fn find_span(spans: &[Span], code: i64) -> Option<usize> {
    let i = spans.partition_point(|span| span.high < code);
    spans.get(i).filter(|span| span.low <= code).map(|span| span.index)
}

#[derive(Default)]
pub struct CharacterMap {
    spaces: Vec<Part>,
    parts: Vec<Part>,
    part_index: [Vec<Span>; 4],
    codes: HashMap<i64, i64>,
    texts: HashMap<i64, Rc<str>>,
    text_parts: Vec<TextPart>,
    text_index: Vec<Span>,
    encoding: Option<u32>,
    roman: Option<&'static [(i64, i64)]>,
    pub is_vertical: bool,
    pub is_identity: bool,
    pub is_unicode: bool,
    pub is_mixed: bool,
}

fn number(value: &Object<'_>) -> Option<i64> {
    match value.string() {
        Some(bytes) => Some(bytes.iter().take(7).fold(0, |code, &b| code << 8 | i64::from(b))),
        None => value.integer(),
    }
}

fn units(value: &Object<'_>) -> Option<Box<[u16]>> {
    if let Some(name) = value.name() {
        return Some(GLYPHS.text(name)?.encode_utf16().collect());
    }
    match value.string()? {
        [byte] => Some(Box::new([u16::from(*byte)])),
        bytes => Some(bytes.as_chunks::<2>().0.iter().copied().map(u16::from_be_bytes).collect()),
    }
}

impl CharacterMap {
    pub fn named(name: &str) -> Self {
        let is_identity = name.starts_with("Identity");
        let is_unicode = name.contains("UCS2") || name.contains("UTF16");
        let choices = [
            ("RKSJ", SHIFT_JIS),
            ("CNS-EUC", 0x8000_0931),
            ("GB", 0x8000_0632),
            ("B5", 0x8000_0a03),
            ("KSC", 0x8000_0422),
            ("EUC", JAPANESE_EUC),
        ];
        let plain = name.trim_end_matches(['H', 'V']).trim_end_matches('-');
        let is_jis = matches!(plain, "" | "78" | "Add" | "Ext" | "NWP") && name.ends_with(['H', 'V']);
        let encoding = choices.into_iter().find(|(part, _)| name.contains(part)).map(|(_, raw)| raw);
        let moved: &[(i64, i64)] = match (name.starts_with("UniJIS"), name.contains("UCS2")) {
            (true, true) => &[(0x5c, 97)],
            (true, false) => &[(0x5c, 97), (0x7c, 99), (0x7e, 100)],
            (false, _) => &[],
        };
        Self {
            is_vertical: name.ends_with('V'),
            is_identity,
            is_unicode,
            roman: (is_unicode && name.starts_with("Uni") && !name.contains("HW")).then_some(moved),
            is_mixed: !is_identity && !is_unicode && !is_jis,
            encoding: encoding.or(is_jis.then_some(JIS)),
            ..Self::default()
        }
    }

    pub fn unicode(name: &str) -> Option<Self> {
        let every = TextPart { low: 1, high: 0xffff, units: Box::new([1]) };
        name.starts_with("Identity").then(|| Self {
            text_parts: vec![every],
            text_index: vec![Span { low: 1, high: 0xffff, index: 0 }],
            ..Self::default()
        })
    }

    pub fn read<'a>(stream: &Stream<'a>, file: &mut File<'a>) -> Option<Self> {
        Self::load(stream, file, 0)
    }

    fn load<'a>(stream: &Stream<'a>, file: &mut File<'a>, depth: usize) -> Option<Self> {
        if depth >= 4 {
            return None;
        }
        let bytes = file.kept_data(stream)?;
        let base = stream.dictionary.get("UseCMap");
        let mut map = file
            .stream(base)
            .and_then(|s| Self::load(&s, file, depth + 1))
            .or_else(|| file.name(base).map(|name| Self::named(name.text())))
            .unwrap_or_default();
        map.is_vertical = file.integer(stream.dictionary.get("WMode")) == Some(1);
        map.parse(bytes, &mut file.budget);
        Some(map)
    }

    fn parse(&mut self, bytes: Bytes<'_>, budget: &mut Budget<'_>) {
        let (parts_len, text_parts_len) = (self.parts.len(), self.text_parts.len());
        let mut values = Vec::new();
        let mut room = MOST_TOKENS;
        for object in Lexer::from_bytes(bytes, false) {
            if room == 0 {
                break;
            }
            room -= 1;
            let Some(word) = object.word() else {
                values.push(object);
                continue;
            };
            budget.charge(values.len() + 1, 16);
            if self.texts.len() + self.codes.len() + self.parts.len() + self.text_parts.len() >= MOST_ENTRIES {
                break;
            }
            match word {
                "endcodespacerange" | "endcidrange" => {
                    let cid = word == "endcidrange";
                    for group in values.chunks_exact(if cid { 3 } else { 2 }) {
                        let Some(size @ 1..=4) = group[0].string().map(<[u8]>::len) else { continue };
                        let (Some(low), Some(high)) = (number(&group[0]), number(&group[1])) else { continue };
                        if cid {
                            self.parts.push(Part { size, low, high, start: number(&group[2]).unwrap_or(0) });
                        } else if self.spaces.len() < 256 {
                            self.spaces.push(Part { size, low, high, start: 0 });
                        }
                    }
                }
                "endcidchar" => {
                    for [input, output] in values.as_chunks::<2>().0 {
                        if let (Some(code), Some(start)) = (number(input), number(output)) {
                            self.codes.insert(code, start);
                        }
                    }
                }
                "endbfchar" => {
                    for [input, output] in values.as_chunks::<2>().0 {
                        if let Some(code) = number(input) {
                            self.set_text(code, output);
                        }
                    }
                }
                "endbfrange" => {
                    for [first, last, value] in values.as_chunks::<3>().0 {
                        let (Some(low), Some(high)) = (number(first), number(last)) else { continue };
                        if high >= low {
                            self.text_range(low, high, value, &mut room);
                        }
                    }
                }
                "def" => {
                    if let [.., key, value] = &values[..]
                        && key.name() == Some("WMode")
                    {
                        self.is_vertical = value.integer() == Some(1);
                    }
                }
                _ => {}
            }
            values.clear();
        }
        if self.parts.len() != parts_len {
            let mut by_size: [Vec<(usize, i64, i64)>; 4] = Default::default();
            for (index, part) in self.parts.iter().enumerate().rev() {
                if let Some(list) = part.size.checked_sub(1).and_then(|s| by_size.get_mut(s)) {
                    list.push((index, part.low, part.high));
                }
            }
            self.part_index = by_size.map(|list| index_ranges(list.into_iter()));
        }
        if self.text_parts.len() != text_parts_len {
            self.text_index = index_ranges(self.text_parts.iter().enumerate().map(|(i, p)| (i, p.low, p.high)));
        }
    }

    fn set_text(&mut self, code: i64, value: &Object<'_>) {
        if let Some(units) = units(value) {
            self.texts.insert(code, Rc::from(String::from_utf16_lossy(&units)));
        }
    }

    fn text_range(&mut self, low: i64, high: i64, value: &Object<'_>, room: &mut usize) {
        if let Object::Array(list) = value {
            *room = room.saturating_sub(list.len());
            let count = (high - low + 1).min(*room as i64) as usize;
            for (code, value) in (low..).zip(list.iter().take(count)) {
                self.set_text(code, value);
            }
        } else if let Some(units) = units(value)
            && !units.is_empty()
        {
            self.text_parts.push(TextPart { low, high, units });
        }
    }

    pub fn choices(&self) -> usize {
        self.spaces.len()
    }

    pub fn has_encoding(&self) -> bool {
        self.encoding.is_some()
    }

    pub fn cost(&self) -> usize {
        self.parts.len() + self.text_parts.len() + 256
    }

    pub fn memory(&self) -> usize {
        self.parts.len() * 32
            + self.text_parts.iter().map(|part| 64 + part.units.len() * 2).sum::<usize>()
            + self.codes.len() * 48
            + self.texts.values().map(|text| 64 + text.len()).sum::<usize>()
    }

    pub fn next(&self, bytes: &[u8], at: &mut usize) -> Option<(i64, usize)> {
        let bytes = bytes.get(*at..)?;
        let first = *bytes.first()?;
        let mut size = 2;
        if self.spaces.is_empty() {
            let single = self.encoding == Some(SHIFT_JIS) && (0xa0..=0xdf).contains(&first)
                || first >= 0xfd && self.encoding == Some(SHIFT_JIS);
            if self.is_mixed && (first < 0x81 || single) {
                size = 1;
            }
        } else {
            let mut code = 0;
            for (i, &byte) in bytes.iter().take(4).enumerate() {
                code = code << 8 | i64::from(byte);
                if self.spaces.iter().any(|s| s.size == i + 1 && s.holds(code)) {
                    *at += i + 1;
                    return Some((code, i + 1));
                }
            }
            size = self.spaces.iter().map(|s| s.size).min().unwrap_or(2);
        }
        size = size.min(bytes.len());
        if self.is_unicode
            && self.spaces.is_empty()
            && let [high @ 0xd8..=0xdb, h, low @ 0xdc..=0xdf, l, ..] = *bytes
        {
            let scalar =
                0x10000 + ((u32::from(high) & 3) << 18 | u32::from(h) << 10 | (u32::from(low) & 3) << 8 | u32::from(l));
            *at += 4;
            return Some((i64::from(scalar), 4));
        }
        *at += size;
        Some((bytes[..size].iter().fold(0, |code, &b| code << 8 | i64::from(b)), size))
    }

    pub fn character(&self, code: i64, size: usize) -> i64 {
        if let Some(&start) = self.codes.get(&code) {
            return start;
        }
        if let Some(index) = size
            .checked_sub(1)
            .and_then(|s| self.part_index.get(s))
            .and_then(|spans| find_span(spans, code))
        {
            let part = &self.parts[index];
            return part.start + code - part.low;
        }
        if self.is_identity || self.is_unicode { code } else { 0 }
    }

    /// The character ID of a printable ASCII letter in the Adobe collections' `Uni` CMaps.
    pub fn roman(&self, code: i64) -> Option<i64> {
        let moved = self.roman?;
        (0x20..=0x7e)
            .contains(&code)
            .then(|| moved.iter().find(|&&(from, _)| from == code).map_or(code - 31, |&(_, to)| to))
    }

    pub fn letter(&self, code: i64, decode: impl Fn(u32, &[u8]) -> Option<String>) -> Option<Rc<str>> {
        if self.is_unicode {
            let scalar = char::from_u32(u32::try_from(code).ok()?)?;
            return Some(Rc::from(scalar.encode_utf8(&mut [0; 4]) as &str));
        }
        if code < 0 {
            return None;
        }
        let mut bytes = (code as u16).to_be_bytes();
        let encoding = self.encoding?;
        if encoding == JIS {
            bytes = [bytes[0] | 0x80, bytes[1] | 0x80];
            return decode(JAPANESE_EUC, &bytes).map(Rc::from);
        }
        decode(encoding, &bytes[usize::from(code <= 255)..]).map(Rc::from)
    }

    pub fn text(&self, code: i64, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        if let Some(text) = self.texts.get(&code) {
            return Some(text.clone());
        }
        let part = &self.text_parts[find_span(&self.text_index, code)?];
        if part.units.len() * 3 > LONG_TEXT && !budget.spend(self.text_parts.len() + part.units.len()) {
            return None;
        }
        let (&last, prefix) = part.units.split_last()?;
        let last = last.wrapping_add((code - part.low) as u16);
        let scalars = char::decode_utf16(prefix.iter().copied().chain([last]));
        let text: String = scalars.map(|ch| ch.unwrap_or(char::REPLACEMENT_CHARACTER)).collect();
        Some(Rc::from(text))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::budget::PAGE_WORK;

    fn parse(bytes: &[u8]) -> CharacterMap {
        let mut map = CharacterMap::default();
        map.parse(Bytes::new(bytes), &mut Budget::new(PAGE_WORK, &|| false));
        map
    }

    fn text(map: &CharacterMap, code: i64) -> Option<Rc<str>> {
        map.text(code, &mut Budget::new(PAGE_WORK, &|| false))
    }

    #[test]
    fn mixed_codes_unicode_and_platform_decoders() {
        let map = CharacterMap::named("90ms-RKSJ-V");
        let data = [0x20, 0x81, 0x40, 0xa1, 0xdf, 0xf0];
        let mut at = 0;
        assert!(map.is_vertical && map.is_mixed);
        for value in [(32, 1), (0x8140, 2), (0xa1, 1), (0xdf, 1), (0xf0, 1)] {
            assert_eq!(map.next(&data, &mut at), Some(value));
        }
        assert_eq!(map.next(&data, &mut at), None);
        assert_eq!(
            map.letter(0x8140, |encoding, bytes| {
                assert_eq!((encoding, bytes), (8, &[0x81, 0x40][..]));
                Some("　".into())
            })
            .as_deref(),
            Some("　")
        );
        assert!(map.letter(-5, |_, _| unreachable!()).is_none());
        let map = CharacterMap::named("UniJIS-UTF16-H");
        assert_eq!(map.letter(0x1f600, |_, _| unreachable!()).as_deref(), Some("😀"));
        assert!(map.letter(0xd800, |_, _| unreachable!()).is_none());
        assert_eq!(map.character(65, 2), 65);
    }

    #[test]
    fn codespaces_check_each_byte_and_cid_overrides_are_ordered() {
        let map = parse(
            b"<00> <7f> <8140> <82fe> <00ff000102> <ffffffff> endcodespacerange
            <8140> <82fe> 100 <8142> <8145> 5 endcidrange <8143> -5 endcidchar",
        );
        assert_eq!(map.choices(), 2);
        assert_eq!(map.cost(), 258);
        assert_eq!(map.memory(), 2 * 32 + 48);
        let data = [0x82, 0x10, 0x81, 0x42, 0x81];
        let mut at = 0;
        for value in [(0x82, 1), (0x10, 1), (0x8142, 2), (0x81, 1)] {
            assert_eq!(map.next(&data, &mut at), Some(value));
        }
        assert_eq!(map.character(0x8142, 2), 5);
        assert_eq!(map.character(0x8142, 3), 0);
        assert_eq!(map.character(0x8143, 2), -5);
    }

    #[test]
    fn range_wraps_the_last_unit_only_and_explicit_text_wins() {
        let map = parse(
            b"1 4 <0041FFFF> 1 4 <0020> 5 7 [<0042ff> /u1F600 <d800>] endbfrange
            3 /Omega 4 <41> 8 <> endbfchar",
        );
        assert_eq!(text(&map, 1).as_deref(), Some("A\u{ffff}"));
        assert_eq!(text(&map, 2).as_deref(), Some("A\0"));
        assert_eq!(text(&map, 3).as_deref(), Some("Ω"));
        assert_eq!(text(&map, 4).as_deref(), Some("A"));
        assert_eq!(text(&map, 5).as_deref(), Some("B"));
        assert_eq!(text(&map, 6).as_deref(), Some("😀"));
        assert_eq!(text(&map, 7).as_deref(), Some("�"));
        assert_eq!(text(&map, 8).as_deref(), Some(""));
        assert_eq!(text(&map, 9), None);
        assert_eq!(map.memory(), 68 + 66 + 6 * 64 + 11);
    }

    #[test]
    fn recursive_use_cmap_charges_four_streams_and_stops() {
        let pdf = b"%PDF-1.7\n1 0 obj<</Type/Catalog/Pages<<>>>>endobj\n2 0 obj<</UseCMap 2 0 R>>stream\n<00><ff> endcodespacerange /WMode 1 def\nendstream endobj";
        let mut file = File::open(pdf).expect("file");
        let Object::Stream(stream) = file.load(2) else { panic!() };
        file.budget = Budget::new(PAGE_WORK, &|| false);
        let map = CharacterMap::read(&stream, &mut file).expect("recursive map");
        assert_eq!(map.choices(), 4);
        assert!(map.is_vertical);
        assert_eq!(file.budget.left(), PAGE_WORK - 4 * (stream.bytes.len() + 6 * 16));
        file.budget = Budget::new(stream.bytes.len(), &|| false);
        assert!(CharacterMap::read(&stream, &mut file).is_none());
    }

    #[test]
    fn codespace_and_array_room_limits() {
        let mut map = parse(&[b"<00><ff>".repeat(257), b"endcodespacerange".to_vec()].concat());
        assert_eq!(map.choices(), 256);
        let values = Lexer::new(b"[<41><42><43>]", false).next().expect("list");
        let mut room = 5;
        map.text_range(1, 100, &values, &mut room);
        assert_eq!(room, 2);
        assert_eq!(text(&map, 2).as_deref(), Some("B"));
        assert_eq!(text(&map, 3), None);
        map.text_range(4, 100, &values, &mut room);
        assert_eq!(room, 0);
        assert_eq!(text(&map, 4), None);
    }

    #[test]
    fn limits_charge_the_next_operator_at_the_entry_cap_and_stop_at_the_token_cap() {
        let mut map = CharacterMap::default();
        map.parts.resize_with(MOST_ENTRIES - 1, || Part { size: 1, low: 1, high: 2, start: 3 });
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        map.parse(Bytes::new(b"9 13 endcidchar /WMode 1 def 1 /A endbfchar"), &mut budget);
        assert_eq!(map.character(9, 1), 13);
        assert!(!map.is_vertical);
        assert_eq!(budget.left(), PAGE_WORK - 6 * 16);

        let mut data = b"x ".repeat(MOST_TOKENS - 2);
        data.extend_from_slice(b"/WMode 1 def");
        let mut map = CharacterMap::default();
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        map.parse(Bytes::new(&data), &mut budget);
        assert!(!map.is_vertical);
        assert_eq!(budget.left(), PAGE_WORK - (MOST_TOKENS - 2) * 16);
    }

    #[test]
    fn indexed_ranges_match_linear_scan_with_overlaps_and_bounds() {
        let mut ranges = vec![
            (0, 10, 20),
            (1, 5, 12),
            (2, 18, 25),
            (3, 12, 18),
            (4, 30, 30),
            (5, 40, 35),
            (6, 50, 60),
            (7, 50, 60),
            (8, 61, 65),
            (9, i64::MIN, i64::MIN + 2),
            (10, i64::MAX - 2, i64::MAX),
        ];
        let mut seed = 0x1234_5678_9abc_def0_u64;
        for i in 11..40 {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
            let low = ((seed >> 32) % 80) as i64;
            let span = ((seed >> 16) % 15) as i64;
            ranges.push((i, low, low + span));
        }
        let forward = index_ranges(ranges.iter().copied());
        let reverse = index_ranges(ranges.iter().rev().copied());
        for probe in (0..96).chain([i64::MIN, i64::MIN + 2, i64::MIN + 3, i64::MAX - 3, i64::MAX - 2, i64::MAX]) {
            let expected_first = ranges.iter().find(|&&(_, low, high)| low <= probe && probe <= high).map(|r| r.0);
            let expected_last = ranges.iter().rfind(|&&(_, low, high)| low <= probe && probe <= high).map(|r| r.0);
            assert_eq!(find_span(&forward, probe), expected_first, "first {probe}");
            assert_eq!(find_span(&reverse, probe), expected_last, "last {probe}");
        }
        let map = parse(b"<01> <05> 10 <03> <07> 20 <04> <04> 99 endcidrange");
        assert_eq!(map.character(1, 1), 10);
        assert_eq!(map.character(3, 1), 20);
        assert_eq!(map.character(4, 1), 99);
        assert_eq!(map.character(7, 1), 24);
        assert_eq!(map.character(8, 1), 0);
        assert_eq!(map.character(4, 5), 0);
        let text_map = parse(b"<0001> <0005> <0041> <0003> <0007> <0061> <0006> <0006> <007a> endbfrange");
        assert_eq!(text(&text_map, 1).as_deref(), Some("A"));
        assert_eq!(text(&text_map, 3).as_deref(), Some("C"));
        assert_eq!(text(&text_map, 5).as_deref(), Some("E"));
        assert_eq!(text(&text_map, 6).as_deref(), Some("d"));
        assert_eq!(text(&text_map, 8), None);
    }

    #[test]
    fn use_cmap_keeps_child_cidrange_and_parent_bfrange_priority() {
        let mut map = parse(b"<0001> <0005> 100 endcidrange <0001> <0005> <0041> endbfrange");
        map.parse(
            Bytes::new(b"<0002> <0004> 200 endcidrange <0002> <0004> <0061> endbfrange"),
            &mut Budget::new(PAGE_WORK, &|| false),
        );
        assert_eq!(map.character(1, 2), 100);
        assert_eq!(map.character(2, 2), 200);
        assert_eq!(map.character(5, 2), 104);
        assert_eq!(text(&map, 1).as_deref(), Some("A"));
        assert_eq!(text(&map, 2).as_deref(), Some("B"));
        assert_eq!(text(&map, 5).as_deref(), Some("E"));
    }
}
