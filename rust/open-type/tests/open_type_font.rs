use open_type::{Face, Font, Tables};
use std::collections::{BTreeMap, BTreeSet};

const JOINER: &str = "\u{200D}";
const MARKS: [&str; 4] = ["\u{301}", "\u{302}", "\u{303}", "\u{304}"];

type Rule<'a> = (Vec<&'a str>, &'a str);
type Replacement<'a> = (i32, Vec<Rule<'a>>);

struct TestFont {
    family: String,
    style: String,
    post_script: String,
    advance: i32,
    format: i32,
    is_extended: bool,
    tables: BTreeMap<[u8; 4], Vec<u8>>,
    glyphs: BTreeMap<u32, i32>,
    ligatures: Vec<(Vec<i32>, i32)>,
    joined: BTreeMap<String, i32>,
    count: i32,
    substitution_lookups: Vec<Vec<i32>>,
    adjustment_lookups: Vec<Vec<i32>>,
    contexts: Vec<i32>,
    adjustment_contexts: Vec<i32>,
}

impl TestFont {
    fn new(family: &str, post_script: &str, advance: i32) -> Self {
        Self {
            family: family.to_owned(),
            style: "Regular".to_owned(),
            post_script: post_script.to_owned(),
            advance,
            format: 12,
            is_extended: false,
            tables: BTreeMap::new(),
            glyphs: BTreeMap::new(),
            ligatures: Vec::new(),
            joined: BTreeMap::new(),
            count: 1,
            substitution_lookups: Vec::new(),
            adjustment_lookups: Vec::new(),
            contexts: Vec::new(),
            adjustment_contexts: Vec::new(),
        }
    }

    fn add(&mut self, scalar: char) {
        self.glyphs.insert(u32::from(scalar), self.count);
        self.count += 1;
    }

    fn join(&mut self, sequence: &str, other: Option<&str>) {
        let glyph = other.and_then(|name| self.joined.get(name).copied()).unwrap_or(self.count);
        let parts: Vec<i32> =
            sequence.chars().map(|ch| self.glyphs.get(&u32::from(ch)).copied().unwrap_or(0)).collect();
        self.ligatures.push((parts, glyph));
        self.joined.insert(sequence.to_owned(), glyph);
        if other.is_none() {
            self.count += 1;
        }
    }

    fn add_part(&mut self, name: &str) {
        self.joined.insert(name.to_owned(), self.count);
        self.count += 1;
    }

    fn glyph(&self, name: &str) -> i32 {
        if let Some(&g) = self.joined.get(name) {
            return g;
        }
        name.chars().next().and_then(|ch| self.glyphs.get(&u32::from(ch)).copied()).unwrap_or(0)
    }

    fn replace(&mut self, before: &[&[&str]], matched: &[&[&str]], after: &[&[&str]], changes: &[Replacement<'_>]) {
        let first = (self.substitution_lookups.len() + 1) as i32;
        for (_, rules) in changes {
            let mut sorted: Vec<(Vec<i32>, i32)> =
                rules.iter().map(|(from, to)| (from.iter().map(|n| self.glyph(n)).collect(), self.glyph(to))).collect();
            sorted.sort_by_key(|rule| rule.0[0]);
            if sorted.iter().all(|rule| rule.0.len() == 1) {
                let pairs: Vec<(i32, i32)> = sorted.iter().map(|rule| (rule.0[0], rule.1)).collect();
                self.substitution_lookups.push(Self::lookup(1, Self::singles(&pairs)));
            } else {
                self.substitution_lookups.push(Self::lookup(4, Self::ligatures_table(&sorted, false)));
            }
        }
        self.contexts.push(first + changes.len() as i32);
        let change_refs: Vec<(i32, i32)> =
            changes.iter().enumerate().map(|(offset, (part, _))| (*part, first + offset as i32)).collect();
        let ctx = self.context(before, matched, after, &change_refs);
        self.substitution_lookups.push(Self::lookup(6, ctx));
    }

    fn adjust(
        &mut self,
        before: &[&[&str]],
        matched: &[&[&str]],
        after: &[&[&str]],
        changes: &[(i32, Vec<(&str, i32)>)],
    ) {
        let first = self.adjustment_lookups.len() as i32;
        for (_, widths) in changes {
            let mut sorted: Vec<(i32, i32)> = widths.iter().map(|(k, v)| (self.glyph(k), *v)).collect();
            sorted.sort_by_key(|entry| entry.0);
            let unique: BTreeSet<i32> = sorted.iter().map(|entry| entry.1).collect();
            let is_shared = unique.len() == 1;
            let values: Vec<i32> =
                if is_shared { vec![7, sorted[0].1] } else { sorted.iter().flat_map(|&(_, v)| [7, v]).collect() };
            let mut head =
                if is_shared { vec![1, 10, 5] } else { vec![2, 8 + values.len() as i32 * 2, 5, sorted.len() as i32] };
            head.extend_from_slice(&values);
            head.extend_from_slice(&Self::coverage(&sorted.iter().map(|e| e.0).collect::<Vec<_>>()));
            self.adjustment_lookups.push(Self::lookup(1, head));
        }
        self.adjustment_contexts.push(first + changes.len() as i32);
        let change_refs: Vec<(i32, i32)> =
            changes.iter().enumerate().map(|(offset, (part, _))| (*part, first + offset as i32)).collect();
        let ctx = self.context(before, matched, after, &change_refs);
        self.adjustment_lookups.push(Self::lookup(8, ctx));
    }

    fn lookup(kind: i32, mut table: Vec<i32>) -> Vec<i32> {
        let mut out = vec![kind, 0, 1, 8];
        out.append(&mut table);
        out
    }

    fn coverage(glyphs: &[i32]) -> Vec<i32> {
        let mut out = vec![1, glyphs.len() as i32];
        out.extend_from_slice(glyphs);
        out
    }

    fn singles(changes: &[(i32, i32)]) -> Vec<i32> {
        let deltas: BTreeSet<i32> = changes.iter().map(|&(from, to)| (to - from) & 0xFFFF).collect();
        let mut out = if deltas.len() == 1 {
            vec![1, 6, *deltas.iter().next().unwrap()]
        } else {
            let mut v = vec![2, 6 + changes.len() as i32 * 2, changes.len() as i32];
            v.extend(changes.iter().map(|&(_, to)| to));
            v
        };
        out.extend_from_slice(&Self::coverage(&changes.iter().map(|&(from, _)| from).collect::<Vec<_>>()));
        out
    }

    fn context(&self, before: &[&[&str]], matched: &[&[&str]], after: &[&[&str]], changes: &[(i32, i32)]) -> Vec<i32> {
        let groups = [before, matched, after];
        let count: usize = groups.iter().map(|g| g.len()).sum();
        let mut body = Vec::new();
        let mut head = vec![3i32];
        for group in groups {
            head.push(group.len() as i32);
            for names in group {
                head.push(((5 + count + changes.len() * 2 + body.len()) * 2) as i32);
                let mut gs: Vec<i32> = names.iter().map(|n| self.glyph(n)).collect();
                gs.sort_unstable();
                body.extend_from_slice(&Self::coverage(&gs));
            }
        }
        head.push(changes.len() as i32);
        for &(part, lookup) in changes {
            head.push(part);
            head.push(lookup);
        }
        head.extend_from_slice(&body);
        head
    }

    fn layout(feature: &[u8; 4], used: &[i32], lookups: &[Vec<i32>]) -> Vec<u8> {
        let mut offsets = Vec::new();
        let mut body = Vec::new();
        for lookup in lookups {
            offsets.push((2 + lookups.len() * 2 + body.len() * 2) as i32);
            body.extend_from_slice(lookup);
        }
        let mut out = Self::words(&[1, 0, 0, 10, (22 + used.len() * 2) as i32, 1]);
        out.extend_from_slice(feature);
        let mut tail = vec![8, 0, used.len() as i32];
        tail.extend_from_slice(used);
        tail.push(lookups.len() as i32);
        tail.extend_from_slice(&offsets);
        tail.extend_from_slice(&body);
        out.extend_from_slice(&Self::words(&tail));
        out
    }

    fn number(value: i64, size: usize) -> Vec<u8> {
        (0..size).rev().map(|shift| ((value >> (shift * 8)) & 0xff) as u8).collect()
    }

    fn words(values: &[i32]) -> Vec<u8> {
        values.iter().flat_map(|&v| Self::number(i64::from(v), 2)).collect()
    }

    fn ligatures_table(ligatures: &[(Vec<i32>, i32)], is_ranged: bool) -> Vec<i32> {
        let mut sets: BTreeMap<i32, Vec<&(Vec<i32>, i32)>> = BTreeMap::new();
        for lig in ligatures {
            sets.entry(lig.0[0]).or_default().push(lig);
        }
        let mut offsets = Vec::new();
        let mut records = Vec::new();
        for ligs in sets.values() {
            offsets.push((6 + sets.len() * 2 + records.len() * 2) as i32);
            let mut starts = Vec::new();
            let mut bodies = Vec::new();
            for lig in ligs {
                starts.push((2 + ligs.len() * 2 + bodies.len() * 2) as i32);
                bodies.push(lig.1);
                bodies.push(lig.0.len() as i32);
                bodies.extend_from_slice(&lig.0[1..]);
            }
            records.push(ligs.len() as i32);
            records.extend_from_slice(&starts);
            records.extend_from_slice(&bodies);
        }
        let mut out = vec![1, (6 + sets.len() * 2 + records.len() * 2) as i32, sets.len() as i32];
        out.extend_from_slice(&offsets);
        out.extend_from_slice(&records);
        if is_ranged {
            out.push(2);
            out.push(sets.len() as i32);
            for (offset, &key) in sets.keys().enumerate() {
                out.push(key);
                out.push(key);
                out.push(offset as i32);
            }
        } else {
            let keys: Vec<i32> = sets.keys().copied().collect();
            out.extend_from_slice(&Self::coverage(&keys));
        }
        out
    }

    fn name_table(&self) -> Vec<u8> {
        let full = format!("{} {}", self.family, self.style);
        let texts = [
            (1i32, self.family.as_str()),
            (2, self.style.as_str()),
            (4, full.as_str()),
            (6, self.post_script.as_str()),
        ];
        let mut records = Vec::new();
        let mut storage = Vec::new();
        for (id, text) in texts {
            let encoded = Self::words(&text.encode_utf16().map(i32::from).collect::<Vec<_>>());
            records.extend_from_slice(&Self::words(&[3, 1, 0x409, id, encoded.len() as i32, storage.len() as i32]));
            storage.extend_from_slice(&encoded);
        }
        let mut out = Self::words(&[0, texts.len() as i32, (6 + records.len()) as i32]);
        out.extend_from_slice(&records);
        out.extend_from_slice(&storage);
        out
    }

    fn character_map(&self) -> Vec<u8> {
        let sorted: Vec<(i64, i64)> = self.glyphs.iter().map(|(&k, &v)| (i64::from(k), i64::from(v))).collect();
        if self.format != 4 {
            let groups: Vec<u8> = sorted
                .iter()
                .flat_map(|&(sc, g)| [Self::number(sc, 4), Self::number(sc, 4), Self::number(g, 4)].concat())
                .collect();
            let mut out = Self::words(&[0, 1, 3, 10]);
            out.extend_from_slice(&Self::number(12, 4));
            out.extend_from_slice(&Self::words(&[12, 0]));
            out.extend_from_slice(&Self::number(16 + groups.len() as i64, 4));
            out.extend_from_slice(&Self::number(0, 4));
            out.extend_from_slice(&Self::number(sorted.len() as i64, 4));
            out.extend_from_slice(&groups);
            return out;
        }
        let mut segments = sorted;
        segments.push((0xFFFF, 0));
        let half = segments.len() / 2;
        let mut table: Vec<i32> = segments.iter().map(|s| s.0 as i32).collect();
        table.push(0);
        table.extend(segments.iter().map(|s| s.0 as i32));
        table
            .extend(segments.iter().enumerate().map(|(i, s)| if i < half { 0 } else { ((s.1 - s.0) & 0xFFFF) as i32 }));
        table.extend((0..segments.len()).map(|i| if i < half { (segments.len() * 2) as i32 } else { 0 }));
        table.extend(segments.iter().map(|s| s.1 as i32));
        let mut out = Self::words(&[0, 1, 3, 1]);
        out.extend_from_slice(&Self::number(12, 4));
        let mut body = vec![4, (14 + table.len() * 2) as i32, 0, (segments.len() * 2) as i32, 0, 0, 0];
        body.extend_from_slice(&table);
        out.extend_from_slice(&Self::words(&body));
        out
    }

    fn bytes(&self) -> Vec<u8> {
        let mut gsub_used = vec![0];
        gsub_used.extend_from_slice(&self.contexts);
        let first_lookup = if self.is_extended {
            let mut v = vec![7, 0, 1, 8, 1, 4, 0, 8];
            v.extend_from_slice(&Self::ligatures_table(&self.ligatures, true));
            v
        } else {
            Self::lookup(4, Self::ligatures_table(&self.ligatures, false))
        };
        let mut gsub_lookups = vec![first_lookup];
        gsub_lookups.extend(self.substitution_lookups.iter().cloned());
        let mut head = vec![0u8; 18];
        head.extend_from_slice(&Self::number(1000, 2));
        head.extend(std::iter::repeat_n(0, 34));
        let mut hhea = vec![0u8; 34];
        hhea.extend_from_slice(&Self::number(1, 2));
        let mut hmtx_vals = vec![self.advance];
        hmtx_vals.extend(std::iter::repeat_n(0, self.count as usize));
        let mut maxp = Self::number(0x5000, 4);
        maxp.extend_from_slice(&Self::number(i64::from(self.count), 2));
        let tables: [([u8; 4], Vec<u8>); 8] = [
            (*b"GPOS", Self::layout(b"dist", &self.adjustment_contexts, &self.adjustment_lookups)),
            (*b"GSUB", Self::layout(b"ccmp", &gsub_used, &gsub_lookups)),
            (*b"cmap", self.character_map()),
            (*b"head", head),
            (*b"hhea", hhea),
            (*b"hmtx", Self::words(&hmtx_vals)),
            (*b"maxp", maxp),
            (*b"name", self.name_table()),
        ];
        let mut header = Self::number(0x10000, 4);
        header.extend_from_slice(&Self::words(&[tables.len() as i32, 0, 0, 0]));
        let mut body = Vec::new();
        for (tag, usual) in &tables {
            let table = self.tables.get(tag).unwrap_or(usual);
            header.extend_from_slice(tag);
            header.extend_from_slice(&Self::number(0, 4));
            header.extend_from_slice(&Self::number((12 + tables.len() * 16 + body.len()) as i64, 4));
            header.extend_from_slice(&Self::number(table.len() as i64, 4));
            body.extend_from_slice(table);
        }
        header.extend_from_slice(&body);
        header
    }
}

fn open_font(bytes: &[u8]) -> Option<Font<'_>> {
    Face::faces(bytes).first().and_then(Font::new)
}

fn marked_bytes(change: impl FnOnce(&mut TestFont)) -> Vec<u8> {
    let mut font = TestFont::new("Marks", "Marks", 500);
    for scalar in "a\u{301}\u{302}\u{303}\u{304}".chars() {
        font.add(scalar);
    }
    for part in ["x", "y", "z"] {
        font.add_part(part);
    }
    change(&mut font);
    font.bytes()
}

fn couples_bytes() -> Vec<u8> {
    let mut font = TestFont::new("Segoe UI Emoji", "SegoeUIEmoji", 1000);
    for scalar in "👩👨❤\u{200D}".chars() {
        font.add(scalar);
    }
    for part in ["👩left", "👨left", "👩right", "👨right", "heart"] {
        font.add_part(part);
    }
    font.replace(
        &[],
        &[&["👩", "👨"], &[JOINER]],
        &[&["❤"], &[JOINER], &["👩", "👨"]],
        &[(0, vec![(vec!["👩", JOINER], "👩left"), (vec!["👨", JOINER], "👨left")])],
    );
    font.replace(
        &[&["👩left", "👨left"]],
        &[&["❤"], &[JOINER], &["👩", "👨"]],
        &[],
        &[(0, vec![(vec!["❤"], "heart")]), (1, vec![(vec![JOINER, "👩"], "👩right"), (vec![JOINER, "👨"], "👨right")])],
    );
    font.adjust(&[], &[&["👩left", "👨left"]], &[&["heart"]], &[(0, vec![("👩left", -1000), ("👨left", -1000)])]);
    font.adjust(&[&["👩left", "👨left"]], &[&["heart"]], &[&["👩right", "👨right"]], &[(0, vec![("heart", -900)])]);
    font.adjust(&[&["heart"]], &[&["👩right", "👨right"]], &[], &[(0, vec![("👩right", 20), ("👨right", 40)])]);
    font.bytes()
}

#[test]
fn test_a_couple_is_drawn_from_parts_that_lie_on_each_other() {
    let bytes = couples_bytes();
    let font = open_font(&bytes).unwrap();
    let couple = font.shape("👩‍❤️‍👨").unwrap();
    assert_eq!(couple.glyphs, vec![5, 9, 8]);
    assert!((couple.width - 1.14).abs() < 0.0001);
    let names: Vec<&str> = couple.glyphs.iter().map(|&g| font.glyph_names().get(usize::from(g)).unwrap()).collect();
    assert_eq!(names, vec!["silhouette.5", "silhouette.9", "silhouette.8"]);
    let rev = font.shape("👨‍❤‍👩").unwrap();
    assert_eq!(rev.glyphs, vec![6, 9, 7]);
    assert!((rev.width - 1.12).abs() < 0.0001);
    let half = font.shape("👩‍❤️").unwrap();
    assert_eq!(half.glyphs, vec![1, 3]);
    assert_eq!(half.width, 2.0);
    assert_eq!(font.shape("👩‍👨").unwrap().glyphs, vec![1, 2]);
}

#[test]
fn test_a_rule_reads_its_neighbours_in_order_and_skips_invisible_characters() {
    let bytes = marked_bytes(|f| {
        f.replace(
            &[&["\u{301}"], &["a"]],
            &[&["\u{302}"]],
            &[&["\u{303}"], &["\u{304}"]],
            &[(0, vec![(vec!["\u{302}"], "x")])],
        );
    });
    let font = open_font(&bytes).unwrap();
    assert_eq!(font.shape("a\u{301}\u{302}\u{303}\u{304}").unwrap().glyphs, vec![1, 2, 6, 4, 5]);
    assert_eq!(
        font.shape("a\u{FE0F}\u{301}\u{FE0F}\u{302}\u{FE0F}\u{303}\u{FE0F}\u{304}").unwrap().glyphs,
        vec![1, 2, 6, 4, 5]
    );
    assert_eq!(font.shape("a\u{301}\u{302}\u{303}").unwrap().glyphs, vec![1, 2, 3, 4]);
    assert_eq!(font.shape("a\u{301}\u{302}\u{304}\u{303}").unwrap().glyphs, vec![1, 2, 3, 5, 4]);
    assert_eq!(font.shape("a\u{301}\u{301}\u{302}\u{303}\u{304}").unwrap().glyphs, vec![1, 2, 2, 3, 4, 5]);
    assert_eq!(font.shape("a\u{302}\u{303}\u{304}").unwrap().glyphs, vec![1, 3, 4, 5]);
}

#[test]
fn test_parts_that_join_move_the_ones_behind_them() {
    let bytes = marked_bytes(|f| {
        let mut matched: Vec<&[&str]> = vec![&["a"]];
        for m in &MARKS {
            matched.push(std::slice::from_ref(m));
        }
        f.replace(
            &[],
            &matched,
            &[],
            &[
                (0, vec![(vec!["a", "\u{301}"], "x")]),
                (1, vec![(vec!["\u{302}", "\u{303}"], "y")]),
                (2, vec![(vec!["\u{304}"], "z")]),
                (3, vec![(vec!["\u{304}"], "x")]),
            ],
        );
    });
    let font = open_font(&bytes).unwrap();
    assert_eq!(font.shape("a\u{301}\u{302}\u{303}\u{304}").unwrap().glyphs, vec![6, 7, 8]);
}

#[test]
fn test_the_next_rule_starts_behind_the_last_one() {
    let bytes = marked_bytes(|f| {
        f.replace(&[], &[&["\u{301}"], &["\u{301}"]], &[], &[(0, vec![(vec!["\u{301}"], "x")])]);
    });
    let font = open_font(&bytes).unwrap();
    assert_eq!(font.shape("a\u{301}\u{301}\u{301}\u{301}\u{301}").unwrap().glyphs, vec![1, 6, 2, 6, 2, 2]);
    let shared_bytes = marked_bytes(|f| {
        f.replace(&[], &[&["a", "\u{301}"]], &[], &[(0, vec![(vec!["a"], "x"), (vec!["\u{301}"], "z")])]);
    });
    let shared = open_font(&shared_bytes).unwrap();
    assert_eq!(shared.shape("a\u{301}").unwrap().glyphs, vec![6, 8]);
}

#[test]
fn test_only_emoji_have_names() {
    let mut font = TestFont::new("Segoe UI Emoji", "SegoeUIEmoji", 1000);
    for scalar in "a←\u{1FC00}😀\u{E000}".chars() {
        font.add(scalar);
    }
    let bytes = font.bytes();
    assert_eq!(open_font(&bytes).unwrap().glyph_names().to_vec(), vec!["", "", "", "u1FC00", "u1F600", ""]);
    let marked = marked_bytes(|f| {
        f.replace(&[], &[&["a"]], &[&["\u{301}"]], &[(0, vec![(vec!["a"], "x")])]);
    });
    assert_eq!(open_font(&marked).unwrap().glyph_names().to_vec(), vec![String::new(); 9]);
}

#[test]
fn test_another_name_of_a_glyph_stays_behind_all_glyphs() {
    let mut font = TestFont::new("Flags", "Flags", 1000);
    for scalar in "🇦🇺🇳".chars() {
        font.add(scalar);
    }
    font.join("🇦🇺", None);
    font.join("🇺🇳", Some("🇦🇺"));
    font.add_part("x");
    let bytes = font.bytes();
    assert_eq!(
        open_font(&bytes).unwrap().glyph_names().to_vec(),
        vec!["", "u1F1E6", "u1F1FA", "u1F1F3", "u1F1E6_u1F1FA", "", "u1F1FA_u1F1F3"]
    );
}

#[test]
fn test_a_character_that_the_font_lacks_has_no_shape() {
    let bytes = marked_bytes(|_| {});
    let font = open_font(&bytes).unwrap();
    assert!(font.shape("b").is_none());
    assert!(font.shape("a\u{305}").is_none());
    assert_eq!(font.shape("a\u{FE0F}").unwrap().glyphs, vec![1]);
    assert_eq!(font.shape("\u{200D}").unwrap().glyphs, Vec::<u16>::new());
}

#[test]
fn test_the_missing_glyph_is_never_shown_or_named() {
    let bytes = marked_bytes(|f| {
        f.add('😀');
        f.replace(&[], &[&["😀"]], &[], &[(0, vec![(vec!["😀"], "q")])]);
    });
    let font = open_font(&bytes).unwrap();
    assert!(font.shape("😀").is_none());
    assert_eq!(font.shape("a").unwrap().glyphs, vec![1]);
    let mut expected = vec![String::new(); 9];
    expected.push("u1F600".to_owned());
    assert_eq!(font.glyph_names().to_vec(), expected);

    let unmapped_bytes = marked_bytes(|f| {
        f.tables.insert(
            *b"cmap",
            TestFont::words(&[0, 1, 3, 10, 0, 12, 12, 0, 0, 28, 0, 0, 0, 1, 1, 0xF600, 1, 0xF601, 0, 0]),
        );
    });
    let unmapped = open_font(&unmapped_bytes).unwrap();
    assert!(unmapped.shape("😀").is_none());
    let mut expected2 = vec![String::new(), "u1F601".to_owned()];
    expected2.extend(std::iter::repeat_n(String::new(), 7));
    assert_eq!(unmapped.glyph_names().to_vec(), expected2);
}

#[test]
fn test_only_known_forms_of_a_rule_are_read() {
    let width = |table: &[i32]| -> Option<f64> {
        let mut l = vec![1, 0, 1, 8];
        l.extend_from_slice(table);
        let bytes = marked_bytes(|f| {
            f.tables.insert(*b"GPOS", TestFont::layout(b"dist", &[0], &[l]));
        });
        open_font(&bytes).unwrap().shape("a").map(|s| s.width)
    };
    let glyphs = |table: &[i32]| -> Option<Vec<u16>> {
        let mut l = vec![1, 0, 1, 8];
        l.extend_from_slice(table);
        let bytes = marked_bytes(|f| {
            f.tables.insert(*b"GSUB", TestFont::layout(b"ccmp", &[0], &[l]));
        });
        open_font(&bytes).unwrap().shape("a").map(|s| s.glyphs)
    };
    assert_eq!(width(&[1, 8, 4, 100, 1, 1, 1]), Some(0.6));
    assert_eq!(width(&[1, 8, 4, 100, 3, 1, 1]), Some(0.5));
    assert_eq!(width(&[2, 10, 4, 1, 100, 1, 1, 1]), Some(0.6));
    assert_eq!(width(&[2, 10, 4, 0, 100, 1, 1, 1]), Some(0.5));
    assert_eq!(width(&[2, 10, 0x104, 1, 100, 1, 1, 1]), Some(0.5));
    assert_eq!(width(&[3, 10, 4, 1, 100, 1, 1, 1]), Some(0.5));
    assert_eq!(glyphs(&[2, 8, 1, 4, 1, 1, 1]), Some(vec![4]));
    assert_eq!(glyphs(&[3, 8, 1, 4, 1, 1, 1]), Some(vec![1]));
}

#[test]
fn test_a_rule_that_uses_a_huge_one_many_times_is_cut_short() {
    let uses = 16_000i32;
    let everything = vec![1, 0, 1, 8, 1, 6, 1, 2, 1, 0, 0xFFFF, 0];
    let mut rule = vec![6, 0, 1, 8, 3, 0, 1, 12 + uses * 4, 0, uses];
    rule.extend(std::iter::repeat_n(0, (uses * 2) as usize));
    rule.extend_from_slice(&[1, 1, 1]);
    let bytes = marked_bytes(|f| {
        f.tables.insert(*b"GSUB", TestFont::layout(b"ccmp", &[1], &[everything, rule]));
    });
    let font = open_font(&bytes).unwrap();
    let glyph = font.shape("a").unwrap().glyphs[0];
    assert!(glyph > 1 && glyph < 20);
}

fn families(records: &[(i32, i32)], text: &[u8]) -> Vec<String> {
    let mut font = TestFont::new("Names", "Names", 500);
    let mut words_vec = vec![0, records.len() as i32, (6 + records.len() * 12) as i32];
    for &(platform, encoding) in records {
        words_vec.extend_from_slice(&[platform, encoding, 0, 1, text.len() as i32, 0]);
    }
    let mut table = TestFont::words(&words_vec);
    table.extend_from_slice(text);
    font.tables.insert(*b"name", table);
    let bytes = font.bytes();
    Face::faces(&bytes).first().unwrap().names().family
}

#[test]
fn test_many_long_names_are_cut_short() {
    let name = vec![0x61u8; 1_000];
    assert_eq!(families(&[(1, 0)], &name).iter().map(|s| s.len()).collect::<Vec<_>>(), vec![1_000]);
    assert_eq!(families(&vec![(1, 0); 5_000], &name).len(), 16);
}

#[test]
fn test_names_in_other_encodings_are_not_read() {
    for pair in [(0, 3), (0, 4), (3, 0), (3, 1), (3, 10)] {
        assert_eq!(families(&[pair], &[0, 0x4D, 0x04, 0x4F]), vec!["Mя"]);
    }
    assert_eq!(families(&[(1, 0)], &[0x4D, 0x79]), vec!["My"]);
    for pair in [(1, 1), (2, 0), (2, 1), (3, 2), (3, 5)] {
        assert_eq!(families(&[pair], &[0x4D, 0x79]), Vec::<String>::new());
    }
}

#[test]
fn test_the_english_style_comes_before_the_other_languages_of_windows() {
    let styles = |records: &[(i32, i32, &str)]| {
        let mut font = TestFont::new("Names", "Names", 500);
        let mut words = vec![0, records.len() as i32, (6 + records.len() * 12) as i32];
        let mut storage = Vec::new();
        for &(platform, language, style) in records {
            let text = match platform {
                1 => style.as_bytes().to_vec(),
                _ => TestFont::words(&style.encode_utf16().map(i32::from).collect::<Vec<_>>()),
            };
            let encoding = i32::from(platform == 3);
            words.extend_from_slice(&[platform, encoding, language, 2, text.len() as i32, storage.len() as i32]);
            storage.extend_from_slice(&text);
        }
        font.tables.insert(*b"name", [TestFont::words(&words), storage].concat());
        Face::faces(&font.bytes())[0].names().style
    };
    let localized = [(1, 1, "Gras"), (1, 2, "Fett"), (3, 0x409, "Bold")];
    assert_eq!(styles(&localized), ["Bold", "Gras", "Fett"]);
    let tahoma = [(3, 0x403, "Negreta"), (3, 0x407, "Fett"), (3, 0x409, "Bold"), (3, 0x419, "Полужирный")];
    assert_eq!(styles(&tahoma), ["Bold", "Negreta", "Fett", "Полужирный"]);
    let arial = [(1, 0, "Bold"), (3, 0x403, "Negreta"), (3, 0x409, "Bold"), (3, 0x40A, "Negrita"), (3, 0x809, "Bold")];
    assert_eq!(styles(&arial), ["Bold", "Bold", "Negreta", "Bold", "Negrita"]);
    assert_eq!(styles(&[(3, 0x403, "Negreta"), (3, 0x407, "Fett")]), ["Negreta", "Fett"]);
}

#[test]
fn test_the_full_style_name_is_read_in_english() {
    let full_style = |records: &[(i32, i32, i32, &str)]| {
        let mut font = TestFont::new("Names", "Names", 500);
        let mut words = vec![0, records.len() as i32, (6 + records.len() * 12) as i32];
        let mut storage = Vec::new();
        for &(platform, language, id, style) in records {
            let text = TestFont::words(&style.encode_utf16().map(i32::from).collect::<Vec<_>>());
            words.extend_from_slice(&[platform, 1, language, id, text.len() as i32, storage.len() as i32]);
            storage.extend_from_slice(&text);
        }
        font.tables.insert(*b"name", [TestFont::words(&words), storage].concat());
        Face::faces(&font.bytes())[0].names().full_style
    };
    let semibold = [(3, 0x403, 17, "Seminegreta"), (3, 0x409, 2, "Regular"), (3, 0x409, 17, "Semibold")];
    assert_eq!(full_style(&semibold).as_deref(), Some("Semibold"));
    assert_eq!(full_style(&[(0, 0, 17, "Black"), (3, 0x809, 17, "Heavy")]).as_deref(), Some("Black"));
    assert_eq!(full_style(&[(3, 0x409, 2, "Bold"), (3, 0x407, 17, "Fett")]), None);
}

#[test]
fn test_a_short_answer_is_no_font() {
    assert_eq!(Face::faces(&[0, 1]).len(), 0);
    assert_eq!(Face::faces(&[]).len(), 0);
}

fn emoji_bytes(is_extended: bool, change: impl FnOnce(&mut TestFont)) -> Vec<u8> {
    let mut font = TestFont { is_extended, ..TestFont::new("Noto Color Emoji", "NotoColorEmoji", 1250) };
    "😀👍🏽👩\u{200D}🚀🇦🇨🇺🇳❤🔥1\u{20E3}".chars().for_each(|scalar| font.add(scalar));
    for sequence in ["👍🏽", "👩\u{200D}🚀", "👩🏽\u{200D}🚀", "🇦🇺", "🇦🇨", "❤\u{200D}🔥", "1\u{20E3}"]
    {
        font.join(sequence, None);
    }
    change(&mut font);
    font.bytes()
}

fn text_bytes(family: &str, format: i32) -> Vec<u8> {
    let post_script = family.replace(' ', "") + "-Book";
    let mut text = TestFont { style: "Book".to_owned(), format, ..TestFont::new(family, &post_script, 500) };
    "ab1 ❤".chars().for_each(|scalar| text.add(scalar));
    text.bytes()
}

fn names(font: &Font<'_>, text: &str) -> Option<Vec<String>> {
    let glyphs = font.shape(text)?.glyphs;
    glyphs.iter().map(|&glyph| font.glyph_names().get(usize::from(glyph)).map(str::to_owned)).collect()
}

#[test]
fn test_an_emoji_is_one_glyph_only_when_the_font_has_it() {
    for is_extended in [false, true] {
        let bytes = emoji_bytes(is_extended, |_| {});
        let font = open_font(&bytes).unwrap();
        for (emoji, expected) in [
            ("😀", &["u1F600"][..]),
            ("👍🏽", &["u1F44D.3"]),
            ("👩\u{200D}🚀", &["u1F469_u1F680"]),
            ("👩🏽\u{200D}🚀", &["u1F469_u1F680.3"]),
            ("🇦🇨", &["u1F1E6_u1F1E8"]),
            ("1\u{FE0F}\u{20E3}", &["u0031_u20E3"]),
            ("❤\u{FE0F}\u{200D}🔥", &["u2764_u1F525"]),
            ("😀🏽", &["u1F600", "u1F3FD"]),
            ("🇨🇦", &["u1F1E8", "u1F1E6"]),
        ] {
            assert_eq!(names(&font, emoji).unwrap(), expected, "{emoji}");
        }
        assert_eq!(font.shape("👩🏽\u{200D}🚀").unwrap().width, 1.25);
        assert!(font.shape("🍕").is_none());
    }
}

#[test]
fn test_every_name_of_a_shared_glyph_is_listed_in_its_reading_order() {
    let bytes = emoji_bytes(false, |font| {
        font.join("🇺🇳", Some("🇦🇺"));
        font.glyphs.insert(0xFE4E5, font.glyph("🇦🇺"));
        font.join("🚀\u{200D}👩", Some("👩\u{200D}🚀"));
        font.join("🔥\u{200D}❤", Some("❤\u{200D}🔥"));
        font.join("👩\u{200D}👩", None);
    });
    let listed = open_font(&bytes).unwrap().glyph_names().to_vec();
    let found: Vec<&str> = listed.iter().map(String::as_str).filter(|name| !name.is_empty()).collect();
    assert_eq!(found.iter().collect::<BTreeSet<_>>().len(), found.len());
    for name in ["u1F600", "u1F1E6_u1F1FA", "u1F1FA_u1F1F3", "u1F469_u1F680", "u2764_u1F525"] {
        assert!(found.contains(&name), "{name}");
    }
    assert!(!found.iter().any(|name| name.contains("FE4E5") || name.contains("200D")));
    for name in ["u1F680_u1F469", "u1F525_u2764", "u1F469_u1F469"] {
        assert!(!found.contains(&name), "{name}");
    }
    assert_eq!(listed[0], "");
}

#[test]
fn test_both_character_maps_are_read() {
    for format in [4, 12] {
        let bytes = text_bytes("DejaVu Sans", format);
        let font = open_font(&bytes).unwrap();
        for (glyph, character) in (1..).zip(["a", "b", "1", " ", "❤"]) {
            assert_eq!(font.shape(character).unwrap().glyphs, [glyph], "{format} {character}");
        }
        assert!(font.shape("c").is_none());
    }
}

#[test]
fn test_every_font_of_a_collection_is_read() {
    let mut header = [&b"ttcf"[..], &TestFont::words(&[1, 0, 0, 2])].concat();
    let mut body = Vec::new();
    for mut font in [text_bytes("Noto Sans", 12), emoji_bytes(true, |_| {})] {
        let start = 20 + body.len();
        header.extend(TestFont::number(start as i64, 4));
        for record in 0..usize::from(font[5]) {
            let place = &mut font[20 + record * 16..][..4];
            let moved = u32::from_be_bytes((&*place).try_into().unwrap()) + start as u32;
            place.copy_from_slice(&moved.to_be_bytes());
        }
        body.extend(font);
    }
    let bytes = [header, body].concat();
    let faces = Face::faces(&bytes);
    let families: Vec<_> = faces.iter().map(|face| face.names().family).collect();
    assert_eq!(families, [["Noto Sans"], ["Noto Color Emoji"]]);
    assert_eq!(Font::new(&faces[0]).unwrap().shape("ab").unwrap().glyphs, [1, 2]);
    assert_eq!(names(&Font::new(&faces[1]).unwrap(), "👩🏽\u{200D}🚀").unwrap(), ["u1F469_u1F680.3"]);
}

#[test]
fn test_a_cut_font_is_no_font() {
    let whole = text_bytes("DejaVu Sans", 4);
    assert!(open_font(&whole).is_some());
    assert!(open_font(&whole[..200]).is_none() && open_font(&[]).is_none());
}

#[test]
fn test_damaged_rules_are_read_within_their_bounds() {
    for original in
        [couples_bytes(), emoji_bytes(false, |_| {}), emoji_bytes(true, |_| {}), text_bytes("DejaVu Sans", 4)]
    {
        assert!(open_font(&original).is_some());
        for index in 0..original.len() {
            let mut damaged = original.clone();
            damaged[index] = if damaged[index] == 0xFF { 0 } else { 0xFF };
            for bytes in [&damaged[..], &original[..index]] {
                Face::faces(bytes).iter().for_each(|face| drop(face.names()));
                let Some(font) = open_font(bytes) else { continue };
                assert!(font.glyph_names().len() <= (1 << 16));
                for character in ["a", "👩‍❤️‍👨", "👨‍❤‍👩", "👩🏽‍🚀", "🇦🇨"] {
                    assert!(font.shape(character).map_or(0.0, |s| s.width) >= 0.0);
                }
            }
        }
    }
}

#[test]
fn face_and_table_limits_are_enforced() {
    let make_ttc = |count: u32| -> Vec<u8> {
        let mut out = b"ttcf".to_vec();
        out.extend_from_slice(&0x0001_0000u32.to_be_bytes());
        out.extend_from_slice(&count.to_be_bytes());
        let start = 12 + count * 4;
        for _ in 0..count {
            out.extend_from_slice(&start.to_be_bytes());
        }
        out.extend_from_slice(&[0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        out
    };
    assert_eq!(Face::faces(&make_ttc(64)).len(), 64);
    assert_eq!(Face::faces(&make_ttc(65)).len(), 0);

    let make_sfnt = |tables: u16| -> Vec<u8> {
        let mut out = vec![0, 1, 0, 0];
        out.extend_from_slice(&tables.to_be_bytes());
        out.extend_from_slice(&[0; 6]);
        out.resize(12 + usize::from(tables) * 16, 0);
        out
    };
    assert_eq!(Face::faces(&make_sfnt(256)).len(), 1);
    assert_eq!(Face::faces(&make_sfnt(257)).len(), 0);

    let mut big = vec![0u8; 12 + 16 + (1 << 22) + 1];
    big[..12].copy_from_slice(&[0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    big[12..16].copy_from_slice(b"head");
    big[20..24].copy_from_slice(&28u32.to_be_bytes());
    big[24..28].copy_from_slice(&((1u32 << 22) + 1).to_be_bytes());
    let face = &Face::faces(&big)[0];
    assert!(face.has(b"head"));
    assert!(face.table(b"head").is_none());
    assert!(face.part(b"head", 0, 10).is_some());
    assert!(face.bytes(b"head", 0, 10).is_some());
    assert!(face.bytes(b"head", 0, 0).is_none());

    big[24..28].copy_from_slice(&u32::MAX.to_be_bytes());
    let tables = Tables::all(|start, count| Some(big[start..start + count].to_vec()));
    let parts = [(0, 1 << 26), (0, (1 << 26) + 1), (5, usize::MAX), (u32::MAX as usize, 1)];
    let read = parts.map(|(start, count)| {
        tables[0].part(b"head", start, count, |start, count| Some([start as u8, (count >> 24) as u8]))
    });
    assert_eq!(read, [Some([28, 4]), None, None, None]);
}

#[test]
fn test_naming_drawn_parts_has_a_limit_of_work() {
    let silhouette = |uses: i32| {
        let mut rule = vec![6, 0, 1, 8, 3, 0, 1, 16 + uses * 4, 0, uses + 1];
        rule.extend((0..uses).flat_map(|_| [0, 2]));
        rule.extend_from_slice(&[0, 1, 1, 1, 1]);
        let named = TestFont::lookup(1, TestFont::singles(&[(1, 2)]));
        let long = [vec![3], vec![4; 30_000]].concat();
        let unnamed = TestFont::lookup(4, TestFont::ligatures_table(&[(long, 3)], false));
        let mut font = TestFont::new("Emoji", "Emoji", 1000);
        font.add('👩');
        for part in ["x", "y", "z"] {
            font.add_part(part);
        }
        font.tables.insert(*b"GSUB", TestFont::layout(b"ccmp", &[0], &[rule, named, unnamed]));
        open_font(&font.bytes()).unwrap().glyph_names().get(2).map(str::to_owned)
    };
    assert_eq!(silhouette(100).as_deref(), Some("silhouette.2"));
    assert_eq!(silhouette(5_000).as_deref(), Some(""));
}
