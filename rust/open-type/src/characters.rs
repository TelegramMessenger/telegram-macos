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
            for character in first..=last {
                let index = if offset == 0 {
                    character
                } else {
                    slot.checked_add(offset)
                        .and_then(|base| base.checked_add((character - first) * 2))
                        .and_then(|pos| uint(file, pos, 2))
                        .unwrap_or(0)
                };
                let glyph = (index + delta) & 0xFFFF;
                if index > 0 && glyph > 0 && glyph < glyphs {
                    let ch = character as u32;
                    let g = glyph as u16;
                    if let Some(prev) = runs.last_mut()
                        && prev.last + 1 == ch
                        && u32::from(prev.glyph) + (prev.last - prev.first) + 1 == u32::from(g)
                    {
                        prev.last = ch;
                    } else {
                        runs.push(CharRun { first: ch, last: ch, glyph: g });
                    }
                    count += 1;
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
