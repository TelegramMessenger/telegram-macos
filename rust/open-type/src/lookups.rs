use path_raster::uint;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LookupKind {
    Substitution,
    Adjustment,
}

#[derive(Clone, Copy, Debug)]
pub struct ShapedGlyph {
    pub glyph: u16,
    pub is_hidden: bool,
    pub adjustment: i64,
}

#[derive(Clone, Debug, Default)]
pub struct GlyphSet {
    ranges: Vec<(u16, u16)>,
}

impl GlyphSet {
    fn from_ranges(mut ranges: Vec<(u16, u16)>) -> Self {
        if ranges.is_empty() {
            return Self { ranges };
        }
        ranges.sort_unstable();
        let mut merged: Vec<(u16, u16)> = Vec::with_capacity(ranges.len());
        for (start, end) in ranges {
            if let Some(last) = merged.last_mut()
                && u32::from(start) <= u32::from(last.1) + 1
            {
                if end > last.1 {
                    last.1 = end;
                }
            } else {
                merged.push((start, end));
            }
        }
        Self { ranges: merged }
    }

    pub fn contains(&self, glyph: u16) -> bool {
        let index = self.ranges.partition_point(|&(_, end)| end < glyph);
        index < self.ranges.len() && glyph >= self.ranges[index].0
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Ligature {
    pub first: u16,
    pub glyph: u16,
    pub rest_start: u32,
    pub rest_len: u16,
}

#[derive(Clone, Debug)]
pub struct GlyphContext {
    pub before: Vec<GlyphSet>,
    pub matched: Vec<GlyphSet>,
    pub after: Vec<GlyphSet>,
    pub changes: Vec<(usize, Option<usize>)>,
}

#[derive(Clone, Debug, Default)]
pub struct GlyphLookup {
    pub singles: Vec<(u16, u16)>,
    pub ligatures: Vec<Ligature>,
    pub rest_pool: Vec<u16>,
    pub adjustments: Vec<(u16, i16)>,
    pub contexts: Vec<GlyphContext>,
}

impl GlyphLookup {
    fn finalize(&mut self) {
        if !self.singles.is_empty() {
            self.singles.sort_by_key(|entry| entry.0);
            self.singles.dedup_by_key(|entry| entry.0);
        }
        if !self.adjustments.is_empty() {
            self.adjustments.sort_by_key(|entry| entry.0);
            self.adjustments.dedup_by_key(|entry| entry.0);
        }
        if !self.ligatures.is_empty() {
            self.ligatures.sort_by_key(|entry| entry.first);
        }
    }

    fn size(&self) -> usize {
        self.singles.len() + self.adjustments.len() + self.ligatures.len()
    }

    pub fn ligature_rest(&self, ligature: Ligature) -> &[u16] {
        let start = ligature.rest_start as usize;
        &self.rest_pool[start..start + usize::from(ligature.rest_len)]
    }

    fn single(&self, glyph: u16) -> Option<u16> {
        self.singles.binary_search_by_key(&glyph, |entry| entry.0).ok().map(|index| self.singles[index].1)
    }

    fn adjustment(&self, glyph: u16) -> Option<i16> {
        self.adjustments.binary_search_by_key(&glyph, |entry| entry.0).ok().map(|index| self.adjustments[index].1)
    }

    fn ligatures_for(&self, first: u16) -> &[Ligature] {
        let start = self.ligatures.partition_point(|entry| entry.first < first);
        let mut end = start;
        while end < self.ligatures.len() && self.ligatures[end].first == first {
            end += 1;
        }
        &self.ligatures[start..end]
    }

    pub fn apply(&self, parts: &[GlyphLookup], glyphs: &mut Vec<ShapedGlyph>, start: usize) -> Option<usize> {
        let first = glyphs[start].glyph;
        if let Some(glyph) = self.single(first) {
            glyphs[start] = ShapedGlyph { glyph, is_hidden: false, adjustment: 0 };
            return Some(start + 1);
        }
        if let Some(adjustment) = self.adjustment(first) {
            glyphs[start].adjustment = glyphs[start].adjustment.saturating_add(i64::from(adjustment));
            return Some(start + 1);
        }
        for &ligature in self.ligatures_for(first) {
            let rest = self.ligature_rest(ligature);
            let mut end = start;
            if !match_places(glyphs, start as isize + 1, 1, rest.len(), |part, g| rest[part] == g, |place| end = place) {
                continue;
            }
            glyphs.splice(start..=end, [ShapedGlyph { glyph: ligature.glyph, is_hidden: false, adjustment: 0 }]);
            return Some(start + 1);
        }
        for context in &self.contexts {
            if let Some(end) = context.apply(parts, glyphs, start) {
                return Some(end);
            }
        }
        None
    }
}

impl GlyphContext {
    fn apply(&self, parts: &[GlyphLookup], glyphs: &mut Vec<ShapedGlyph>, start: usize) -> Option<usize> {
        if !self.matched.first().is_some_and(|set| set.contains(glyphs[start].glyph)) {
            return None;
        }
        if !match_places(
            glyphs,
            start as isize - 1,
            -1,
            self.before.len(),
            |part, g| self.before[part].contains(g),
            |_| {},
        ) {
            return None;
        }
        let mut last = start;
        if !match_places(
            glyphs,
            start as isize,
            1,
            self.matched.len(),
            |part, g| self.matched[part].contains(g),
            |place| last = place,
        ) {
            return None;
        }
        if !match_places(
            glyphs,
            last as isize + 1,
            1,
            self.after.len(),
            |part, g| self.after[part].contains(g),
            |_| {},
        ) {
            return None;
        }
        if self.changes.is_empty() {
            return Some(last + 1);
        }
        let mut matched_places =
            places(glyphs, start as isize, 1, self.matched.len(), |part, g| self.matched[part].contains(g))?;
        for &(part, lookup_id) in &self.changes {
            let Some(&place) = matched_places.get(part) else { continue };
            let Some(lookup_id) = lookup_id else { continue };
            let count = glyphs.len();
            if parts[lookup_id].apply(parts, glyphs, place).is_none() {
                continue;
            }
            let joined = count - glyphs.len();
            matched_places.retain(|&index| !(place + 1..place + 1 + joined).contains(&index));
            for index in &mut matched_places {
                if *index > place {
                    *index -= joined;
                }
            }
        }
        Some(matched_places.last().copied().unwrap_or(start) + 1)
    }
}

fn match_places(
    glyphs: &[ShapedGlyph],
    start: isize,
    step: isize,
    count: usize,
    fits: impl Fn(usize, u16) -> bool,
    mut each: impl FnMut(usize),
) -> bool {
    let mut at = start;
    for part in 0..count {
        while at >= 0
            && (at as usize) < glyphs.len()
            && glyphs[at as usize].is_hidden
            && !fits(part, glyphs[at as usize].glyph)
        {
            at += step;
        }
        if at < 0 || (at as usize) >= glyphs.len() || !fits(part, glyphs[at as usize].glyph) {
            return false;
        }
        each(at as usize);
        at += step;
    }
    true
}

fn places(
    glyphs: &[ShapedGlyph],
    start: isize,
    step: isize,
    count: usize,
    fits: impl Fn(usize, u16) -> bool,
) -> Option<Vec<usize>> {
    let mut found = Vec::with_capacity(count.min(glyphs.len()));
    match_places(glyphs, start, step, count, fits, |place| found.push(place)).then_some(found)
}

#[derive(Clone, Debug, Default)]
pub struct LookupTable {
    pub lookups: Vec<GlyphLookup>,
    pub parts: Vec<GlyphLookup>,
}

impl LookupTable {
    pub fn read(file: &[u8], kind: LookupKind) -> Self {
        let (Some(features), Some(start)) = (uint(file, 6, 2), uint(file, 8, 2)) else {
            return Self::default();
        };
        let mut reader = LookupReader::new(file, kind, start);
        let mut used = BTreeSet::new();
        let feature_count = uint(file, features, 2).unwrap_or(0);
        for index in 0..feature_count {
            let Some(at) = features.checked_add(2).and_then(|base| base.checked_add(index * 6)) else { break };
            let Some(offset) = uint(file, at + 4, 2) else { break };
            let tag = &file[at..at + 4];
            let wanted = match kind {
                LookupKind::Substitution => matches!(tag, b"ccmp" | b"clig" | b"liga" | b"rlig"),
                LookupKind::Adjustment => tag == b"dist",
            };
            if !wanted {
                continue;
            }
            if let Some(list_at) = features.checked_add(offset).and_then(|v| v.checked_add(2)) {
                used.extend(reader.list(list_at));
            }
        }
        let lookups = used.into_iter().map(|index| reader.lookup(index, false)).collect();
        Self { lookups, parts: reader.parts }
    }
}

struct LookupReader<'a> {
    file: &'a [u8],
    kind: LookupKind,
    lookups: Vec<usize>,
    budget: i64,
    parts: Vec<GlyphLookup>,
    part_map: BTreeMap<usize, usize>,
}

impl<'a> LookupReader<'a> {
    fn new(file: &'a [u8], kind: LookupKind, start: usize) -> Self {
        let count = uint(file, start, 2).unwrap_or(0);
        let mut lookups = Vec::with_capacity(count.min(file.len() / 2));
        for index in 0..count {
            let Some(at) = start.checked_add(2).and_then(|base| base.checked_add(index * 2)) else { break };
            let Some(offset) = uint(file, at, 2) else { break };
            if let Some(target) = start.checked_add(offset) {
                lookups.push(target);
            }
        }
        Self { file, kind, lookups, budget: 1 << 18, parts: Vec::new(), part_map: BTreeMap::new() }
    }

    fn words(&mut self, start: usize, count: usize) -> Vec<usize> {
        if (count as i64) >= self.budget {
            return Vec::new();
        }
        self.budget -= (count as i64) + 1;
        let mut out = Vec::with_capacity(count.min(self.file.len().saturating_sub(start) / 2));
        for index in 0..count {
            let Some(at) = start.checked_add(index * 2) else { break };
            let Some(word) = uint(self.file, at, 2) else { break };
            out.push(word);
        }
        out
    }

    fn list(&mut self, start: usize) -> Vec<usize> {
        let count = uint(self.file, start, 2).unwrap_or(0);
        match start.checked_add(2) {
            Some(at) => self.words(at, count),
            None => Vec::new(),
        }
    }

    fn lookup_part(&mut self, index: usize) -> Option<usize> {
        if let Some(&id) = self.part_map.get(&index) {
            self.budget = self.budget.saturating_sub(self.parts[id].size() as i64 + 1);
            return (self.budget > 0).then_some(id);
        }
        if index >= self.lookups.len() {
            return None;
        }
        let lookup = self.lookup(index, true);
        let id = self.parts.len();
        self.parts.push(lookup);
        self.part_map.insert(index, id);
        Some(id)
    }

    fn lookup(&mut self, index: usize, is_part: bool) -> GlyphLookup {
        let mut lookup = GlyphLookup::default();
        let Some(&base) = self.lookups.get(index) else { return lookup };
        let Some(subtables_at) = base.checked_add(4) else { return lookup };
        let offsets = self.list(subtables_at);
        for offset in offsets {
            let Some(mut table) = base.checked_add(offset) else { continue };
            let mut kind_type = uint(self.file, base, 2);
            let ext_type = match self.kind {
                LookupKind::Substitution => 7,
                LookupKind::Adjustment => 9,
            };
            if kind_type == Some(ext_type)
                && let Some(extended) = table.checked_add(4).and_then(|at| uint(self.file, at, 4))
            {
                kind_type = table.checked_add(2).and_then(|at| uint(self.file, at, 2));
                let Some(next) = table.checked_add(extended) else { continue };
                table = next;
            }
            match (self.kind, kind_type, uint(self.file, table, 2)) {
                (LookupKind::Substitution, Some(1), Some(format @ 1..=2)) => {
                    self.add_singles(table, format, &mut lookup);
                }
                (LookupKind::Substitution, Some(4), Some(1)) => {
                    self.add_ligatures(table, &mut lookup);
                }
                (LookupKind::Adjustment, Some(1), Some(format @ 1..=2)) => {
                    self.add_adjustments(table, format, &mut lookup);
                }
                (LookupKind::Substitution, Some(6), Some(3)) | (LookupKind::Adjustment, Some(8), Some(3))
                    if !is_part =>
                {
                    if let Some(context) = self.context(table) {
                        lookup.contexts.push(context);
                    }
                }
                _ => {}
            }
        }
        lookup.finalize();
        lookup
    }

    fn add_singles(&mut self, table: usize, format: usize, lookup: &mut GlyphLookup) {
        let (Some(coverage), Some(delta)) = (
            table.checked_add(2).and_then(|at| uint(self.file, at, 2)),
            table.checked_add(4).and_then(|at| uint(self.file, at, 2)),
        ) else {
            return;
        };
        let Some(cov_at) = table.checked_add(coverage) else { return };
        let covered = self.covered(cov_at);
        if format == 1 {
            lookup.singles.reserve(covered.len());
            for from in covered {
                lookup.singles.push((from as u16, ((from + delta) & 0xFFFF) as u16));
            }
        } else {
            let glyphs = match table.checked_add(4) {
                Some(at) => self.list(at),
                None => Vec::new(),
            };
            let pairs = covered.len().min(glyphs.len());
            lookup.singles.reserve(pairs);
            for (from, to) in covered.into_iter().zip(glyphs) {
                lookup.singles.push((from as u16, to as u16));
            }
        }
    }

    fn add_adjustments(&mut self, table: usize, format: usize, lookup: &mut GlyphLookup) {
        let (Some(coverage), Some(fields)) = (
            table.checked_add(2).and_then(|at| uint(self.file, at, 2)),
            table.checked_add(4).and_then(|at| uint(self.file, at, 2)),
        ) else {
            return;
        };
        if fields > 0xFF {
            return;
        }
        let header = if format == 1 { 6 } else { 8 };
        let Some(start) = table.checked_add(header + ((fields & 3).count_ones() as usize) * 2) else { return };
        let size = if format == 1 { 0 } else { (fields.count_ones() as usize) * 2 };
        let Some(cov_at) = table.checked_add(coverage) else { return };
        let covered = self.covered(cov_at);
        let count = if format == 1 {
            covered.len()
        } else {
            table.checked_add(6).and_then(|at| uint(self.file, at, 2)).unwrap_or(0)
        };
        let total = covered.len().min(count);
        lookup.adjustments.reserve(total);
        for (index, glyph) in covered.into_iter().take(count).enumerate() {
            if fields & 4 == 0 {
                lookup.adjustments.push((glyph as u16, 0));
            } else if let Some(value) =
                index.checked_mul(size).and_then(|off| start.checked_add(off)).and_then(|at| uint(self.file, at, 2))
            {
                lookup.adjustments.push((glyph as u16, value as u16 as i16));
            }
        }
    }

    fn add_ligatures(&mut self, table: usize, lookup: &mut GlyphLookup) {
        let Some(coverage) = table.checked_add(2).and_then(|at| uint(self.file, at, 2)) else { return };
        let Some(cov_at) = table.checked_add(coverage) else { return };
        let covered = self.covered(cov_at);
        let sets = match table.checked_add(4) {
            Some(at) => self.list(at),
            None => Vec::new(),
        };
        for (first, set) in covered.into_iter().zip(sets) {
            let Some(set_at) = table.checked_add(set) else { continue };
            let ligatures = self.list(set_at);
            for ligature in ligatures {
                let Some(at) = set_at.checked_add(ligature) else { continue };
                let (Some(glyph), Some(count)) =
                    (uint(self.file, at, 2), at.checked_add(2).and_then(|pos| uint(self.file, pos, 2)))
                else {
                    continue;
                };
                if count == 0 {
                    continue;
                }
                let rest_count = count - 1;
                let rest = match at.checked_add(4) {
                    Some(pos) => self.words(pos, rest_count),
                    None => Vec::new(),
                };
                if rest.len() == rest_count {
                    let rest_start = lookup.rest_pool.len() as u32;
                    lookup.rest_pool.extend(rest.into_iter().map(|g| g as u16));
                    lookup.ligatures.push(Ligature {
                        first: first as u16,
                        glyph: glyph as u16,
                        rest_start,
                        rest_len: rest_count as u16,
                    });
                }
            }
        }
    }

    fn context(&mut self, table: usize) -> Option<GlyphContext> {
        let mut at = table.checked_add(2)?;
        let mut parts: [Vec<GlyphSet>; 3] = [Vec::new(), Vec::new(), Vec::new()];
        for slot in &mut parts {
            let count = uint(self.file, at, 2)?;
            let offsets = self.words(at.checked_add(2)?, count);
            if offsets.len() != count {
                return None;
            }
            let mut sets = Vec::with_capacity(count);
            for offset in offsets {
                let set = match table.checked_add(offset) {
                    Some(cov_at) => self.covered_set(cov_at),
                    None => GlyphSet::default(),
                };
                sets.push(set);
            }
            *slot = sets;
            at = at.checked_add(2 + count * 2)?;
        }
        let count = uint(self.file, at, 2).unwrap_or(0) * 2;
        let changes_raw = self.words(at.checked_add(2)?, count);
        if changes_raw.len() != count {
            return None;
        }
        let mut changes = Vec::with_capacity(count / 2);
        for pair in changes_raw.chunks_exact(2) {
            let lookup_id = self.lookup_part(pair[1]);
            changes.push((pair[0], lookup_id));
        }
        let [before, matched, after] = parts;
        Some(GlyphContext { before, matched, after, changes })
    }

    fn covered(&mut self, start: usize) -> Vec<usize> {
        let format = uint(self.file, start, 2);
        if format != Some(2) {
            return if format == Some(1) {
                match start.checked_add(2) {
                    Some(at) => self.list(at),
                    None => Vec::new(),
                }
            } else {
                Vec::new()
            };
        }
        let range_count = start.checked_add(2).and_then(|at| uint(self.file, at, 2)).unwrap_or(0) * 3;
        let ranges = match start.checked_add(4) {
            Some(at) => self.words(at, range_count),
            None => Vec::new(),
        };
        let mut glyphs = Vec::new();
        for chunk in ranges.chunks_exact(3) {
            let (first, last) = (chunk[0], chunk[1]);
            if first <= last && self.budget > 0 {
                glyphs.extend(first..=last);
                self.budget = self.budget.saturating_sub((last - first + 1) as i64);
            }
        }
        glyphs
    }

    fn covered_set(&mut self, start: usize) -> GlyphSet {
        let format = uint(self.file, start, 2);
        if format != Some(2) {
            let list = if format == Some(1) {
                match start.checked_add(2) {
                    Some(at) => self.list(at),
                    None => Vec::new(),
                }
            } else {
                Vec::new()
            };
            return GlyphSet::from_ranges(list.into_iter().map(|g| (g as u16, g as u16)).collect());
        }
        let range_count = start.checked_add(2).and_then(|at| uint(self.file, at, 2)).unwrap_or(0) * 3;
        let ranges = match start.checked_add(4) {
            Some(at) => self.words(at, range_count),
            None => Vec::new(),
        };
        let mut out = Vec::with_capacity(ranges.len() / 3);
        for chunk in ranges.chunks_exact(3) {
            let (first, last) = (chunk[0], chunk[1]);
            if first <= last && self.budget > 0 {
                out.push((first as u16, last as u16));
                self.budget = self.budget.saturating_sub((last - first + 1) as i64);
            }
        }
        GlyphSet::from_ranges(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn glyph(id: u16, is_hidden: bool) -> ShapedGlyph {
        ShapedGlyph { glyph: id, is_hidden, adjustment: 0 }
    }

    #[test]
    fn ligature_and_context_matching_preserve_indices_and_empty_rest() {
        let empty_rest = GlyphLookup {
            ligatures: vec![Ligature { first: 1, glyph: 9, rest_start: 0, rest_len: 0 }],
            ..Default::default()
        };
        let mut glyphs = vec![glyph(1, false), glyph(2, false)];
        assert_eq!(empty_rest.apply(&[], &mut glyphs, 0), Some(1));
        assert_eq!(glyphs.iter().map(|g| g.glyph).collect::<Vec<_>>(), vec![9, 2]);

        let hidden_lig = GlyphLookup {
            ligatures: vec![Ligature { first: 1, glyph: 8, rest_start: 0, rest_len: 2 }],
            rest_pool: vec![2, 3],
            ..Default::default()
        };
        let mut miss = vec![glyph(1, false), glyph(7, true), glyph(2, false), glyph(4, false)];
        assert_eq!(hidden_lig.apply(&[], &mut miss, 0), None);
        assert_eq!(miss.len(), 4);
        let mut hit = vec![glyph(1, false), glyph(7, true), glyph(2, false), glyph(7, true), glyph(3, false), glyph(5, false)];
        assert_eq!(hidden_lig.apply(&[], &mut hit, 0), Some(1));
        assert_eq!(hit.iter().map(|g| g.glyph).collect::<Vec<_>>(), vec![8, 5]);

        let ctx_empty = GlyphContext {
            before: vec![GlyphSet::from_ranges(vec![(10, 10)])],
            matched: vec![GlyphSet::from_ranges(vec![(1, 1)]), GlyphSet::from_ranges(vec![(2, 2)])],
            after: vec![GlyphSet::from_ranges(vec![(20, 20)])],
            changes: Vec::new(),
        };
        let seq = vec![glyph(10, false), glyph(7, true), glyph(1, false), glyph(7, true), glyph(2, false), glyph(7, true), glyph(20, false)];
        assert_eq!(ctx_empty.apply(&[], &mut seq.clone(), 2), Some(5));
        assert_eq!(ctx_empty.apply(&[], &mut vec![glyph(99, false), glyph(1, false), glyph(2, false), glyph(20, false)], 1), None);
        assert_eq!(ctx_empty.apply(&[], &mut vec![glyph(10, false), glyph(1, false), glyph(2, false), glyph(99, false)], 1), None);

        let parts = vec![hidden_lig];
        let ctx_change = GlyphContext {
            before: vec![GlyphSet::from_ranges(vec![(10, 10)])],
            matched: vec![
                GlyphSet::from_ranges(vec![(1, 1)]),
                GlyphSet::from_ranges(vec![(2, 2)]),
                GlyphSet::from_ranges(vec![(3, 3)]),
                GlyphSet::from_ranges(vec![(4, 4)]),
            ],
            after: vec![GlyphSet::from_ranges(vec![(20, 20)])],
            changes: vec![(0, Some(0))],
        };
        let mut changed = vec![glyph(10, false), glyph(1, false), glyph(2, false), glyph(3, false), glyph(4, false), glyph(20, false)];
        assert_eq!(ctx_change.apply(&parts, &mut changed, 1), Some(3));
        assert_eq!(changed.iter().map(|g| g.glyph).collect::<Vec<_>>(), vec![10, 8, 4, 20]);
    }
}
