use crate::{
    Bytes,
    budget::{Budget, Hold},
    names::{GLYPHS, MAC, WINDOWS},
};
use path_raster::{CharacterMap, Contours, Outlines, uint};
use std::{
    borrow::Cow,
    cell::OnceCell,
    collections::{HashMap, hash_map::Entry},
    rc::Rc,
};
use telegram_characters::{cluster_end, is_number};

struct Directory<'b, 'a> {
    file: &'b Bytes<'a>,
    entries: &'b [u8],
    embedded: bool,
}

impl<'b, 'a> Directory<'b, 'a> {
    fn embedded(file: &'b Bytes<'a>) -> Option<Self> {
        let at = if file.starts_with(b"ttcf") { uint(file, 12, 4).unwrap_or(0) } else { 0 };
        let face = file.get(at..)?;
        let count = uint(face, 4, 2).filter(|n| (1..256).contains(n))?;
        let entries = face.get(12..face.len().min(12 + 16 * count))?;
        Some(Self { file, entries, embedded: true })
    }

    fn replacement(file: &'b Bytes<'a>) -> Option<Self> {
        let face = |at| {
            let bytes = file.get(at..)?;
            let count = uint(bytes, 4, 2).filter(|&n| n <= 256)?;
            let entries = bytes.get(12..12 + 16 * count)?;
            Some(Self { file, entries, embedded: false })
        };
        if !file.starts_with(b"ttcf") {
            return face(0);
        }
        let count = uint(file, 8, 4).filter(|&n| n <= 64)?;
        let offsets = file.get(12..12 + 4 * count)?;
        offsets.as_chunks::<4>().0.iter().find_map(|entry| face(u32::from_be_bytes(*entry) as usize))
    }

    fn table(&self, tag: &[u8; 4]) -> Option<Bytes<'a>> {
        for entry in self.entries.as_chunks::<16>().0.iter().rev().filter(|entry| entry.starts_with(tag)) {
            let start = uint(entry, 8, 4)?;
            let size = uint(entry, 12, 4)?;
            if self.embedded && start > self.file.len() {
                continue;
            }
            let end = start.saturating_add(size);
            if start > self.file.len()
                || !self.embedded && tag != b"glyf" && (!(1..=1 << 22).contains(&size) || end > self.file.len())
            {
                return None;
            }
            return Some(self.file.shared_slice(start..end.min(self.file.len())));
        }
        None
    }

    fn word(&self, tag: &[u8; 4], at: usize) -> Option<usize> {
        uint(&self.table(tag)?, at, 2)
    }
}

enum Map<'a> {
    Borrowed(CharacterMap<'a>),
    Shared { bytes: Bytes<'a>, segments: usize },
}

impl<'a> Map<'a> {
    fn new(bytes: Bytes<'a>) -> Self {
        if let Some(data) = bytes.borrowed() {
            Self::Borrowed(CharacterMap::new(data))
        } else {
            let segments = CharacterMap::new(&bytes).segments();
            Self::Shared { bytes, segments }
        }
    }

    fn segments(&self) -> usize {
        match self {
            Self::Borrowed(map) => map.segments(),
            Self::Shared { segments, .. } => *segments,
        }
    }

    fn glyph(&self, code: usize) -> Option<usize> {
        match self {
            Self::Borrowed(map) => map.glyph(code),
            Self::Shared { segments, .. } if code > 0xffff && *segments != 0 => None,
            Self::Shared { bytes, .. } => CharacterMap::new(bytes).glyph(code),
        }
    }

    fn lookup(&self, code: usize, budget: &mut Budget<'_>) -> Option<usize> {
        if code <= 0xffff && self.segments() != 0 && !budget.charge(self.segments(), 4) {
            return None;
        }
        self.glyph(code)
    }
}

fn subtables<'a>(cmap: &Bytes<'a>, limit: usize) -> impl Iterator<Item = (usize, Bytes<'a>)> {
    let count = uint(cmap, 2, 2).unwrap_or(0).min(limit);
    cmap.get(4..).unwrap_or_default().as_chunks::<8>().0.iter().take(count).filter_map(|entry| {
        let kind = uint(entry, 0, 4)?;
        let start = uint(entry, 4, 4).filter(|&start| start <= cmap.len())?;
        Some((kind, cmap.shared_slice(start..cmap.len())))
    })
}

struct Shapes<'a> {
    locations: Bytes<'a>,
    glyf: Bytes<'a>,
    long: bool,
    count: usize,
    units: f64,
}

impl Shapes<'_> {
    fn draw(&self, glyph: usize, room: &mut i64, embedded: bool) -> Contours {
        let outlines = Outlines {
            locations: &self.locations,
            has_long_locations: self.long,
            glyphs: self.count,
            units_per_em: self.units,
            size: embedded.then_some(self.glyf.len()),
        };
        let mut contours = Contours::new();
        if embedded {
            outlines.outline_in_any_order(glyph, room, &mut contours, |start, size| {
                self.glyf.get(start..start.checked_add(size)?.min(self.glyf.len()))
            });
        } else if !outlines
            .outline(glyph, room, &mut contours, |start, size| self.glyf.get(start..start.checked_add(size)?))
        {
            return Contours::new();
        }
        contours
    }
}

struct Names {
    indices: HashMap<Box<str>, usize>,
    _hold: Hold,
}

impl Names {
    fn read(post: &[u8], budget: &mut Budget<'_>) -> Option<Self> {
        if uint(post, 0, 4)? != 0x20000 {
            return None;
        }
        let count = uint(post, 32, 2)?;
        if !budget.charge(count + 1, 256) {
            return None;
        }
        let hold = budget.hold(count * 96)?;
        let mut at = 34 + 2 * count;
        let mut words = Vec::new();
        let mut indices = HashMap::new();
        for (glyph, entry) in post[34..].as_chunks::<2>().0.iter().take(count).enumerate() {
            let id = usize::from(u16::from_be_bytes(*entry));
            let name = if id < 258 {
                Cow::Borrowed(GLYPHS.mac_order.get(id).copied().unwrap_or_default())
            } else {
                let index = id - 258;
                while words.len() <= index {
                    let Some(&size) = post.get(at) else { break };
                    at += 1;
                    let end = (at + size as usize).min(post.len());
                    words.push(&post[at..end]);
                    at = end;
                }
                String::from_utf8_lossy(words.get(index).copied().unwrap_or_default())
            };
            if !indices.contains_key(name.as_ref()) {
                indices.insert(name.into_owned().into_boxed_str(), glyph);
            }
        }
        Some(Self { indices, _hold: hold })
    }
}

pub(super) struct TrueType<'a> {
    shapes: Option<Shapes<'a>>,
    compact: Option<Bytes<'a>>,
    maps: Vec<(usize, Map<'a>)>,
    units: f64,
    metrics: usize,
    advances: Option<Bytes<'a>>,
    post: Option<Bytes<'a>>,
    names: Option<Names>,
    cmap: Option<Bytes<'a>>,
    reverse: OnceCell<HashMap<usize, String>>,
}

impl<'a> TrueType<'a> {
    pub(super) fn new(file: Bytes<'a>, budget: &mut Budget<'_>) -> Option<Self> {
        let face = Directory::embedded(&file)?;
        let units = face.word(b"head", 18).unwrap_or(1000).max(16) as f64;
        let long = face.word(b"head", 50).is_some_and(|format| format != 0);
        let shapes = face.table(b"loca").zip(face.table(b"glyf")).map(|(locations, glyf)| {
            let count = face.word(b"maxp", 4).unwrap_or(locations.len() / if long { 4 } else { 2 });
            Shapes { locations, glyf, long, count, units }
        });
        let compact = face.table(b"CFF ");
        if shapes.is_none() && compact.is_none() {
            return None;
        }
        let mut maps = Vec::new();
        let cmap = face.table(b"cmap");
        if let Some(cmap) = &cmap {
            for (kind, part) in subtables(cmap, 64) {
                let map = Map::new(part);
                budget.charge(map.segments(), 4);
                maps.push((kind, map));
            }
        }
        Some(Self {
            shapes,
            compact,
            maps,
            units,
            metrics: face.word(b"hhea", 34).unwrap_or(0),
            advances: face.table(b"hmtx"),
            post: face.table(b"post"),
            names: None,
            cmap,
            reverse: OnceCell::new(),
        })
    }

    pub(super) fn compact(&self) -> Option<Bytes<'a>> {
        self.compact.clone()
    }

    pub(super) fn count(&self) -> usize {
        self.shapes.as_ref().map_or(0, |s| s.count)
    }

    fn map(&self, id: usize) -> Option<&Map<'a>> {
        self.maps.iter().find(|(kind, _)| *kind == id).map(|(_, map)| map)
    }

    pub(super) fn unicode(&self, code: usize, budget: &mut Budget<'_>) -> Option<usize> {
        let map = self
            .map(0x3000a)
            .or_else(|| self.map(0x30001))
            .or_else(|| self.maps.iter().find(|(kind, _)| *kind < 0x10000).map(|(_, map)| map))?;
        map.lookup(code, budget)
    }

    /// The text a glyph is drawn for, read backwards from the Unicode character map of the font and then from
    /// the glyph names of its `post` table. Used when the PDF gives no `ToUnicode` for glyph numbers.
    pub(super) fn text_of(&self, glyph: usize, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        self.reverse.get_or_init(|| self.invert(budget)).get(&glyph).map(|text| Rc::from(text.as_str()))
    }

    fn invert(&self, budget: &mut Budget<'_>) -> HashMap<usize, String> {
        let mut found: HashMap<usize, String> = HashMap::new();
        let mut place = |glyph: usize, ch: char| {
            if glyph != 0 && !ch.is_control() && !(0xe000..=0xf8ff).contains(&u32::from(ch)) {
                match found.entry(glyph) {
                    Entry::Vacant(slot) => {
                        slot.insert(ch.to_string());
                    }
                    Entry::Occupied(mut slot) => {
                        if slot.get().chars().next() > Some(ch) {
                            slot.get_mut().clear();
                            slot.get_mut().push(ch);
                        }
                    }
                }
            }
        };
        let parts: Vec<_> = self.cmap.iter().flat_map(|cmap| subtables(cmap, 64)).collect();
        let chosen = [0x3000a, 0x30001]
            .iter()
            .find_map(|&id| parts.iter().find(|(kind, _)| *kind == id))
            .or_else(|| parts.iter().find(|(kind, _)| *kind < 0x10000));
        if let Some((_, part)) = chosen {
            let word = |at: usize| uint(part, at, 2);
            let long = |at: usize| uint(part, at, 4);
            match word(0) {
                Some(4) => {
                    let size = word(6).unwrap_or(0);
                    let count = size / 2;
                    let even = size % 2 == 0;
                    let mut map = None;
                    let mut max_end: Option<usize> = None;
                    for segment in 0..count {
                        let (Some(raw_last), Some(first)) =
                            (word(14 + segment * 2), word(16 + count * 2 + segment * 2))
                        else {
                            break;
                        };
                        let direct = even && max_end.is_none_or(|prev| first > prev);
                        max_end = Some(max_end.map_or(raw_last, |prev| prev.max(raw_last)));
                        let last = raw_last.min(0xfffe);
                        if first > last || !budget.charge(last - first + 1, 4) {
                            continue;
                        }
                        if direct {
                            let at = 16 + size + segment * 2;
                            if let (Some(delta), Some(offset)) = (word(at + size), word(at + size * 2)) {
                                if offset == 0 || offset == 0xFFFF {
                                    for code in first..=last {
                                        let glyph = (code + delta) & 0xFFFF;
                                        if glyph != 0
                                            && let Some(ch) = char::from_u32(code as u32)
                                        {
                                            place(glyph, ch);
                                        }
                                    }
                                } else {
                                    let table = at + size * 2 + offset;
                                    if let Some(bytes) = part.get(table..) {
                                        let n = last - first + 1;
                                        for (step, &pair) in bytes.as_chunks::<2>().0.iter().take(n).enumerate() {
                                            let raw = usize::from(u16::from_be_bytes(pair));
                                            if raw != 0 {
                                                let glyph = (raw + delta) & 0xFFFF;
                                                if glyph != 0
                                                    && let Some(ch) = char::from_u32((first + step) as u32)
                                                {
                                                    place(glyph, ch);
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            let map = map.get_or_insert_with(|| CharacterMap::new(part));
                            for code in first..=last {
                                if let (Some(glyph), Some(ch)) = (map.glyph(code), char::from_u32(code as u32)) {
                                    place(glyph, ch);
                                }
                            }
                        }
                    }
                }
                Some(12) => {
                    for group in 0..long(12).unwrap_or(0).min(part.len() / 12) {
                        let at = 16 + group * 12;
                        let (Some(first), Some(last), Some(start)) = (long(at), long(at + 4), long(at + 8)) else {
                            break;
                        };
                        let last = last.min(0x10ffff);
                        if first > last || !budget.charge(last - first + 1, 4) {
                            continue;
                        }
                        for code in first..=last {
                            if let Some(ch) = char::from_u32(code as u32) {
                                place(start + code - first, ch);
                            }
                        }
                    }
                }
                _ => {}
            }
        }
        let read;
        let names = match (&self.names, &self.post) {
            (Some(names), _) => Some(names),
            (None, Some(post)) => {
                read = Names::read(post, budget);
                read.as_ref()
            }
            _ => None,
        };
        if let Some(names) = names {
            for (name, &glyph) in &names.indices {
                if !found.contains_key(&glyph)
                    && let Some(text) = GLYPHS.text(name)
                {
                    found.insert(glyph, text);
                }
            }
        }
        found
    }

    fn named(&mut self, name: &str, budget: &mut Budget<'_>) -> Option<usize> {
        if let Some(post) = self.post.take() {
            self.names = Names::read(&post, budget);
        }
        if let Some(&glyph) = self.names.as_ref().and_then(|names| names.indices.get(name)) {
            return Some(glyph);
        }
        let mut digits = name;
        while digits.starts_with(|c| !is_number(c)) {
            digits = &digits[cluster_end(digits, 0)..];
        }
        if let Ok(glyph) = digits.parse::<i64>() {
            return usize::try_from(glyph).ok();
        }
        if self.maps.is_empty() {
            return GLYPHS.mac_order.iter().position(|&word| word == name);
        }
        None
    }

    pub(super) fn glyph(
        &mut self,
        code: usize,
        name: Option<&str>,
        has_names: bool,
        symbolic: bool,
        budget: &mut Budget<'_>,
    ) -> Option<usize> {
        if let Some(name) = name
            && (has_names || !symbolic)
            && !(symbolic && self.map(0x30000).is_some())
        {
            if let Some(scalar) = GLYPHS.scalar(name) {
                if let Some(glyph) = self.unicode(scalar as usize, budget) {
                    return Some(glyph);
                }
                if let Some(mac) = self.map(0x10000)
                    && let Some(index) = MAC.iter().position(|&c| c == Some(scalar))
                    && let Some(glyph) = mac.lookup(index, budget)
                {
                    return Some(glyph);
                }
            }
            if let Some(glyph) = self.named(name, budget) {
                return Some(glyph);
            }
        }
        if let Some(symbols) = self.map(0x30000) {
            for base in [0, 0xf000, 0xf100, 0xf200] {
                if let Some(glyph) = symbols.lookup(code.checked_add(base)?, budget) {
                    return Some(glyph);
                }
            }
        }
        if let Some(glyph) = self.map(0x10000).and_then(|map| map.lookup(code, budget)) {
            return Some(glyph);
        }
        if let Some(&Some(scalar)) = WINDOWS.get(code)
            && let Some(glyph) = self.unicode(scalar as usize, budget)
        {
            return Some(glyph);
        }
        match self.maps.first() {
            Some((_, map)) => Some(map.lookup(code, budget).unwrap_or(0)),
            None => Some(code),
        }
    }

    pub(super) fn advance(&self, glyph: usize) -> Option<f64> {
        let index = glyph.min(self.metrics.checked_sub(1)?);
        Some(uint(self.advances.as_deref()?, 4 * index, 2)? as f64 / self.units)
    }

    pub(super) fn outline(&self, glyph: usize, budget: &mut Budget<'_>) -> Contours {
        let Some(shapes) = &self.shapes else { return Contours::new() };
        if budget.left() == 0 {
            return Contours::new();
        }
        let mut room = Outlines::MOST_STEPS;
        let contours = if glyph < self.count() { shapes.draw(glyph, &mut room, true) } else { Contours::new() };
        budget.charge((Outlines::MOST_STEPS - room) as usize, 32);
        contours
    }
}

pub(super) struct Fallback<'a> {
    shapes: Shapes<'a>,
    map: Map<'a>,
    metrics: usize,
    advances: Bytes<'a>,
}

impl<'a> Fallback<'a> {
    pub(super) fn new(file: Bytes<'a>) -> Option<Self> {
        let face = Directory::replacement(&file)?;
        let units = face.word(b"head", 18).filter(|&n| n != 0)? as f64;
        let long = face.word(b"head", 50)? != 0;
        let count = face.word(b"maxp", 4).filter(|&n| n != 0)?;
        let metrics = face.word(b"hhea", 34).filter(|&n| n != 0)?;
        let advances = face.table(b"hmtx")?;
        let cmap = face.table(b"cmap")?;
        let mut selected = None;
        for (kind, part) in subtables(&cmap, usize::MAX) {
            if kind < 0x10000 || matches!(kind, 0x30001 | 0x3000a) {
                match uint(&part, 0, 2) {
                    Some(12) => {
                        selected = Some(part);
                        break;
                    }
                    Some(4) if selected.is_none() => selected = Some(part),
                    _ => {}
                }
            }
        }
        let map = Map::new(selected?);
        let locations = face.table(b"loca")?;
        let glyf = face.table(b"glyf").unwrap_or_else(|| Bytes::new(&[]));
        let shapes = Shapes { locations, glyf, long, count, units };
        Some(Self { shapes, map, metrics, advances })
    }

    fn glyph(&self, scalar: char) -> Option<usize> {
        self.map.glyph(scalar as usize).filter(|&glyph| glyph < self.shapes.count)
    }

    fn width(&self, glyph: usize) -> f64 {
        let width = uint(&self.advances, 4 * glyph.min(self.metrics - 1), 2).unwrap_or(0);
        f64::from(width as f32 / self.shapes.units as f32)
    }

    pub(super) fn advance(&self, scalar: char) -> Option<f64> {
        self.glyph(scalar).map(|glyph| self.width(glyph))
    }

    pub(super) fn outline(&self, scalar: char, width: f64) -> Option<Contours> {
        let glyph = self.glyph(scalar)?;
        let advance = self.width(glyph);
        let share = if width > 0.0 && advance > width { width / advance } else { 1.0 };
        let mut room = Outlines::MOST_STEPS;
        let mut contours = self.shapes.draw(glyph, &mut room, false);
        for [x, y] in contours.points_mut() {
            *x = f64::from(*x as f32) * share;
            *y = f64::from(*y as f32);
        }
        Some(contours)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::budget::{MOST_HELD, PAGE_WORK};

    fn words(words: &[u16]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_be_bytes()).collect()
    }

    fn sfnt(tables: &[(&[u8; 4], Vec<u8>)]) -> Vec<u8> {
        let mut font = words(&[1, 0, tables.len() as u16, 0, 0, 0]);
        let mut offset = 12 + 16 * tables.len();
        for &(name, ref data) in tables {
            font.extend(name);
            font.extend([0; 4]);
            font.extend((offset as u32).to_be_bytes());
            font.extend((data.len() as u32).to_be_bytes());
            offset += data.len();
        }
        for (_, data) in tables {
            font.extend(data);
        }
        font
    }

    fn sample(glyf: Vec<u8>) -> Vec<u8> {
        let mut head = vec![0; 52];
        head[18..20].copy_from_slice(&1000u16.to_be_bytes());
        let mut hhea = vec![0; 36];
        hhea[35] = 1;
        let cmap = words(&[0, 1, 3, 1, 0, 12, 4, 24, 0, 2, 0, 0, 0, 65, 0, 65, 0xffc0, 0]);
        sfnt(&[
            (b"head", head),
            (b"hhea", hhea),
            (b"maxp", words(&[1, 0, 2])),
            (b"hmtx", words(&[333, 0])),
            (b"cmap", cmap),
            (b"loca", words(&[0, 0, (glyf.len() / 2) as u16])),
            (b"glyf", glyf),
        ])
    }

    #[test]
    fn decoded_font_tables_and_character_maps_share_one_buffer() {
        let bytes = Bytes::owned(sample(Vec::new()));
        let face = Directory::embedded(&bytes).expect("face");
        let cmap = face.table(b"cmap").expect("cmap");
        let at = uint(&bytes, 12 + 4 * 16 + 8, 4).expect("cmap offset");
        assert_eq!(cmap.as_ptr(), bytes[at..].as_ptr());
        let (_, part) = subtables(&cmap, 64).next().expect("map");
        assert_eq!(part.as_ptr(), cmap[12..].as_ptr());
        let map = Map::new(part);
        drop(cmap);
        drop(bytes);
        assert_eq!(map.glyph(65), Some(1));
    }

    #[test]
    fn numeric_ideographs_in_glyph_names_leave_the_character_map_in_charge() {
        let bytes = Bytes::owned(sample(Vec::new()));
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mut font = TrueType::new(bytes, &mut budget).unwrap();
        assert_eq!(font.glyph(65, Some("glyph一42"), true, false, &mut budget), Some(1));
        assert_eq!(font.glyph(65, Some("glyph42"), true, false, &mut budget), Some(42));
    }

    #[test]
    fn glyph_numbers_start_at_a_character_boundary() {
        let bytes = Bytes::owned(sample(Vec::new()));
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mut font = TrueType::new(bytes, &mut budget).unwrap();
        assert_eq!(font.named("glyph\u{600}42", &mut budget), Some(2));
        assert_eq!(font.named("glyph1️⃣42", &mut budget), None);
    }

    #[test]
    fn embedded_and_replacement_metrics_use_different_precision() {
        let data = sample(words(&[1, 0, 0, 0, 0, 3, 0, 257, 257, 0, 1000, 0, (-1000i16) as u16, 0, 0, 500, 0]));
        for bytes in [Bytes::new(&data), Bytes::owned(data.clone())] {
            let mut budget = Budget::new(PAGE_WORK, &|| false);
            let mut font = TrueType::new(bytes.clone(), &mut budget).expect("embedded");
            assert_eq!(font.glyph(42, Some("A"), true, false, &mut budget), Some(1));
            assert_eq!(font.advance(1), Some(0.333));
            let outline = font.outline(1, &mut budget);
            assert_eq!(outline.points().len(), 13);
            assert_eq!(outline.points()[6], [1.0, 0.5]);
            assert_eq!(budget.left(), PAGE_WORK - 8 - 5 * 32);
            let system = Fallback::new(bytes).expect("replacement");
            assert_eq!(system.advance('A'), Some(f64::from(0.333f32)));
            assert_eq!(system.advance('B'), None);
            let scaled = system.outline('A', 0.2).expect("letter");
            assert_eq!(scaled.points()[6], [0.2 / f64::from(0.333f32), 0.5]);
            assert_eq!(scaled.points()[1][0], f64::from(outline.points()[1][0] as f32) * scaled.points()[6][0]);
        }
    }

    #[test]
    fn any_format_but_zero_means_long_locations() {
        let glyf = words(&[1, 0, 0, 0, 0, 3, 0, 257, 257, 0, 1000, 0, (-1000i16) as u16, 0, 0, 500, 0]);
        for format in [1u16, 256] {
            let mut head = vec![0; 54];
            head[18..20].copy_from_slice(&1000u16.to_be_bytes());
            head[50..52].copy_from_slice(&format.to_be_bytes());
            let data = sfnt(&[
                (b"head", head),
                (b"maxp", words(&[1, 0, 2])),
                (b"loca", words(&[0, 0, 0, 0, 0, glyf.len() as u16])),
                (b"glyf", glyf.clone()),
            ]);
            let mut budget = Budget::new(PAGE_WORK, &|| false);
            let font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
            assert_eq!(font.outline(1, &mut budget).points().len(), 13, "{format}");
        }
    }

    #[test]
    fn recursive_glyph_stops_at_eight_and_charges_for_every_part() {
        let data = sample(words(&[0xffff, 0, 0, 0, 0, 3, 1, 0, 0]));
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
        assert!(font.outline(1, &mut budget).is_empty());
        assert_eq!(budget.left(), PAGE_WORK - 4 - 8 * 16 * 32);
        let system = Fallback::new(Bytes::new(&data)).expect("replacement");
        assert_eq!(system.outline('A', 1.0), Some(Contours::new()));
        let mut stopped = Budget::new(5, &|| false);
        assert_eq!(font.unicode(65, &mut stopped), Some(1));
        assert_eq!(font.unicode(65, &mut stopped), None);
        assert!(font.outline(1, &mut stopped).is_empty());
    }

    #[test]
    fn embedded_glyph_keeps_the_readable_parts_of_a_broken_composite() {
        let mut glyf = words(&[1, 0, 0, 0, 0, 1, 0, 257, 0, 100, 0, 100]);
        glyf.extend(words(&[0xffff, 0, 0, 0, 0, 0x23, 0, 100, 0, 3, 5, 0, 0]));
        let mut data = sample(glyf);
        let loca = uint(&data, 12 + 5 * 16 + 8, 4).expect("loca");
        data[loca + 3] = 12;
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
        assert_eq!(font.outline(1, &mut budget).points().first(), Some(&[0.1, 0.0]));
        let system = Fallback::new(Bytes::new(&data)).expect("replacement");
        assert_eq!(system.outline('A', 1.0), Some(Contours::new()));
    }

    #[test]
    fn post_names_are_lazy_first_wins_and_the_hold_is_released() {
        let mut post = vec![0; 32];
        post[1] = 2;
        post.extend(words(&[3, 0, 258, 258]));
        post.extend(b"\x06custom");
        let data = sfnt(&[(b"post", post), (b"loca", vec![]), (b"glyf", vec![])]);
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mut font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
        assert_eq!(budget.left(), PAGE_WORK);
        assert_eq!(font.glyph(42, Some("custom"), true, false, &mut budget), Some(1));
        assert_eq!(font.glyph(42, Some("g256"), true, false, &mut budget), Some(256));
        assert_eq!(font.glyph(42, Some("A"), true, false, &mut budget), Some(36));
        assert_eq!(budget.left(), PAGE_WORK - 1024);
        assert!(budget.hold(MOST_HELD - 3 * 96 + 1).is_none());
        drop(font);
        assert!(budget.hold(MOST_HELD).is_some());
    }

    #[test]
    fn directory_skips_bad_offsets_and_clips_embedded_tables() {
        let mut data = sfnt(&[(b"CFF ", vec![1, 2, 3, 4]), (b"CFF ", Vec::new())]);
        data[24..28].fill(255);
        data[36..40].fill(255);
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
        assert_eq!(font.compact().as_deref(), Some([1, 2, 3, 4].as_slice()));
        data[20..24].fill(255);
        assert!(TrueType::new(Bytes::new(&data), &mut budget).is_none());
        assert!(Fallback::new(Bytes::new(&data)).is_none());
    }

    fn cmap4(segs: &[(u16, u16, i16, Option<Vec<u16>>)], odd_size: bool) -> Vec<u8> {
        let mut table = words(&[4, 0, 0, (segs.len() * 2 + usize::from(odd_size)) as u16, 0, 0, 0]);
        for &(_, end, _, _) in segs {
            table.extend(end.to_be_bytes());
        }
        table.extend(0u16.to_be_bytes());
        for &(start, _, _, _) in segs {
            table.extend(start.to_be_bytes());
        }
        for &(_, _, delta, _) in segs {
            table.extend((delta as u16).to_be_bytes());
        }
        let mut glyphs: Vec<u16> = Vec::new();
        for (i, &(_, _, _, ref arr)) in segs.iter().enumerate() {
            match arr {
                Some(entries) if entries.is_empty() => table.extend(0xffffu16.to_be_bytes()),
                Some(entries) => {
                    let offset = (segs.len() - i + glyphs.len()) * 2;
                    table.extend((offset as u16).to_be_bytes());
                    glyphs.extend(entries);
                }
                None => table.extend(0u16.to_be_bytes()),
            }
        }
        for glyph in glyphs {
            table.extend(glyph.to_be_bytes());
        }
        let len = table.len() as u16;
        table[2..4].copy_from_slice(&len.to_be_bytes());
        table
    }

    fn reference_invert(part: &[u8]) -> HashMap<usize, String> {
        let mut found: HashMap<usize, String> = HashMap::new();
        let word = |at: usize| uint(part, at, 2);
        let count = word(6).unwrap_or(0) / 2;
        let map = CharacterMap::new(part);
        for segment in 0..count {
            let (Some(last), Some(first)) = (word(14 + segment * 2), word(16 + count * 2 + segment * 2)) else {
                break;
            };
            let last = last.min(0xfffe);
            if first > last {
                continue;
            }
            for code in first..=last {
                if let (Some(glyph), Some(ch)) = (map.glyph(code), char::from_u32(code as u32))
                    && glyph != 0
                    && !ch.is_control()
                    && !(0xe000..=0xf8ff).contains(&u32::from(ch))
                {
                    match found.get(&glyph) {
                        Some(old) if old.chars().next() <= Some(ch) => {}
                        _ => {
                            found.insert(glyph, ch.to_string());
                        }
                    }
                }
            }
        }
        found
    }

    #[test]
    fn cmap4_invert_matches_character_map_across_segment_shapes() {
        let sorted = cmap4(
            &[
                (0x001e, 0x0025, 10, None),
                (0x0041, 0x0046, 0, Some(vec![10, 0, 12, 65530, 10, 1])),
                (0x0048, 0x004a, 6, Some(vec![65530, 0, 5])),
                (0x0050, 0x0052, 5, Some(Vec::new())),
                (0xd7f0, 0xd805, 1, None),
                (0xe000, 0xe010, 2, None),
                (0xfffd, 0xffff, 1, None),
            ],
            false,
        );
        let overlapping = cmap4(
            &[
                (0x0040, 0x0048, 100, None),
                (0x0044, 0x004c, 200, None),
                (0x0046, 0x0050, 0, Some(vec![5; 11])),
            ],
            false,
        );
        let unsorted = cmap4(
            &[
                (0x0060, 0x0065, 10, None),
                (0x0041, 0x0045, 0, Some(vec![20, 21, 0, 23, 24])),
                (0x0043, 0x0047, 50, None),
                (0x0080, 0x0083, 1, None),
            ],
            false,
        );
        let mut truncated = cmap4(&[(0x0041, 0x0046, 1, Some(vec![10, 11, 12, 13, 14, 15]))], false);
        truncated.truncate(truncated.len() - 5);
        let odd = cmap4(&[(0x0041, 0x0043, 1, None), (0x0050, 0x0052, 2, None)], true);
        let duplicates = cmap4(
            &[
                (0x0061, 0x0064, 0, Some(vec![7, 8, 7, 8])),
                (0x0041, 0x0044, 0, Some(vec![8, 7, 7, 8])),
            ],
            false,
        );
        let samples = [sorted, overlapping, unsorted, truncated, odd, duplicates];
        for (index, part) in samples.iter().enumerate() {
            let mut cmap = words(&[0, 1, 3, 1, 0, 12]);
            cmap.extend(part);
            let data = sfnt(&[(b"cmap", cmap), (b"loca", vec![]), (b"glyf", vec![])]);
            let mut budget = Budget::new(PAGE_WORK, &|| false);
            let font = TrueType::new(Bytes::new(&data), &mut budget).expect("embedded");
            let actual = font.invert(&mut budget);
            let expected = reference_invert(part);
            assert_eq!(actual, expected, "sample {index}");
        }
    }
}
