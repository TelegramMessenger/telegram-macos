use super::boxes::{Atom, Boxes, Fields, code};
use crate::limits::MAXIMUM_PROPERTY_NODES as MOST;
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use std::ops::Range;

#[derive(Default)]
pub struct IdHasher(u64);

impl Hasher for IdHasher {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.write_u64(u64::from(byte));
        }
    }

    fn write_u64(&mut self, value: u64) {
        let mut mixed = (self.0 ^ value).wrapping_add(0x9e37_79b9_7f4a_7c15);
        mixed = (mixed ^ mixed >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
        self.0 = mixed ^ mixed >> 31;
    }
}

type Ids<T> = HashMap<u64, T, BuildHasherDefault<IdHasher>>;

#[derive(Clone, Copy, Debug)]
pub struct Association {
    pub property: usize,
    pub is_essential: bool,
}

#[derive(Clone, Copy)]
struct Slot {
    start: usize,
    length: usize,
}

#[derive(Clone, Debug)]
pub struct Reference {
    pub kind: u32,
    pub from: u64,
    pub to: Range<usize>,
}

#[derive(Default)]
pub struct Items {
    pub primary: u64,
    kinds: Ids<u32>,
    extents: Ids<Slot>,
    pub ranges: Vec<Range<usize>>,
    pub properties: Vec<Atom>,
    associations: Ids<Slot>,
    pool: Vec<Association>,
    pub references: Vec<Reference>,
    pub targets: Vec<u64>,
}

impl Items {
    pub fn parse(bytes: &[u8], meta: Range<usize>) -> Option<Self> {
        let mut header = Fields::new(bytes, meta);
        if header.version()?.0 != 0 {
            return None;
        }
        let mut boxes = Boxes::new(bytes, header.rest(), MOST);
        let atoms: Vec<Atom> = boxes.by_ref().collect();
        if boxes.is_damaged() {
            return None;
        }
        let data = atoms.iter().find(|atom| atom.kind == code(b"idat")).map(|atom| atom.body.clone());
        for name in [b"pitm", b"iinf", b"iloc", b"iprp", b"iref"] {
            if atoms.iter().filter(|atom| atom.kind == code(name)).count() > 1 {
                return None;
            }
        }
        let mut items = Self::default();
        for atom in &atoms {
            let mut fields = Fields::new(bytes, atom.body.clone());
            let is_read = match atom.kind {
                kind if kind == code(b"pitm") => items.read_primary(&mut fields),
                kind if kind == code(b"iinf") => items.read_kinds(bytes, &mut fields),
                kind if kind == code(b"iloc") => items.read_extents(&mut fields, bytes.len(), data.clone()),
                kind if kind == code(b"iprp") => items.read_properties(bytes, atom.body.clone()),
                kind if kind == code(b"iref") => items.read_references(bytes, &mut fields),
                _ => true,
            };
            if !is_read {
                return None;
            }
        }
        Some(items)
    }

    pub fn kind(&self, id: u64) -> Option<u32> {
        self.kinds.get(&id).copied()
    }

    pub fn extent_slot(&self, id: u64) -> Option<Range<usize>> {
        let slot = self.extents.get(&id)?;
        Some(slot.start..slot.start + slot.length)
    }

    pub fn extents(&self, id: u64) -> Option<&[Range<usize>]> {
        Some(&self.ranges[self.extent_slot(id)?])
    }

    pub fn associations(&self, id: u64) -> &[Association] {
        match self.associations.get(&id) {
            Some(slot) => &self.pool[slot.start..slot.start + slot.length],
            None => &[],
        }
    }

    fn read_primary(&mut self, fields: &mut Fields) -> bool {
        let Some((version, _)) = fields.version() else { return false };
        let Some(id) = fields.number(if version == 0 { 2 } else { 4 }) else { return false };
        self.primary = id;
        true
    }

    fn read_kinds(&mut self, bytes: &[u8], fields: &mut Fields) -> bool {
        let Some((version, _)) = fields.version() else { return false };
        if fields.number(if version == 0 { 2 } else { 4 }).is_none() {
            return false;
        }
        let mut entries = Boxes::new(bytes, fields.rest(), MOST);
        for entry in entries.by_ref() {
            if entry.kind != code(b"infe") {
                continue;
            }
            let mut fields = Fields::new(bytes, entry.body);
            let Some((version, _)) = fields.version() else { return false };
            if version < 2 {
                continue;
            }
            let (Some(id), Some(protection), Some(kind)) =
                (fields.number(if version == 2 { 2 } else { 4 }), fields.number(2), fields.code())
            else {
                return false;
            };
            if protection == 0 {
                self.kinds.insert(id, kind);
            }
        }
        !entries.is_damaged()
    }

    fn read_extents(&mut self, fields: &mut Fields, file_size: usize, data: Option<Range<usize>>) -> bool {
        let Some((version, _)) = fields.version() else { return false };
        let Some(sizes) = fields.number(2) else { return false };
        if version > 2 {
            return false;
        }
        let (offset_width, length_width, base_width) =
            ((sizes >> 12) as usize, (sizes >> 8 & 15) as usize, (sizes >> 4 & 15) as usize);
        let index_width = if version == 0 { 0 } else { (sizes & 15) as usize };
        if ![offset_width, length_width, base_width, index_width].iter().all(|width| matches!(width, 0 | 4 | 8)) {
            return false;
        }
        let id_width = if version < 2 { 2 } else { 4 };
        let Some(count) = fields.number(id_width) else { return false };
        if count > MOST as u64 {
            return false;
        }
        let mut total = 0usize;
        for _ in 0..count {
            let Some(id) = fields.number(id_width) else { return false };
            let method = if version == 0 {
                0
            } else {
                let Some(method) = fields.number(2) else { return false };
                method
            };
            let (Some(reference), Some(base), Some(parts)) =
                (fields.number(2), fields.number(base_width), fields.number(2))
            else {
                return false;
            };
            total += parts as usize;
            if total > MOST {
                return false;
            }
            let area = match method & 15 {
                0 => Some(0..file_size),
                1 => data.clone(),
                _ => None,
            };
            let first = self.ranges.len();
            for _ in 0..parts {
                let (Some(_), Some(offset), Some(length)) =
                    (fields.number(index_width), fields.number(offset_width), fields.number(length_width))
                else {
                    return false;
                };
                let Some(area) = &area else { continue };
                let size = (area.end - area.start) as u64;
                if length == 0 || length > size || base + offset > size - length {
                    continue;
                }
                let start = area.start + (base + offset) as usize;
                self.ranges.push(start..start + length as usize);
            }
            let stored = self.ranges.len() - first;
            if reference == 0 && parts > 0 && stored as u64 == parts {
                self.extents.insert(id, Slot { start: first, length: stored });
            } else {
                self.ranges.truncate(first);
            }
        }
        true
    }

    fn read_properties(&mut self, bytes: &[u8], range: Range<usize>) -> bool {
        let mut atoms = Boxes::new(bytes, range, MOST);
        let mut entries = 0u64;
        for atom in atoms.by_ref() {
            if atom.kind == code(b"ipco") {
                let mut list = Boxes::new(bytes, atom.body, MOST);
                let properties: Vec<Atom> = list.by_ref().collect();
                if list.is_damaged() {
                    return false;
                }
                self.properties = properties;
            } else if atom.kind == code(b"ipma") {
                let mut fields = Fields::new(bytes, atom.body);
                let Some((version, flags)) = fields.version() else { return false };
                let Some(count) = fields.number(4) else { return false };
                if count > MOST as u64 - entries {
                    return false;
                }
                entries += count;
                let width = if flags & 1 == 0 { 1 } else { 2 };
                for _ in 0..count {
                    let (Some(id), Some(links)) = (fields.number(if version == 0 { 2 } else { 4 }), fields.number(1))
                    else {
                        return false;
                    };
                    let slot = self.associations.get(&id).copied();
                    let mut slot = match slot {
                        Some(slot) if slot.start + slot.length == self.pool.len() => slot,
                        Some(slot) => {
                            let start = self.pool.len();
                            self.pool.extend_from_within(slot.start..slot.start + slot.length);
                            Slot { start, length: slot.length }
                        }
                        None => Slot { start: self.pool.len(), length: 0 },
                    };
                    for _ in 0..links {
                        let Some(value) = fields.number(width) else { return false };
                        let property = value & if width == 1 { 0x7f } else { 0x7fff };
                        if property > 0 {
                            self.pool.push(Association {
                                property: property as usize,
                                is_essential: value >> (width * 8 - 1) != 0,
                            });
                            slot.length += 1;
                        }
                    }
                    if slot.length > 64 {
                        return false;
                    }
                    self.associations.insert(id, slot);
                }
            }
        }
        !atoms.is_damaged()
    }

    fn read_references(&mut self, bytes: &[u8], fields: &mut Fields) -> bool {
        let Some((version, _)) = fields.version() else { return false };
        if version > 1 {
            return false;
        }
        let mut listed = Boxes::new(bytes, fields.rest(), MOST);
        let atoms: Vec<Atom> = listed.by_ref().collect();
        if listed.is_damaged() {
            return false;
        }
        let width = if version == 0 { 2 } else { 4 };
        let mut total = 0u64;
        for atom in atoms {
            let mut fields = Fields::new(bytes, atom.body);
            let (Some(from), Some(count)) = (fields.number(width), fields.number(2)) else { return false };
            total += count;
            if total > MOST as u64 {
                return false;
            }
            let first = self.targets.len();
            for _ in 0..count {
                let Some(id) = fields.number(width) else { return false };
                self.targets.push(id);
            }
            self.references.push(Reference { kind: atom.kind, from, to: first..self.targets.len() });
        }
        true
    }
}
