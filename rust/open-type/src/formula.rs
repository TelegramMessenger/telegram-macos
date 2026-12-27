use crate::characters::CharMap;
use path_raster::{STANDARD_NAMES, cff, uint};
use std::borrow::Cow;
use std::collections::BTreeMap;
use std::collections::hash_map::RandomState;
use std::hash::BuildHasher;
use std::ops::Range;

pub const MAXIMUM_FORMULA_FONT_BYTES: usize = 1 << 20;
pub const MAXIMUM_FORMULA_STEPS: usize = 1 << 20;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum FormulaOutlineElement {
    Move([f64; 2]),
    Line([f64; 2]),
    Curve([f64; 2], [f64; 2], [f64; 2]),
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    const MISSING: Self = Self { x: f64::INFINITY, y: f64::INFINITY, width: 0.0, height: 0.0 };

    #[inline(always)]
    fn is_missing(self) -> bool {
        self.x == f64::INFINITY || self.y == f64::INFINITY
    }

    #[inline(always)]
    fn offset(self, dx: f64, dy: f64) -> Self {
        Self { x: self.x + dx, y: self.y + dy, width: self.width, height: self.height }
    }

    #[inline(always)]
    fn combined_finite(self, other: Self) -> Self {
        if self.is_missing() {
            return other;
        }
        let x = fmin(self.x, other.x);
        let y = fmin(self.y, other.y);
        let max_x = fmax(self.x + self.width, other.x + other.width);
        let max_y = fmax(self.y + self.height, other.y + other.height);
        Self { x, y, width: max_x - x, height: max_y - y }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct GlyphMetrics {
    pub advance: f64,
    pub bounds: Rect,
}

#[derive(Clone, Copy, Debug)]
struct CffIndex {
    count: usize,
    off_size: u8,
    offsets_start: usize,
    data_base: usize,
}

impl CffIndex {
    fn parse(bytes: &[u8], start: usize) -> Option<(Self, usize)> {
        let count = uint(bytes, start, 2)?;
        if count == 0 {
            return Some((Self { count: 0, off_size: 1, offsets_start: 0, data_base: 0 }, start + 2));
        }
        let off_size = uint(bytes, start.checked_add(2)?, 1).filter(|size| (1..=4).contains(size))?;
        let offsets_start = start.checked_add(3)?;
        let table_bytes = count.checked_add(1)?.checked_mul(off_size)?;
        let data_base = start.checked_add(2)?.checked_add(table_bytes)?;
        if data_base >= bytes.len() {
            return None;
        }
        let raw = bytes.get(offsets_start..offsets_start.checked_add(table_bytes)?)?;
        let mut from = read_offset(raw, 0, off_size);
        for index in 1..=count {
            let to = read_offset(raw, index * off_size, off_size);
            if to < from || data_base.checked_add(to).is_none_or(|end| end > bytes.len()) {
                return None;
            }
            from = to;
        }
        let end = data_base.checked_add(from)?;
        Some((Self { count, off_size: off_size as u8, offsets_start, data_base }, end))
    }

    #[inline(always)]
    fn len(self) -> usize {
        self.count
    }

    #[inline(always)]
    fn get(self, bytes: &[u8], index: usize) -> Option<Range<usize>> {
        if index >= self.count {
            return None;
        }
        let size = usize::from(self.off_size);
        let at = self.offsets_start + index * size;
        let from = read_offset(bytes, at, size);
        let to = read_offset(bytes, at + size, size);
        Some(self.data_base + from..self.data_base + to)
    }
}

#[inline(always)]
fn read_offset(bytes: &[u8], at: usize, size: usize) -> usize {
    match size {
        1 => usize::from(bytes[at]),
        2 => usize::from(u16::from_be_bytes([bytes[at], bytes[at + 1]])),
        3 => (usize::from(bytes[at]) << 16) | (usize::from(bytes[at + 1]) << 8) | usize::from(bytes[at + 2]),
        _ => u32::from_be_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]) as usize,
    }
}

#[derive(Clone, Debug)]
pub struct FormulaFont<'a> {
    bytes: Cow<'a, [u8]>,
    units_per_em: usize,
    glyph_count: usize,
    metrics: usize,
    hmtx: usize,
    characters: CharMap,
    boxes: Vec<Rect>,
    name_ids: Vec<u32>,
    strings: CffIndex,
    lossy_strings: BTreeMap<usize, String>,
    name_table: Vec<u16>,
    name_hash: RandomState,
    charstrings: CffIndex,
    subroutines: CffIndex,
}

impl<'a> FormulaFont<'a> {
    pub fn from_limited_bytes(bytes: &'a [u8]) -> Option<Self> {
        if bytes.len() > MAXIMUM_FORMULA_FONT_BYTES {
            return None;
        }
        Self::new(bytes)
    }

    pub fn new(bytes: &'a [u8]) -> Option<Self> {
        Self::from_cow(Cow::Borrowed(bytes))
    }

    pub fn from_owned(bytes: Vec<u8>) -> Option<FormulaFont<'static>> {
        FormulaFont::from_cow(Cow::Owned(bytes))
    }

    fn from_cow(bytes: Cow<'a, [u8]>) -> Option<Self> {
        let raw: &[u8] = &bytes;
        let tables = read_tables(raw)?;
        let head = table_offset(&tables, b"head")?;
        let hhea = table_offset(&tables, b"hhea")?;
        let hmtx = table_offset(&tables, b"hmtx")?;
        let maxp = table_offset(&tables, b"maxp")?;
        let cmap = table_offset(&tables, b"cmap")?;
        let cff_start = table_offset(&tables, b"CFF ")?;
        let units_per_em = head.checked_add(18).and_then(|at| uint(raw, at, 2)).filter(|&u| u > 0)?;
        let count = maxp.checked_add(4).and_then(|at| uint(raw, at, 2)).filter(|&c| c > 0)?;
        let metrics = hhea.checked_add(34).and_then(|at| uint(raw, at, 2)).filter(|&m| m > 0)?;
        let characters = CharMap::parse_format12(raw, cmap, count)?;
        let ParsedCff { charstrings, subroutines, name_ids, strings, lossy_strings } =
            parse_cff(raw, cff_start, count)?;
        let last_metric = (count - 1).min(metrics - 1);
        let last_hmtx = hmtx.checked_add(last_metric.checked_mul(4)?)?;
        uint(raw, last_hmtx, 2)?;
        let mut steps = 0usize;
        let mut boxes = Vec::with_capacity(count);
        let mut stack = [0i32; 48];
        let mut pen = BoxPen { bounds: Rect::MISSING, x: 0, y: 0 };
        let bias = cff::bias(subroutines.len());
        let cs_size = usize::from(charstrings.off_size);
        let mut cs_from = read_offset(raw, charstrings.offsets_start, cs_size);
        for glyph in 0..count {
            let cs_to = read_offset(raw, charstrings.offsets_start + (glyph + 1) * cs_size, cs_size);
            let charstring = charstrings.data_base + cs_from..charstrings.data_base + cs_to;
            cs_from = cs_to;
            pen.bounds = Rect::MISSING;
            pen.x = 0;
            pen.y = 0;
            if !run_charstring(raw, subroutines, bias, charstring, &mut stack, &mut pen, &mut steps) {
                return None;
            }
            boxes.push(pen.bounds);
        }
        let table_len = (count.saturating_mul(2)).next_power_of_two().max(8);
        let mask = table_len - 1;
        let mut name_table = vec![0u16; table_len];
        let name_hash = RandomState::new();
        let mut is_known = vec![false; STANDARD_NAMES.len() + strings.len()];
        for glyph in 0..count {
            if std::mem::replace(&mut is_known[name_ids[glyph] as usize], true) {
                continue;
            }
            let name = resolve_name_bytes(raw, strings, &lossy_strings, name_ids[glyph]);
            let mut slot = name_hash.hash_one(name) as usize & mask;
            loop {
                let entry = name_table[slot];
                if entry == 0 {
                    name_table[slot] = (glyph + 1) as u16;
                    break;
                }
                if resolve_name_bytes(raw, strings, &lossy_strings, name_ids[usize::from(entry - 1)]) == name {
                    break;
                }
                slot = (slot + 1) & mask;
            }
        }
        Some(Self {
            bytes,
            units_per_em,
            glyph_count: count,
            metrics,
            hmtx,
            characters,
            boxes,
            name_ids,
            strings,
            lossy_strings,
            name_table,
            name_hash,
            charstrings,
            subroutines,
        })
    }

    pub fn units_per_em(&self) -> usize {
        self.units_per_em
    }

    pub fn glyph_count(&self) -> usize {
        self.glyph_count
    }

    pub fn glyph_named(&self, name: &str) -> u16 {
        let target = name.as_bytes();
        let mask = self.name_table.len() - 1;
        let mut slot = self.name_hash.hash_one(target) as usize & mask;
        loop {
            let entry = self.name_table[slot];
            if entry == 0 {
                return 0;
            }
            let glyph = entry - 1;
            if resolve_name_bytes(&self.bytes, self.strings, &self.lossy_strings, self.name_ids[usize::from(glyph)])
                == target
            {
                return glyph;
            }
            slot = (slot + 1) & mask;
        }
    }

    pub fn name(&self, glyph: u16) -> &str {
        let Some(&id) = self.name_ids.get(usize::from(glyph)) else { return "" };
        resolve_name(&self.bytes, self.strings, &self.lossy_strings, id)
    }

    pub fn glyph_index(&self, scalar: char) -> u16 {
        self.characters.get(u32::from(scalar)).unwrap_or(0)
    }

    pub fn glyph(&self, character: &str) -> u16 {
        let mut first = 0u16;
        let mut any = false;
        for scalar in character.chars() {
            let glyph = self.glyph_index(scalar);
            if glyph == 0 {
                return 0;
            }
            if !any {
                first = glyph;
                any = true;
            }
        }
        first
    }

    pub fn advance(&self, glyph: u16) -> Option<usize> {
        let index = usize::from(glyph);
        if index >= self.glyph_count {
            return None;
        }
        let slot = index.min(self.metrics - 1);
        uint(&self.bytes, self.hmtx + slot * 4, 2)
    }

    pub fn outline_into(&self, glyph: u16, steps: &mut usize, out: &mut Vec<FormulaOutlineElement>) -> bool {
        out.clear();
        let Some(charstring) = self.charstrings.get(&self.bytes, usize::from(glyph)) else { return false };
        let mut used = 0usize;
        let mut stack = [0i32; 48];
        let mut pen = ElementPen { elements: std::mem::take(out), x: 0, y: 0 };
        let bias = cff::bias(self.subroutines.len());
        let ok = run_charstring(&self.bytes, self.subroutines, bias, charstring, &mut stack, &mut pen, &mut used);
        *out = pen.elements;
        if !ok {
            out.clear();
            return false;
        }
        let Some(total) = steps.checked_add(used) else {
            out.clear();
            return false;
        };
        if total > MAXIMUM_FORMULA_STEPS {
            out.clear();
            return false;
        }
        *steps = total;
        if out.iter().all(|element| matches!(element, FormulaOutlineElement::Move(_))) {
            out.clear();
        }
        true
    }

    pub fn outline(&self, glyph: u16, steps: &mut usize) -> Option<Vec<FormulaOutlineElement>> {
        let mut out = Vec::with_capacity(24);
        self.outline_into(glyph, steps, &mut out).then_some(out)
    }

    pub fn metrics_of_glyph(&self, glyph: u16, size: f64) -> GlyphMetrics {
        if usize::from(glyph) < self.glyph_count {
            self.metrics_of_iter(std::iter::once(glyph), size)
        } else {
            self.metrics_of_iter(std::iter::empty(), size)
        }
    }

    pub fn metrics_of_text(&self, text: &str, size: f64) -> GlyphMetrics {
        self.metrics_of_iter(text.chars().map(|scalar| self.glyph_index(scalar)), size)
    }

    fn metrics_of_iter(&self, glyphs: impl IntoIterator<Item = u16>, size: f64) -> GlyphMetrics {
        let unit = size / self.units_per_em as f64;
        let mut advance: i64 = 0;
        let mut bounds = Rect::MISSING;
        for glyph in glyphs {
            let index = usize::from(glyph);
            let shifted = self.boxes[index].offset(advance as f64, 0.0);
            if !shifted.is_missing() {
                bounds = bounds.combined_finite(shifted);
            }
            let slot = index.min(self.metrics - 1);
            let step = uint(&self.bytes, self.hmtx + slot * 4, 2).unwrap_or(0) as i64;
            advance = advance.saturating_add(step);
        }
        let rect = if bounds.is_missing() {
            Rect::default()
        } else {
            Rect { x: bounds.x * unit, y: bounds.y * unit, width: bounds.width * unit, height: bounds.height * unit }
        };
        GlyphMetrics { advance: advance as f64 * unit, bounds: rect }
    }
}

#[inline(always)]
fn resolve_name_bytes<'a>(bytes: &'a [u8], strings: CffIndex, lossy: &'a BTreeMap<usize, String>, id: u32) -> &'a [u8] {
    let id = id as usize;
    if id < STANDARD_NAMES.len() {
        return STANDARD_NAMES[id].as_bytes();
    }
    let string_index = id - STANDARD_NAMES.len();
    if !lossy.is_empty()
        && let Some(owned) = lossy.get(&string_index)
    {
        return owned.as_bytes();
    }
    strings.get(bytes, string_index).and_then(|range| bytes.get(range)).unwrap_or_default()
}

#[inline(always)]
fn resolve_name<'a>(bytes: &'a [u8], strings: CffIndex, lossy: &'a BTreeMap<usize, String>, id: u32) -> &'a str {
    let id = id as usize;
    if id < STANDARD_NAMES.len() {
        return STANDARD_NAMES[id];
    }
    let string_index = id - STANDARD_NAMES.len();
    if !lossy.is_empty()
        && let Some(owned) = lossy.get(&string_index)
    {
        return owned.as_str();
    }
    strings
        .get(bytes, string_index)
        .and_then(|range| bytes.get(range))
        .and_then(|raw| std::str::from_utf8(raw).ok())
        .unwrap_or_default()
}

fn read_tables(bytes: &[u8]) -> Option<Vec<([u8; 4], usize)>> {
    let count = uint(bytes, 4, 2)?;
    let end = 12usize.checked_add(count.checked_mul(16)?)?;
    let records = bytes.get(12..end)?;
    let mut tables = Vec::with_capacity(count);
    for chunk in records.chunks_exact(16) {
        let tag = [chunk[0], chunk[1], chunk[2], chunk[3]];
        let offset = u32::from_be_bytes([chunk[8], chunk[9], chunk[10], chunk[11]]) as usize;
        tables.push((tag, offset));
    }
    Some(tables)
}

fn table_offset(tables: &[([u8; 4], usize)], tag: &[u8; 4]) -> Option<usize> {
    tables.iter().rev().find(|entry| &entry.0 == tag).map(|entry| entry.1)
}

fn cff_dictionary(bytes: &[u8], range: Range<usize>) -> Option<BTreeMap<usize, Vec<i32>>> {
    cff::dictionary(bytes, range, false, usize::MAX, |first, at| cff::integer(bytes, first, at, None))
}

struct ParsedCff {
    charstrings: CffIndex,
    subroutines: CffIndex,
    name_ids: Vec<u32>,
    strings: CffIndex,
    lossy_strings: BTreeMap<usize, String>,
}

fn parse_cff(bytes: &[u8], start: usize, glyphs: usize) -> Option<ParsedCff> {
    let header = uint(bytes, start.checked_add(2)?, 1)?;
    let (_, names_end) = CffIndex::parse(bytes, start.checked_add(header)?)?;
    let (tops, tops_end) = CffIndex::parse(bytes, names_end)?;
    let (strings, _) = CffIndex::parse(bytes, tops_end)?;
    let top = cff_dictionary(bytes, tops.get(bytes, 0)?)?;
    let charstrings_offset = *top.get(&17)?.last()?;
    let (charstrings, _) = CffIndex::parse(bytes, start.checked_add_signed(charstrings_offset as isize)?)?;
    if charstrings.len() != glyphs {
        return None;
    }
    let charset_offset = *top.get(&15)?.last()?;
    let charset_start = start.checked_add_signed(charset_offset as isize)?;
    if uint(bytes, charset_start, 1) != Some(2) {
        return None;
    }
    let name_ids = cff::charset(bytes, charset_start, glyphs);
    let total_names = STANDARD_NAMES.len() + strings.len();
    if name_ids.len() != glyphs || name_ids.iter().any(|&id| id as usize >= total_names) {
        return None;
    }
    let mut lossy_strings = BTreeMap::new();
    if strings.len() > 0 {
        let size = usize::from(strings.off_size);
        let mut from = read_offset(bytes, strings.offsets_start, size);
        for index in 0..strings.len() {
            let to = read_offset(bytes, strings.offsets_start + (index + 1) * size, size);
            let raw = &bytes[strings.data_base + from..strings.data_base + to];
            from = to;
            if !raw.is_ascii() && std::str::from_utf8(raw).is_err() {
                lossy_strings.insert(index, String::from_utf8_lossy(raw).into_owned());
            }
        }
    }
    let area = top.get(&18)?;
    if area.len() != 2 || area[0] < 0 || area[1] < 0 {
        return None;
    }
    let private_size = area[0] as usize;
    let private_start = start.checked_add(area[1] as usize)?;
    let private_end = private_start.checked_add(private_size)?;
    if private_end > bytes.len() {
        return None;
    }
    let local = cff_dictionary(bytes, private_start..private_end)?;
    let subrs_offset = *local.get(&19)?.last()?;
    let (subroutines, _) = CffIndex::parse(bytes, private_start.checked_add_signed(subrs_offset as isize)?)?;
    Some(ParsedCff { charstrings, subroutines, name_ids, strings, lossy_strings })
}

trait CharStringPen {
    fn move_to(&mut self, dx: i64, dy: i64);
    fn line_to(&mut self, dx: i64, dy: i64);
    fn curve_to(&mut self, dx1: i64, dy1: i64, dx2: i64, dy2: i64, dx3: i64, dy3: i64);
}

#[inline(always)]
fn draw_command<P: CharStringPen>(pen: &mut P, command: u8, values: &[i32]) -> bool {
    let count = values.len();
    match command {
        4 if count >= 1 => pen.move_to(0, i64::from(values[count - 1])),
        21 if count >= 2 => pen.move_to(i64::from(values[count - 2]), i64::from(values[count - 1])),
        22 if count >= 1 => pen.move_to(i64::from(values[count - 1]), 0),
        5 if count.is_multiple_of(2) => cff::lines(5, values, |[dx, dy]| pen.line_to(i64::from(dx), i64::from(dy))),
        6 | 7 => cff::lines(command, values, |[dx, dy]| pen.line_to(i64::from(dx), i64::from(dy))),
        8 if count.is_multiple_of(6) => {
            for chunk in values.chunks_exact(6) {
                pen.curve_to(
                    i64::from(chunk[0]),
                    i64::from(chunk[1]),
                    i64::from(chunk[2]),
                    i64::from(chunk[3]),
                    i64::from(chunk[4]),
                    i64::from(chunk[5]),
                );
            }
        }
        30 | 31 if count % 4 < 2 => {
            cff::alternating_curves(command, values, |[dx1, dy1, dx2, dy2, dx3, dy3]| {
                pen.curve_to(
                    i64::from(dx1),
                    i64::from(dy1),
                    i64::from(dx2),
                    i64::from(dy2),
                    i64::from(dx3),
                    i64::from(dy3),
                );
            });
        }
        _ => return false,
    }
    true
}

fn run_charstring<P: CharStringPen>(
    bytes: &[u8],
    subroutines: CffIndex,
    bias: i32,
    range: Range<usize>,
    stack: &mut [i32; 48],
    pen: &mut P,
    steps: &mut usize,
) -> bool {
    let mut frames = [(0usize, 0usize); 10];
    let mut depth = 0usize;
    let mut at = range.start;
    let mut end = range.end.min(bytes.len());
    let mut code = &bytes[..end];
    let mut local_steps = *steps;
    let mut sp = 0usize;
    while at < end {
        if local_steps >= MAXIMUM_FORMULA_STEPS {
            *steps = local_steps;
            return false;
        }
        local_steps += 1;
        let command = code[at];
        at += 1;
        if command >= 32 {
            if sp >= 48 {
                *steps = local_steps;
                return false;
            }
            if command <= 246 {
                stack[sp] = i32::from(command) - 139;
                sp += 1;
                continue;
            }
            if command <= 254 {
                let Some(&next) = bytes.get(at) else {
                    *steps = local_steps;
                    return false;
                };
                at += 1;
                stack[sp] = if command <= 250 {
                    ((i32::from(command) - 247) << 8) + i32::from(next) + 108
                } else {
                    ((251 - i32::from(command)) << 8) - i32::from(next) - 108
                };
                sp += 1;
                continue;
            }
            *steps = local_steps;
            return false;
        }
        match command {
            28 => {
                if sp >= 48 {
                    *steps = local_steps;
                    return false;
                }
                let Some(pair) = at.checked_add(2).and_then(|stop| bytes.get(at..stop)) else {
                    *steps = local_steps;
                    return false;
                };
                at += 2;
                stack[sp] = i32::from(i16::from_be_bytes([pair[0], pair[1]]));
                sp += 1;
            }
            10 => {
                if sp == 0 || depth >= 10 {
                    *steps = local_steps;
                    return false;
                }
                sp -= 1;
                let number = stack[sp];
                let Some(index) = number.checked_add(bias).and_then(|v| usize::try_from(v).ok()) else {
                    *steps = local_steps;
                    return false;
                };
                let Some(subroutine) = subroutines.get(bytes, index) else {
                    *steps = local_steps;
                    return false;
                };
                frames[depth] = (at, end);
                depth += 1;
                at = subroutine.start;
                end = subroutine.end.min(bytes.len());
                code = &bytes[..end];
            }
            11 | 14 => {
                if depth == 0 {
                    *steps = local_steps;
                    return true;
                }
                depth -= 1;
                (at, end) = frames[depth];
                code = &bytes[..end];
            }
            _ => {
                let count = sp;
                sp = 0;
                if !draw_command(pen, command, &stack[..count]) {
                    *steps = local_steps;
                    return false;
                }
            }
        }
    }
    *steps = local_steps;
    false
}

struct BoxPen {
    bounds: Rect,
    x: i64,
    y: i64,
}

impl CharStringPen for BoxPen {
    #[inline(always)]
    fn move_to(&mut self, dx: i64, dy: i64) {
        self.x += dx;
        self.y += dy;
    }

    #[inline(always)]
    fn line_to(&mut self, dx: i64, dy: i64) {
        let rect = Rect {
            x: self.x as f64 + dx.min(0) as f64,
            y: self.y as f64 + dy.min(0) as f64,
            width: dx.abs() as f64,
            height: dy.abs() as f64,
        };
        self.bounds = self.bounds.combined_finite(rect);
        self.x += dx;
        self.y += dy;
    }

    #[inline(always)]
    fn curve_to(&mut self, dx1: i64, dy1: i64, dx2: i64, dy2: i64, dx3: i64, dy3: i64) {
        let (low_x, high_x) = span(self.x, dx1, dx2, dx3);
        let (low_y, high_y) = span(self.y, dy1, dy2, dy3);
        self.bounds =
            self.bounds.combined_finite(Rect { x: low_x, y: low_y, width: high_x - low_x, height: high_y - low_y });
        self.x += dx1 + dx2 + dx3;
        self.y += dy1 + dy2 + dy3;
    }
}

struct ElementPen {
    elements: Vec<FormulaOutlineElement>,
    x: i64,
    y: i64,
}

impl CharStringPen for ElementPen {
    #[inline(always)]
    fn move_to(&mut self, dx: i64, dy: i64) {
        self.x += dx;
        self.y += dy;
        self.elements.push(FormulaOutlineElement::Move([self.x as f64, self.y as f64]));
    }

    #[inline(always)]
    fn line_to(&mut self, dx: i64, dy: i64) {
        self.x += dx;
        self.y += dy;
        self.elements.push(FormulaOutlineElement::Line([self.x as f64, self.y as f64]));
    }

    #[inline(always)]
    fn curve_to(&mut self, dx1: i64, dy1: i64, dx2: i64, dy2: i64, dx3: i64, dy3: i64) {
        let x1 = self.x + dx1;
        let y1 = self.y + dy1;
        let x2 = x1 + dx2;
        let y2 = y1 + dy2;
        let x3 = x2 + dx3;
        let y3 = y2 + dy3;
        self.elements.push(FormulaOutlineElement::Curve(
            [x1 as f64, y1 as f64],
            [x2 as f64, y2 as f64],
            [x3 as f64, y3 as f64],
        ));
        self.x = x3;
        self.y = y3;
    }
}

#[inline(always)]
fn span(start: i64, first: i64, second: i64, third: i64) -> (f64, f64) {
    let total = first + second + third;
    if (first >= 0 && second >= 0 && third >= 0) || (first <= 0 && second <= 0 && third <= 0) {
        let s = start as f64;
        return if total >= 0 { (s, (start + total) as f64) } else { ((start + total) as f64, s) };
    }
    let a = (first - 2 * second + third) as f64;
    let b = (first - second) as f64;
    let c = first as f64;
    let end = total as f64;
    let mut low = fmin(0.0, end);
    let mut high = fmax(0.0, end);
    let mut turn = |t: f64| {
        if t > 0.0 && t < 1.0 {
            let offset = t * (3.0 * c + t * (a * t - 3.0 * b));
            low = fmin(low, offset);
            high = fmax(high, offset);
        }
    };
    if a == 0.0 {
        turn(c / (2.0 * b));
    } else {
        let disc = b * b - a * c;
        if disc >= 0.0 {
            let root = disc.sqrt();
            turn((b + root) / a);
            turn((b - root) / a);
        }
    }
    (start as f64 + low, start as f64 + high)
}

#[inline(always)]
fn fmin(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

#[inline(always)]
fn fmax(a: f64, b: f64) -> f64 {
    if b > a { b } else { a }
}
