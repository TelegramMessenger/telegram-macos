use path_raster::uint;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct CharRun {
    first: u32,
    last: u32,
    glyph: u16,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CharMap {
    runs: Vec<CharRun>,
    count: usize,
}

impl CharMap {
    pub fn parse_format12(file: &[u8], start: usize, glyphs: usize) -> Option<Self> {
        let tables = uint(file, start.checked_add(2)?, 2)?;
        let table = (0..tables)
            .filter_map(|index| uint(file, start.checked_add(8 + index * 8)?, 4))
            .find(|&offset| start.checked_add(offset).and_then(|at| uint(file, at, 2)) == Some(12))?;
        let subtable = start.checked_add(table)?;
        let groups = uint(file, subtable.checked_add(12)?, 4)?;
        let mut runs = Vec::with_capacity(groups.min(file.len() / 12));
        let mut next: u64 = 0;
        let mut count = 0usize;
        let glyphs_limit = glyphs as u64;
        for group in 0..groups {
            let at = subtable.checked_add(16)?.checked_add(group.checked_mul(12)?)?;
            let first = uint(file, at, 4)? as u64;
            let last = uint(file, at + 4, 4)? as u64;
            let glyph = uint(file, at + 8, 4)? as u64;
            if next > first || first > last || last > 0x10_FFFF || glyph + (last - first) >= glyphs_limit {
                return None;
            }
            let span = (last - first + 1) as usize;
            runs.push(CharRun { first: first as u32, last: last as u32, glyph: glyph as u16 });
            count += span;
            next = last + 1;
        }
        Some(Self { runs, count })
    }

    pub fn parse_format4(file: &[u8], glyphs: usize) -> Option<Self> {
        let tables = uint(file, 2, 2)?;
        let table = (0..tables)
            .filter(|&index| uint(file, 4 + index * 8, 4) != Some(0x3_0000))
            .filter_map(|index| uint(file, 8 + index * 8, 4))
            .find(|&offset| uint(file, offset, 2) == Some(4))?;
        let size = uint(file, table.checked_add(6)?, 2)?;
        let mut runs: Vec<CharRun> = Vec::new();
        let mut next = 0usize;
        let mut count = 0usize;
        let end_start = table.checked_add(14)?;
        for step in (0..size).step_by(2) {
            let at = end_start.checked_add(step)?;
            let slot = at.checked_add(2)?.checked_add(size.checked_mul(3)?)?;
            let last = uint(file, at, 2)?;
            let first = uint(file, at.checked_add(2)?.checked_add(size)?, 2)?;
            let delta = uint(file, at.checked_add(2)?.checked_add(size.checked_mul(2)?)?, 2)?;
            let offset = uint(file, slot, 2)?;
            if next > first || first > last {
                return None;
            }
            // Adds `length` characters from `character`, whose glyphs count up from `glyph`.
            let mut add = |character: usize, glyph: usize, length: usize| {
                let (ch, g) = (character as u32, glyph as u16);
                let end = (character + length - 1) as u32;
                if let Some(prev) = runs.last_mut()
                    && prev.last + 1 == ch
                    && u32::from(prev.glyph) + (prev.last - prev.first) + 1 == u32::from(g)
                {
                    prev.last = end;
                } else {
                    runs.push(CharRun { first: ch, last: end, glyph: g });
                }
                count += length;
            };
            if offset == 0 {
                // The glyph index is the character itself, and character 0 never has one. The glyphs
                // count up with the characters until they wrap past 0xFFFF.
                let mut character = first.max(1);
                while character <= last {
                    let glyph = (character + delta) & 0xFFFF;
                    let stop = last.min(character + (0xFFFF - glyph));
                    let (low, high) = (glyph.max(1), (glyph + (stop - character)).min(glyphs.wrapping_sub(1)));
                    if glyphs != 0 && low <= high {
                        add(character + (low - glyph), low, high - low + 1);
                    }
                    character = stop + 1;
                }
            } else {
                // Indexes past the end of the file count as 0, which has no glyph.
                let indexes = slot.checked_add(offset).and_then(|base| file.get(base..)).unwrap_or_default();
                for (character, pair) in (first..=last).zip(indexes.as_chunks::<2>().0) {
                    let index = usize::from(u16::from_be_bytes(*pair));
                    let glyph = (index + delta) & 0xFFFF;
                    if index > 0 && glyph > 0 && glyph < glyphs {
                        add(character, glyph, 1);
                    }
                }
            }
            next = last + 1;
        }
        Some(Self { runs, count })
    }

    pub fn get(&self, scalar: u32) -> Option<u16> {
        let index = self.runs.partition_point(|run| run.last < scalar);
        let run = self.runs.get(index)?;
        if scalar >= run.first { Some(run.glyph + (scalar - run.first) as u16) } else { None }
    }

    pub fn len(&self) -> usize {
        self.count
    }

    pub fn is_empty(&self) -> bool {
        self.count == 0
    }

    pub fn iter(&self) -> impl Iterator<Item = (u32, u16)> + '_ {
        self.runs.iter().flat_map(|run| (run.first..=run.last).map(|ch| (ch, run.glyph + (ch - run.first) as u16)))
    }
}

#[cfg(test)]
mod tests {
    use super::CharMap;

    fn table(segments: &[(u16, u16, u16, Option<&[u16]>)]) -> Vec<u8> {
        let count = segments.len();
        let (mut ends, mut starts, mut deltas, mut offsets, mut array) = (vec![], vec![], vec![], vec![], vec![]);
        for (at, &(first, last, delta, glyphs)) in segments.iter().enumerate() {
            ends.push(last);
            starts.push(first);
            deltas.push(delta);
            offsets.push(glyphs.map_or(0, |glyphs| {
                let offset = ((count - at) * 2 + array.len() * 2) as u16;
                array.extend_from_slice(glyphs);
                offset
            }));
        }
        let mut words = vec![4, 0, 0, (count * 2) as u16, 0, 0, 0];
        words.extend(ends);
        words.push(0);
        words.extend(starts);
        words.extend(deltas);
        words.extend(offsets);
        words.extend(array);
        let mut file = vec![0, 0, 0, 1, 0, 3, 0, 1, 0, 0, 0, 12];
        file.extend(words.iter().flat_map(|word| word.to_be_bytes()));
        file
    }

    fn expected(segments: &[(u16, u16, u16, Option<&[u16]>)], glyphs: usize) -> Vec<(u32, u16)> {
        let mut found = Vec::new();
        for &(first, last, delta, array) in segments {
            for character in first..=last {
                let index = match array {
                    None => character,
                    Some(array) => array.get(usize::from(character - first)).copied().unwrap_or(0),
                };
                let glyph = index.wrapping_add(delta);
                if index > 0 && glyph > 0 && usize::from(glyph) < glyphs {
                    found.push((u32::from(character), glyph));
                }
            }
        }
        found
    }

    #[test]
    fn format4_runs_match_the_glyph_of_every_character() {
        let array = [0, 7, 8, 9, 40, 41, 0, 3];
        for delta in (0..=0xFFFFu32).step_by(251).chain(0xFFF0..=0xFFFF).chain(0..16) {
            let delta = delta as u16;
            for limit in [0, 1, 2, 30, 200, 70000] {
                let segments = [
                    (0, 20, delta, None),
                    (30, 90, delta, None),
                    (100, 107, delta, Some(&array[..])),
                    (108, 110, 0, Some(&array[..2])),
                    (0xFFF0, 0xFFFF, delta, None),
                ];
                let map = CharMap::parse_format4(&table(&segments), limit).unwrap();
                let expected = expected(&segments, limit);
                assert_eq!(map.iter().collect::<Vec<_>>(), expected, "delta {delta}, glyphs {limit}");
                assert_eq!(map.len(), expected.len());
            }
        }
    }
}
