use crate::characters::CharMap;
use crate::face::Face;
use crate::lookups::{LookupKind, LookupTable, ShapedGlyph};
use crate::unicode::{is_attachment, is_default_ignorable, is_emoji, is_emoji_modifier_base, is_unassigned};
use path_raster::uint;
use std::borrow::Cow;
use std::collections::{BTreeMap, HashSet};
use std::fmt::Write;
use std::sync::OnceLock;

const MAXIMUM_GLYPH_NAMES: usize = u16::MAX as usize + 1;
const MAXIMUM_NAMING_STEPS: usize = 1 << 24;

#[derive(Clone, Debug, PartialEq)]
pub struct Shape {
    pub glyphs: Vec<u16>,
    pub width: f64,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct GlyphNames {
    len: usize,
    entries: Vec<(u16, u32, u16)>,
    text: String,
}

impl GlyphNames {
    pub fn len(&self) -> usize {
        self.len
    }

    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    pub fn get(&self, index: usize) -> Option<&str> {
        if index >= self.len {
            return None;
        }
        let key = index as u16;
        match self.entries.binary_search_by_key(&key, |entry| entry.0) {
            Ok(pos) => {
                let (_, start, length) = self.entries[pos];
                Some(&self.text[start as usize..start as usize + usize::from(length)])
            }
            Err(_) => Some(""),
        }
    }

    pub fn non_empty(&self) -> impl Iterator<Item = (usize, &str)> + '_ {
        self.entries.iter().map(|&(index, start, length)| {
            (usize::from(index), &self.text[start as usize..start as usize + usize::from(length)])
        })
    }

    pub fn to_vec(&self) -> Vec<String> {
        let mut out = vec![String::new(); self.len];
        for (index, name) in self.non_empty() {
            out[index] = name.to_owned();
        }
        out
    }
}

#[derive(Clone, Debug)]
pub struct Font<'a> {
    glyph_names: OnceLock<GlyphNames>,
    glyphs: usize,
    units_per_em: usize,
    metrics: usize,
    advances: Cow<'a, [u8]>,
    characters: CharMap,
    substitutions: LookupTable,
    adjustments: LookupTable,
}

impl<'a> Font<'a> {
    pub fn new(face: &Face<'a>) -> Option<Self> {
        let units_per_em = face.table(b"head").and_then(|head| uint(head, 18, 2)).filter(|&u| u > 0)?;
        let count = face.table(b"maxp").and_then(|maxp| uint(maxp, 4, 2)).filter(|&c| c > 0)?;
        let metrics = face.table(b"hhea").and_then(|hhea| uint(hhea, 34, 2)).filter(|&m| m > 0)?;
        let advances = face.table(b"hmtx")?;
        let cmap = face.table(b"cmap")?;
        let characters = CharMap::parse_format12(cmap, 0, count).or_else(|| CharMap::parse_format4(cmap, count))?;
        let substitutions =
            face.table(b"GSUB").map(|t| LookupTable::read(t, LookupKind::Substitution)).unwrap_or_default();
        let adjustments = face.table(b"GPOS").map(|t| LookupTable::read(t, LookupKind::Adjustment)).unwrap_or_default();
        let glyph_names = OnceLock::new();
        Some(Self {
            glyph_names,
            glyphs: count,
            units_per_em,
            metrics,
            advances: Cow::Borrowed(advances),
            characters,
            substitutions,
            adjustments,
        })
    }

    pub fn into_owned(self) -> Font<'static> {
        Font {
            glyph_names: self.glyph_names,
            glyphs: self.glyphs,
            units_per_em: self.units_per_em,
            metrics: self.metrics,
            advances: Cow::Owned(self.advances.into_owned()),
            characters: self.characters,
            substitutions: self.substitutions,
            adjustments: self.adjustments,
        }
    }

    pub fn coverage(face: &Face<'a>) -> CharMap {
        let Some(count) = face.table(b"maxp").and_then(|maxp| uint(maxp, 4, 2)).filter(|&c| c > 0) else {
            return CharMap::default();
        };
        let Some(cmap) = face.table(b"cmap") else { return CharMap::default() };
        CharMap::parse_format12(cmap, 0, count).or_else(|| CharMap::parse_format4(cmap, count)).unwrap_or_default()
    }

    pub fn glyph_names(&self) -> &GlyphNames {
        self.glyph_names.get_or_init(|| build_glyph_names(&self.characters, &self.substitutions, self.glyphs))
    }

    pub fn glyph(&self, scalar: char) -> Option<u16> {
        self.characters.get(u32::from(scalar))
    }

    pub fn advance(&self, glyph: u16) -> f64 {
        let index = usize::from(glyph).min(self.metrics - 1);
        let value = uint(&self.advances, index * 4, 2).unwrap_or(0);
        value as f64 / self.units_per_em as f64
    }

    pub fn shape(&self, character: &str) -> Option<Shape> {
        let mut glyphs = Vec::with_capacity(character.len());
        for scalar in character.chars() {
            let code = u32::from(scalar);
            let glyph = self.characters.get(code).unwrap_or(0);
            let is_hidden = is_default_ignorable(code);
            if !is_hidden && glyph == 0 {
                return None;
            }
            glyphs.push(ShapedGlyph { glyph, is_hidden, adjustment: 0 });
        }
        for table in [&self.substitutions, &self.adjustments] {
            for lookup in &table.lookups {
                let mut at = 0;
                while at < glyphs.len() {
                    at = lookup.apply(&table.parts, &mut glyphs, at).unwrap_or(at + 1);
                }
            }
        }
        glyphs.retain(|g| !g.is_hidden);
        if glyphs.iter().any(|g| g.glyph == 0) {
            return None;
        }
        let mut units: i64 = 0;
        let mut out_glyphs = Vec::with_capacity(glyphs.len());
        for g in glyphs {
            let index = usize::from(g.glyph).min(self.metrics - 1);
            let adv = uint(&self.advances, index * 4, 2).unwrap_or(0) as i64;
            units = units.saturating_add(adv).saturating_add(g.adjustment);
            out_glyphs.push(g.glyph);
        }
        Some(Shape { glyphs: out_glyphs, width: units.max(0) as f64 / self.units_per_em as f64 })
    }
}

struct SequenceStore {
    inline: Vec<(u32, u16)>,
    extra: BTreeMap<u16, (u32, u16)>,
    pool: Vec<u32>,
}

impl SequenceStore {
    fn new(glyphs: usize) -> Self {
        Self { inline: vec![(0, 0); glyphs], extra: BTreeMap::new(), pool: Vec::new() }
    }

    fn insert_if_absent(&mut self, glyph: u16, sequence: &[u32]) {
        let idx = usize::from(glyph);
        if idx < self.inline.len() {
            if self.inline[idx].1 == 0 {
                let start = self.pool.len() as u32;
                self.pool.extend_from_slice(sequence);
                self.inline[idx] = (start, sequence.len() as u16);
            }
        } else if !self.extra.contains_key(&glyph) {
            let start = self.pool.len() as u32;
            self.pool.extend_from_slice(sequence);
            self.extra.insert(glyph, (start, sequence.len() as u16));
        }
    }

    fn get(&self, glyph: u16) -> Option<&[u32]> {
        let idx = usize::from(glyph);
        let (start, len) = if idx < self.inline.len() {
            let entry = self.inline[idx];
            if entry.1 == 0 {
                return None;
            }
            entry
        } else {
            *self.extra.get(&glyph)?
        };
        let start = start as usize;
        Some(&self.pool[start..start + usize::from(len)])
    }
}

fn build_glyph_names(characters: &CharMap, substitutions: &LookupTable, glyphs: usize) -> GlyphNames {
    let has_ligatures = substitutions.lookups.iter().any(|lookup| !lookup.ligatures.is_empty());
    let mut sequences = if has_ligatures { Some(SequenceStore::new(glyphs)) } else { None };
    let mut by_glyph: Vec<(u32, u16)> = vec![(0, 0); glyphs];
    let mut more: Vec<(u32, u16)> = Vec::new();
    let mut text = String::new();
    let mut known: HashSet<String> = HashSet::new();
    let mut candidate = String::new();

    let mut add = |sequence: &[u32], glyph: u16, sequences: &mut Option<SequenceStore>| {
        if let Some(store) = sequences.as_mut() {
            store.insert_if_absent(glyph, sequence);
        }
        let idx = usize::from(glyph);
        if glyph == 0 || idx >= glyphs {
            return;
        }
        if !format_emoji_name(sequence, &mut candidate) {
            return;
        }
        if !known.insert(candidate.clone()) {
            return;
        }
        let start = text.len() as u32;
        let length = candidate.len() as u16;
        text.push_str(&candidate);
        if by_glyph[idx].1 == 0 {
            by_glyph[idx] = (start, length);
        } else {
            more.push((start, length));
        }
    };

    for (character, glyph) in characters.iter() {
        add(&[character], glyph, &mut sequences);
    }

    if let Some(mut store) = sequences {
        let mut joined: Vec<u32> = Vec::with_capacity(32);
        for substitution in &substitutions.lookups {
            for &ligature in &substitution.ligatures {
                joined.clear();
                let Some(first_seq) = store.get(ligature.first) else { continue };
                if first_seq.len() > 32 {
                    continue;
                }
                joined.extend_from_slice(first_seq);
                let mut ok = true;
                for &part in substitution.ligature_rest(ligature) {
                    let Some(part_seq) = store.get(part) else {
                        ok = false;
                        break;
                    };
                    if joined.len() + part_seq.len() > 32 {
                        ok = false;
                        break;
                    }
                    joined.extend_from_slice(part_seq);
                }
                if ok {
                    let glyph = ligature.glyph;
                    store.insert_if_absent(glyph, &joined);
                    let idx = usize::from(glyph);
                    if glyph > 0
                        && idx < glyphs
                        && format_emoji_name(&joined, &mut candidate)
                        && known.insert(candidate.clone())
                    {
                        let start = text.len() as u32;
                        let length = candidate.len() as u16;
                        text.push_str(&candidate);
                        if by_glyph[idx].1 == 0 {
                            by_glyph[idx] = (start, length);
                        } else {
                            more.push((start, length));
                        }
                    }
                }
            }
        }
    }

    let mut steps = MAXIMUM_NAMING_STEPS;
    'naming: for lookup in &substitutions.lookups {
        for context in &lookup.contexts {
            for &(_, part_id) in &context.changes {
                let Some(part_id) = part_id else { continue };
                let part_lookup = &substitutions.parts[part_id];
                for &(from, glyph) in &part_lookup.singles {
                    let idx = usize::from(glyph);
                    if glyph > 0
                        && idx < glyphs
                        && by_glyph[idx].1 == 0
                        && usize::from(from) < glyphs
                        && by_glyph[usize::from(from)].1 != 0
                    {
                        let start = text.len() as u32;
                        let _ = write!(text, "silhouette.{glyph}");
                        by_glyph[idx] = (start, (text.len() - start as usize) as u16);
                    }
                }
                for &ligature in &part_lookup.ligatures {
                    let glyph = ligature.glyph;
                    let idx = usize::from(glyph);
                    if glyph > 0 && idx < glyphs && by_glyph[idx].1 == 0 {
                        let rest = part_lookup.ligature_rest(ligature);
                        if steps <= rest.len() {
                            break 'naming;
                        }
                        steps -= rest.len() + 1;
                        let has_named = (usize::from(ligature.first) < glyphs
                            && by_glyph[usize::from(ligature.first)].1 != 0)
                            || rest.iter().any(|&p| usize::from(p) < glyphs && by_glyph[usize::from(p)].1 != 0);
                        if has_named {
                            let start = text.len() as u32;
                            let _ = write!(text, "silhouette.{glyph}");
                            by_glyph[idx] = (start, (text.len() - start as usize) as u16);
                        }
                    }
                }
            }
        }
    }

    let len = (glyphs + more.len()).min(MAXIMUM_GLYPH_NAMES);
    let mut entries = Vec::new();
    for (index, &(start, length)) in by_glyph.iter().enumerate().take(len) {
        if length != 0 {
            entries.push((index as u16, start, length));
        }
    }
    for (offset, &(start, length)) in more.iter().enumerate() {
        let index = glyphs + offset;
        if index >= len {
            break;
        }
        if length != 0 {
            entries.push((index as u16, start, length));
        }
    }
    GlyphNames { len, entries, text }
}

fn format_emoji_name(sequence: &[u32], out: &mut String) -> bool {
    let mut parts: [(u32, u32); 32] = [(0, 0); 32];
    let mut count = 0usize;
    let mut is_joined = false;
    for &scalar in sequence {
        if scalar == 0x200D {
            is_joined = true;
            continue;
        }
        if scalar == 0xFE0F {
            continue;
        }
        if count > 0 && (0x1F3FB..=0x1F3FF).contains(&scalar) {
            parts[count - 1].1 = scalar - 0x1F3FA;
        } else {
            if count >= parts.len() {
                return false;
            }
            parts[count] = (scalar, 0);
            count += 1;
        }
    }
    if count == 0 {
        return false;
    }
    let first = parts[0];
    let last = parts[count - 1];
    if char::from_u32(first.0).is_none() {
        return false;
    }
    if !is_emoji(first.0) && !is_unassigned(first.0) {
        return false;
    }
    if count > 2 && parts[1..count - 1].iter().any(|part| part.1 != 0) {
        return false;
    }
    if count > 1 {
        let first_is_person = char::from_u32(first.0).is_some() && is_emoji_modifier_base(first.0);
        let last_is_person = char::from_u32(last.0).is_some() && is_emoji_modifier_base(last.0);
        let is_reversed = last_is_person || (!first_is_person && !is_attachment(parts[1].0));
        if is_joined && is_reversed {
            return false;
        }
        if count <= 2 && last.0 == 0xE007F {
            return false;
        }
    }
    out.clear();
    for (index, &(scalar, _)) in parts[..count].iter().enumerate() {
        if index > 0 {
            out.push('_');
        }
        let _ = write!(out, "u{scalar:04X}");
    }
    if count > 1 && last.1 > 0 {
        let _ = write!(out, ".{}{}", first.1, last.1);
    } else if first.1 > 0 {
        let _ = write!(out, ".{}", first.1);
    }
    true
}
