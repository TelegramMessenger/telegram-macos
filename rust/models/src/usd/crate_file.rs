use super::compression::{decompress, integers32, integers64};
use super::cursor::Cursor;
use super::layer::{Budget, Layer, MAX_DEPTH, MAX_PATH_BYTES, MAX_PRIMS, Property, Specifier, SymMap};
use super::symbols::{EMPTY, Sym, Symbols};
use super::value::{Numbers, Reference, Value};
use crate::Error;
use std::collections::HashMap;
use std::rc::Rc;

const MAGIC: &[u8] = b"PXR-USDC";
const MAX_SECTIONS: usize = 64;
const MAX_TOKENS: usize = 1 << 20;
const MAX_TOKEN_BYTES: usize = 32 << 20;
const MAX_ENTRIES: usize = 1 << 20;
const MAX_FIELDS_PER_SPEC: i64 = 256;
const MINIMUM_COMPRESSED_COUNT: usize = 16;
const UNRESOLVED: Sym = u32::MAX;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Kind {
    Bool = 1,
    UChar,
    Int,
    UInt,
    Int64,
    UInt64,
    Half,
    Float,
    Double,
    String,
    Token,
    Asset,
    Matrix2d,
    Matrix3d,
    Matrix4d,
    Quatd,
    Quatf,
    Quath,
    Vec2d,
    Vec2f,
    Vec2h,
    Vec2i,
    Vec3d,
    Vec3f,
    Vec3h,
    Vec3i,
    Vec4d,
    Vec4f,
    Vec4h,
    Vec4i,
    Dictionary,
    TokenListOp,
    StringListOp,
    PathListOp,
    ReferenceListOp,
    IntListOp,
    Int64ListOp,
    UIntListOp,
    UInt64ListOp,
    PathVector,
    TokenVector,
    Specifier,
    Permission,
    Variability,
    VariantSelectionMap,
    TimeSamples,
    Payload,
    DoubleVector,
    LayerOffsetVector,
    StringVector,
    ValueBlock,
    Opaque,
    UnregisteredValue,
    UnregisteredValueListOp,
    PayloadListOp,
    TimeCode,
}

const KINDS: [Kind; 56] = [
    Kind::Bool,
    Kind::UChar,
    Kind::Int,
    Kind::UInt,
    Kind::Int64,
    Kind::UInt64,
    Kind::Half,
    Kind::Float,
    Kind::Double,
    Kind::String,
    Kind::Token,
    Kind::Asset,
    Kind::Matrix2d,
    Kind::Matrix3d,
    Kind::Matrix4d,
    Kind::Quatd,
    Kind::Quatf,
    Kind::Quath,
    Kind::Vec2d,
    Kind::Vec2f,
    Kind::Vec2h,
    Kind::Vec2i,
    Kind::Vec3d,
    Kind::Vec3f,
    Kind::Vec3h,
    Kind::Vec3i,
    Kind::Vec4d,
    Kind::Vec4f,
    Kind::Vec4h,
    Kind::Vec4i,
    Kind::Dictionary,
    Kind::TokenListOp,
    Kind::StringListOp,
    Kind::PathListOp,
    Kind::ReferenceListOp,
    Kind::IntListOp,
    Kind::Int64ListOp,
    Kind::UIntListOp,
    Kind::UInt64ListOp,
    Kind::PathVector,
    Kind::TokenVector,
    Kind::Specifier,
    Kind::Permission,
    Kind::Variability,
    Kind::VariantSelectionMap,
    Kind::TimeSamples,
    Kind::Payload,
    Kind::DoubleVector,
    Kind::LayerOffsetVector,
    Kind::StringVector,
    Kind::ValueBlock,
    Kind::Opaque,
    Kind::UnregisteredValue,
    Kind::UnregisteredValueListOp,
    Kind::PayloadListOp,
    Kind::TimeCode,
];

#[derive(Clone, Copy)]
struct Representation(u64);

impl Representation {
    fn is_array(self) -> bool {
        self.0 & (1 << 63) != 0
    }

    fn is_inlined(self) -> bool {
        self.0 & (1 << 62) != 0
    }

    fn is_compressed(self) -> bool {
        self.0 & (1 << 61) != 0
    }

    fn kind(self) -> Option<Kind> {
        let raw = (self.0 >> 48) as u8;
        (1..=56).contains(&raw).then(|| KINDS[usize::from(raw) - 1])
    }

    fn payload(self) -> u64 {
        self.0 & ((1 << 48) - 1)
    }
}

#[derive(Clone, Copy, Default)]
struct PathEntry {
    parent: i32,
    token: u32,
    is_property: bool,
    is_set: bool,
    text_len: u32,
    text_of: u32,
}

#[derive(Clone, Copy, PartialEq)]
enum SpecType {
    Attribute,
    Prim,
    PseudoRoot,
    Relationship,
    Variant,
}

fn spec_type(raw: i32) -> Option<SpecType> {
    match raw {
        1 => Some(SpecType::Attribute),
        6 => Some(SpecType::Prim),
        7 => Some(SpecType::PseudoRoot),
        8 => Some(SpecType::Relationship),
        10 => Some(SpecType::Variant),
        _ => None,
    }
}

fn shape(kind: Kind) -> Option<(usize, usize)> {
    use Kind::*;
    match kind {
        Bool | UChar => Some((1, 1)),
        Half => Some((1, 2)),
        Int | UInt | Float => Some((1, 4)),
        Int64 | UInt64 | Double | TimeCode => Some((1, 8)),
        Vec2h => Some((2, 2)),
        Vec3h => Some((3, 2)),
        Vec4h | Quath => Some((4, 2)),
        Vec2f | Vec2i => Some((2, 4)),
        Vec3f | Vec3i => Some((3, 4)),
        Vec4f | Vec4i | Quatf => Some((4, 4)),
        Vec2d => Some((2, 8)),
        Vec3d => Some((3, 8)),
        Vec4d | Quatd => Some((4, 8)),
        Matrix2d => Some((4, 8)),
        Matrix3d => Some((9, 8)),
        Matrix4d => Some((16, 8)),
        _ => None,
    }
}

fn is_quaternion(kind: Kind) -> bool {
    matches!(kind, Kind::Quatd | Kind::Quatf | Kind::Quath)
}

#[inline]
pub fn half(bits: u16) -> f32 {
    let sign = u32::from(bits & 0x8000) << 16;
    let mag = u32::from(bits & 0x7fff);
    if mag < 0x0400 {
        return mag as f32 * f32::from_bits(sign | 0x3380_0000);
    }
    if mag >= 0x7c00 {
        return if mag == 0x7c00 { f32::from_bits(sign | 0x7f80_0000) } else { f32::NAN };
    }
    f32::from_bits(sign | ((mag << 13) + 0x3800_0000))
}

fn quiet(bits: u32) -> f32 {
    let not_a_number = (bits & 0x7fff_ffff) > 0x7f80_0000;
    f32::from_bits(bits | u32::from(not_a_number) << 22)
}

fn real_first<T>(values: &mut [T]) {
    for chunk in values.as_chunks_mut::<4>().0 {
        chunk.rotate_right(1);
    }
}

fn words<const N: usize, T>(bytes: &[u8], read: impl Fn([u8; N]) -> T) -> Vec<T> {
    bytes.as_chunks::<N>().0.iter().map(|word| read(*word)).collect()
}

pub fn is_crate(bytes: &[u8]) -> bool {
    bytes.starts_with(MAGIC)
}

pub fn read(bytes: &[u8], symbols: &mut Symbols) -> Result<Layer, Error> {
    let mut reader = Reader {
        bytes,
        minor: 0,
        sections: Vec::new(),
        token_data: Vec::new(),
        token_ranges: Vec::new(),
        token_symbols: Vec::new(),
        strings: Vec::new(),
        fields: Vec::new(),
        field_sets: Vec::new(),
        paths: Vec::new(),
        path_symbols: Vec::new(),
        budget: Budget::standard(),
        cache: HashMap::new(),
        layer: Layer::new(),
        prim_indices: Vec::new(),
        symbols,
    };
    reader.read()?;
    Ok(reader.layer)
}

struct Reader<'a, 's> {
    bytes: &'a [u8],
    minor: u8,
    sections: Vec<(Vec<u8>, usize)>,
    token_data: Vec<u8>,
    token_ranges: Vec<(u32, u32)>,
    token_symbols: Vec<Sym>,
    strings: Vec<u32>,
    fields: Vec<(u32, Representation)>,
    field_sets: Vec<i32>,
    paths: Vec<PathEntry>,
    path_symbols: Vec<Sym>,
    budget: Budget,
    cache: HashMap<u64, Rc<Value>>,
    layer: Layer,
    prim_indices: Vec<i32>,
    symbols: &'s mut Symbols,
}

impl<'a> Reader<'a, '_> {
    fn read(&mut self) -> Result<(), Error> {
        if !is_crate(self.bytes) || self.bytes.len() < 88 {
            return Err(Error::Malformed);
        }
        if self.bytes[8] != 0 || self.bytes[9] < 4 {
            return Err(Error::UnsupportedFormat);
        }
        self.minor = self.bytes[9];
        self.read_sections()?;
        self.read_tokens()?;
        self.read_strings()?;
        self.read_fields()?;
        self.read_field_sets()?;
        self.read_paths()?;
        self.read_specs()
    }

    fn cursor(&self, offset: u64) -> Result<Cursor<'a>, Error> {
        Cursor::at(self.bytes, offset)
    }

    fn read_sections(&mut self) -> Result<(), Error> {
        let mut start = Cursor::new(self.bytes, 16);
        let mut table = self.cursor(start.u64()?)?;
        let count = table.count(MAX_SECTIONS)?;
        for _ in 0..count {
            let raw = table.advance(16)?;
            let name = raw.iter().position(|&byte| byte == 0).map_or(raw, |end| &raw[..end]);
            let offset = table.u64()?;
            let size = table.u64()?;
            let length = self.bytes.len() as u64;
            if offset > length || size > length - offset {
                return Err(Error::Malformed);
            }
            match self.sections.iter_mut().find(|entry| entry.0 == name) {
                Some(entry) => entry.1 = offset as usize,
                None => self.sections.push((name.to_vec(), offset as usize)),
            }
        }
        Ok(())
    }

    fn section(&self, name: &[u8]) -> Result<Cursor<'a>, Error> {
        let entry = self.sections.iter().find(|entry| entry.0 == name).ok_or(Error::Malformed)?;
        Ok(Cursor::new(self.bytes, entry.1))
    }

    fn block(cursor: &mut Cursor<'a>) -> Result<&'a [u8], Error> {
        let size = cursor.u64()?;
        if size > cursor.remaining() as u64 {
            return Err(Error::Malformed);
        }
        cursor.advance(size as usize)
    }

    fn integers(cursor: &mut Cursor<'a>, count: usize) -> Result<Vec<i32>, Error> {
        if count == 0 {
            return Ok(Vec::new());
        }
        integers32(Reader::block(cursor)?, count)
    }

    fn read_tokens(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"TOKENS")?;
        let count = cursor.count(MAX_TOKENS)?;
        let size = cursor.count(MAX_TOKEN_BYTES)?;
        let data = decompress(Reader::block(&mut cursor)?, size)?;
        let mut ranges = Vec::new();
        let mut position = 0usize;
        for _ in 0..count {
            match data[position.min(data.len())..].iter().position(|&byte| byte == 0) {
                Some(length) => {
                    ranges.push((position as u32, length as u32));
                    position += length + 1;
                }
                None if position <= data.len() && ranges.len() < count => {
                    ranges.push((position as u32, (data.len() - position) as u32));
                    position = data.len() + 1;
                }
                None => return Err(Error::Malformed),
            }
        }
        if ranges.len() != count {
            return Err(Error::Malformed);
        }
        self.token_symbols = vec![UNRESOLVED; count];
        self.token_ranges = ranges;
        self.token_data = data;
        Ok(())
    }

    fn token(&mut self, index: u64) -> Result<Sym, Error> {
        if index >= self.token_ranges.len() as u64 {
            return Err(Error::Malformed);
        }
        let at = index as usize;
        if self.token_symbols[at] == UNRESOLVED {
            let (start, length) = self.token_ranges[at];
            let bytes = &self.token_data[start as usize..(start + length) as usize];
            let bytes = &bytes[..bytes.len().min(MAX_PATH_BYTES * 4)];
            let text = String::from_utf8_lossy(bytes);
            self.token_symbols[at] = self.symbols.intern(&text);
        }
        Ok(self.token_symbols[at])
    }

    fn string(&mut self, index: u64) -> Result<Sym, Error> {
        if index >= self.strings.len() as u64 {
            return Err(Error::Malformed);
        }
        let token = self.strings[index as usize];
        self.token(u64::from(token))
    }

    fn path_text(&self, index: u64) -> Result<String, Error> {
        #[cfg(test)]
        super::layer::counted::PATH_TEXTS.set(super::layer::counted::PATH_TEXTS.get() + 1);
        if index >= self.paths.len() as u64 {
            return Err(Error::Malformed);
        }
        let mut at = index as usize;
        if !self.paths[at].is_set {
            return Ok(String::new());
        }
        let mut parts = Vec::new();
        loop {
            at = self.paths[at].text_of as usize;
            let entry = self.paths[at];
            if entry.parent < 0 {
                break;
            }
            parts.push(at);
            at = entry.parent as usize;
        }
        let mut text = String::from("/");
        for &part in parts.iter().rev() {
            let entry = self.paths[part];
            let element = self.token_text(entry.token);
            if entry.is_property {
                text.push('.');
            } else if text != "/" {
                text.push('/');
            }
            text.push_str(&element);
        }
        Ok(text)
    }

    fn token_text(&self, token: u32) -> String {
        let (start, length) = self.token_ranges[token as usize];
        let bytes = &self.token_data[start as usize..(start + length) as usize];
        String::from_utf8_lossy(&bytes[..bytes.len().min(MAX_PATH_BYTES * 4)]).into_owned()
    }

    fn path(&mut self, index: u64) -> Result<Sym, Error> {
        if let Some(&symbol) = self.path_symbols.get(index as usize)
            && symbol != UNRESOLVED
        {
            return Ok(symbol);
        }
        let text = self.path_text(index)?;
        let symbol = self.symbols.intern(&text);
        self.path_symbols[index as usize] = symbol;
        Ok(symbol)
    }

    fn read_strings(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"STRINGS")?;
        let count = cursor.count(MAX_ENTRIES)?;
        for _ in 0..count {
            let index = u64::from(cursor.u32()?);
            if index >= self.token_ranges.len() as u64 {
                return Err(Error::Malformed);
            }
            self.strings.push(index as u32);
        }
        Ok(())
    }

    fn read_fields(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"FIELDS")?;
        let count = cursor.count(MAX_ENTRIES)?;
        let names = Reader::integers(&mut cursor, count)?;
        let data = decompress(Reader::block(&mut cursor)?, count * 8)?;
        let mut values = Cursor::new(&data, 0);
        self.fields.reserve(names.len());
        for name in names {
            let index = name as i64 as u64;
            if index >= self.token_ranges.len() as u64 {
                return Err(Error::Malformed);
            }
            self.fields.push((index as u32, Representation(values.u64()?)));
        }
        Ok(())
    }

    fn read_field_sets(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"FIELDSETS")?;
        let count = cursor.count(MAX_ENTRIES * 4)?;
        self.field_sets = Reader::integers(&mut cursor, count)?;
        Ok(())
    }

    fn read_paths(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"PATHS")?;
        let total = cursor.count(MAX_ENTRIES)?;
        let count = cursor.count(total)?;
        let indices = Reader::integers(&mut cursor, count)?;
        let elements = Reader::integers(&mut cursor, count)?;
        let jumps = Reader::integers(&mut cursor, count)?;
        self.paths = vec![PathEntry { parent: -1, ..PathEntry::default() }; total];
        self.prim_indices = vec![-1; total];
        self.path_symbols = vec![UNRESOLVED; total];
        if count == 0 {
            return Ok(());
        }
        let mut pending: Vec<(usize, i64)> = vec![(0, -1)];
        let mut text_bytes = 0usize;
        while let Some((start, root)) = pending.pop() {
            let mut current = start as i64;
            let mut parent = root;
            loop {
                if current < 0 || current >= count as i64 {
                    return Err(Error::Malformed);
                }
                let position = current as usize;
                current += 1;
                let target = i64::from(indices[position]);
                if target < 0 || target >= total as i64 || self.paths[target as usize].is_set {
                    return Err(Error::Malformed);
                }
                let mut entry =
                    PathEntry { parent: -1, is_set: true, text_len: 1, text_of: target as u32, ..PathEntry::default() };
                if parent >= 0 {
                    let element = i64::from(elements[position]);
                    entry.parent = parent as i32;
                    entry.is_property = element < 0;
                    let token = element.unsigned_abs();
                    if token >= self.token_ranges.len() as u64 {
                        return Err(Error::Malformed);
                    }
                    entry.token = token as u32;
                    let parent_entry = self.paths[parent as usize];
                    let sym = self.token(token)?;
                    let element_text = self.symbols.text(sym);
                    let parent_len = parent_entry.text_len as usize;
                    let length = if entry.is_property {
                        parent_len + 1 + element_text.len()
                    } else if element_text.starts_with('{') {
                        entry.text_of = parent_entry.text_of;
                        parent_len
                    } else if parent_len == 1 {
                        1 + element_text.len()
                    } else {
                        parent_len + 1 + element_text.len()
                    };
                    text_bytes += length;
                    if length > MAX_PATH_BYTES || text_bytes > MAX_TOKEN_BYTES {
                        return Err(Error::TooComplex);
                    }
                    entry.text_len = length as u32;
                }
                self.paths[target as usize] = entry;
                let jump = i64::from(jumps[position]);
                let has_child = jump > 0 || jump == -1;
                let has_sibling = jump >= 0;
                if has_child {
                    if has_sibling {
                        if jump >= count as i64 - position as i64 || pending.len() >= count {
                            return Err(Error::Malformed);
                        }
                        pending.push((position + jump as usize, parent));
                    }
                    parent = target;
                } else if !has_sibling {
                    break;
                }
            }
        }
        Ok(())
    }

    fn element(&self, path: usize) -> String {
        self.token_text(self.paths[path].token)
    }

    fn prim(&mut self, path: usize, depth: usize) -> Result<Option<u32>, Error> {
        if self.prim_indices[path] >= 0 {
            return Ok(Some(self.prim_indices[path] as u32));
        }
        if depth >= MAX_DEPTH * 2 {
            return Err(Error::TooComplex);
        }
        let entry = self.paths[path];
        if entry.parent < 0 {
            self.prim_indices[path] = 0;
            return Ok(Some(0));
        }
        if entry.is_property {
            return Ok(None);
        }
        let Some(parent) = self.prim(entry.parent as usize, depth + 1)? else { return Ok(None) };
        let element = self.element(path);
        let index = if let Some(inner) = element.strip_prefix('{') {
            let inner = inner.strip_suffix(|_: char| true).unwrap_or("");
            let mut pieces = inner.splitn(2, '=');
            let (set, variant) = (pieces.next().unwrap_or(""), pieces.next());
            let Some(variant) = variant.filter(|variant| !variant.is_empty()) else {
                self.prim_indices[path] = parent as i32;
                return Ok(Some(parent));
            };
            let mut owner = parent;
            let above = self.paths[entry.parent as usize];
            let above_element = self.element(entry.parent as usize);
            if above_element.starts_with('{') && above_element.ends_with("=}") && above.parent >= 0 {
                let grand = self.prim_indices[above.parent as usize];
                if grand >= 0 {
                    owner = grand as u32;
                }
            }
            let set = self.symbols.intern(set);
            let variant = self.symbols.intern(variant);
            self.layer.variant(owner, set, variant, MAX_PRIMS)?
        } else {
            let name = self.symbols.intern(&element);
            self.layer.child(parent, name, self.symbols, MAX_PRIMS)?
        };
        self.prim_indices[path] = index as i32;
        Ok(Some(index))
    }

    fn read_specs(&mut self) -> Result<(), Error> {
        let mut cursor = self.section(b"SPECS")?;
        let count = cursor.count(MAX_ENTRIES)?;
        let path_indices = Reader::integers(&mut cursor, count)?;
        let set_indices = Reader::integers(&mut cursor, count)?;
        let types = Reader::integers(&mut cursor, count)?;
        let mut order: Vec<(u32, Rc<Value>)> = Vec::new();
        let mut values: Vec<(Sym, Representation)> = Vec::new();
        let mut slots: Vec<(usize, usize)> = Vec::new();
        for index in 0..count {
            let path_index = i64::from(path_indices[index]);
            if path_index < 0 || path_index >= self.paths.len() as i64 || !self.paths[path_index as usize].is_set {
                return Err(Error::Malformed);
            }
            let path = path_index as usize;
            let Some(kind) = spec_type(types[index]) else { continue };
            values.clear();
            let start = i64::from(set_indices[index]);
            let mut position = start;
            loop {
                if position < 0 || position >= self.field_sets.len() as i64 || position - start > MAX_FIELDS_PER_SPEC {
                    return Err(Error::Malformed);
                }
                let field = i64::from(self.field_sets[position as usize]);
                if field < 0 || field == i64::from(u32::MAX) {
                    break;
                }
                if field >= self.fields.len() as i64 {
                    return Err(Error::Malformed);
                }
                let (token, representation) = self.fields[field as usize];
                let name = self.token(u64::from(token))?;
                if slots.len() <= name as usize {
                    slots.resize(name as usize + 1, (usize::MAX, 0));
                }
                let (spec, slot) = slots[name as usize];
                if spec == index {
                    values[slot].1 = representation;
                } else {
                    slots[name as usize] = (index, values.len());
                    values.push((name, representation));
                }
                position += 1;
            }
            match kind {
                SpecType::PseudoRoot => {
                    self.prim_indices[path] = 0;
                    self.budget.take(values.len())?;
                    let mut names = None;
                    let primary = self.symbols.known.prim_children;
                    for &(name, representation) in &values {
                        if name != primary {
                            let value = self.decode(representation, 0)?;
                            self.layer.metadata.insert(name, value);
                        }
                    }
                    if let Some(&(_, representation)) = values.iter().find(|entry| entry.0 == primary) {
                        names = Some(self.decode(representation, 0)?);
                    }
                    order.extend(names.map(|names| (0, names)));
                }
                SpecType::Prim | SpecType::Variant => {
                    let Some(target) = self.prim(path, 0)? else { continue };
                    let names = self.apply(&values, target)?;
                    order.extend(names.map(|names| (target, names)));
                }
                SpecType::Attribute | SpecType::Relationship => {
                    let entry = self.paths[path];
                    if !entry.is_property || entry.parent < 0 {
                        continue;
                    }
                    let Some(owner) = self.prim(entry.parent as usize, 0)? else { continue };
                    let property = self.property(&values, kind == SpecType::Relationship)?;
                    let name = self.token(u64::from(entry.token))?;
                    self.layer.prims[owner as usize].properties.insert(name, property);
                }
            }
        }
        for (prim, names) in order {
            let names = names.names();
            if names.is_empty() {
                continue;
            }
            self.budget.take(names.len() + self.layer.prims[prim as usize].children.len())?;
            let mut rank: HashMap<Sym, usize> = HashMap::with_capacity(names.len());
            for (index, name) in names.iter().enumerate() {
                rank.insert(*name, index);
            }
            let mut children: Vec<(usize, u32)> = self.layer.prims[prim as usize]
                .children
                .iter()
                .map(|&child| (rank.get(&self.layer.prims[child as usize].name).copied().unwrap_or(usize::MAX), child))
                .collect();
            #[cfg(test)]
            super::layer::counted::CHILD_SORTS.set(super::layer::counted::CHILD_SORTS.get() + 1);
            children.sort_by_key(|entry| entry.0);
            self.layer.prims[prim as usize].children = children.into_iter().map(|entry| entry.1).collect();
        }
        Ok(())
    }

    fn apply(&mut self, values: &[(Sym, Representation)], index: u32) -> Result<Option<Rc<Value>>, Error> {
        let mut names = None;
        let known = &self.symbols.known;
        let (specifier, type_name, prim_children, inherit_paths, variant_selection) =
            (known.specifier, known.type_name, known.prim_children, known.inherit_paths, known.variant_selection);
        let (active, references, payload, specializes, inherits, variants) =
            (known.active, known.references, known.payload, known.specializes, known.inherits, known.variants);
        for &(name, representation) in values {
            if name == specifier {
                self.layer.prims[index as usize].specifier = match representation.payload() {
                    0 => Specifier::Define,
                    1 => Specifier::Over,
                    _ => Specifier::Abstract,
                };
            } else if name == type_name {
                let value = self.decode(representation, 0)?;
                self.layer.prims[index as usize].type_name = value.text().unwrap_or(EMPTY);
            } else if name == prim_children {
                names = Some(self.decode(representation, 0)?).filter(|names| !names.names().is_empty());
            } else if name == active || name == references || name == payload || name == specializes {
                let value = self.decode(representation, 0)?;
                self.layer.prims[index as usize].metadata.insert(name, value);
            } else if name == inherit_paths {
                let value = self.decode(representation, 0)?;
                self.layer.prims[index as usize].metadata.insert(inherits, value);
            } else if name == variant_selection {
                let value = self.decode(representation, 0)?;
                self.layer.prims[index as usize].metadata.insert(variants, value);
            }
        }
        Ok(names)
    }

    fn property(&mut self, values: &[(Sym, Representation)], relationship: bool) -> Result<Property, Error> {
        let mut property = Property { is_relationship: relationship, ..Property::default() };
        let known = &self.symbols.known;
        let (default, time_samples, type_name, interpolation, element_size, bind) = (
            known.default,
            known.time_samples,
            known.type_name,
            known.interpolation,
            known.element_size,
            known.bind_material_as,
        );
        let (connection_paths, target_paths) = (known.connection_paths, known.target_paths);
        for &(name, representation) in values {
            if name == default {
                property.value = Some(self.decode(representation, 0)?);
            } else if name == time_samples {
                property.samples = self.samples(representation)?;
            } else if name == type_name {
                property.type_name = self.decode(representation, 0)?.text().unwrap_or(EMPTY);
            } else if name == interpolation || name == element_size || name == bind {
                let value = self.decode(representation, 0)?;
                let key = self.symbols.text(name).to_string();
                property.apply_metadata(&key, &value, self.symbols);
            } else if name == connection_paths || name == target_paths {
                property.targets = Some(self.decode(representation, 0)?);
            }
        }
        Ok(property)
    }

    fn samples(&mut self, representation: Representation) -> Result<Vec<(f64, Rc<Value>)>, Error> {
        if representation.kind() != Some(Kind::TimeSamples) {
            return Ok(Vec::new());
        }
        let mut cursor = self.cursor(representation.payload())?;
        let times_representation = self.recursive(&mut cursor)?;
        let times_value = self.decode(times_representation, 0)?;
        let times: Vec<f64> = match times_value.number_values() {
            Some(view) => (0..view.len()).map(|index| view.get(index)).collect(),
            None => Vec::new(),
        };
        self.jump(&mut cursor)?;
        let count = cursor.count(MAX_ENTRIES)?;
        if count != times.len() || count > cursor.remaining() / 8 {
            return Err(Error::Malformed);
        }
        self.budget.take(count)?;
        let mut result = Vec::with_capacity(count);
        for time in times {
            let value = Representation(cursor.u64()?);
            if !time.is_finite() {
                return Err(Error::Malformed);
            }
            result.push((time, self.decode(value, 0)?));
        }
        result.sort_by(|left, right| left.0.partial_cmp(&right.0).unwrap_or(std::cmp::Ordering::Equal));
        Ok(result)
    }

    fn jump(&self, cursor: &mut Cursor<'a>) -> Result<(), Error> {
        let start = cursor.offset as i64;
        let offset = cursor.u64()? as i64;
        let target = start.checked_add(offset).ok_or(Error::Malformed)?;
        if target < 0 || target > self.bytes.len() as i64 {
            return Err(Error::Malformed);
        }
        cursor.offset = target as usize;
        Ok(())
    }

    fn recursive(&self, cursor: &mut Cursor<'a>) -> Result<Representation, Error> {
        self.jump(cursor)?;
        Ok(Representation(cursor.u64()?))
    }

    fn decode(&mut self, representation: Representation, depth: usize) -> Result<Rc<Value>, Error> {
        if let Some(value) = self.cache.get(&representation.0) {
            return Ok(value.clone());
        }
        if depth >= 16 {
            return Err(Error::TooComplex);
        }
        let Some(kind) = representation.kind() else { return Ok(Rc::new(Value::None)) };
        let value = if representation.is_array() {
            self.array(representation, kind)?
        } else if representation.is_inlined() {
            self.inlined(representation, kind)?
        } else {
            self.stored(representation, kind, depth)?
        };
        self.budget.take(1)?;
        let value = Rc::new(value);
        self.cache.insert(representation.0, value.clone());
        Ok(value)
    }

    fn numbers(cursor: &mut Cursor<'a>, kind: Kind, width: usize, count: usize) -> Result<Numbers, Error> {
        use Kind::*;
        let bytes = cursor.advance(count.checked_mul(width).ok_or(Error::Malformed)?)?;
        Ok(match kind {
            Float | Vec2f | Vec3f | Vec4f | Quatf => Numbers::F32(words(bytes, |word| quiet(u32::from_le_bytes(word)))),
            Int | Vec2i | Vec3i | Vec4i => Numbers::I32(words(bytes, i32::from_le_bytes)),
            Double | Vec2d | Vec3d | Vec4d | Quatd | TimeCode | Matrix2d | Matrix3d | Matrix4d => {
                Numbers::F64(words(bytes, |word| f64::from_bits(u64::from_le_bytes(word))))
            }
            Bool | UChar => Numbers::F64(bytes.iter().map(|&byte| f64::from(byte)).collect()),
            UInt => Numbers::F64(words(bytes, |word| f64::from(u32::from_le_bytes(word)))),
            UInt64 => Numbers::F64(words(bytes, |word| u64::from_le_bytes(word) as f64)),
            Int64 => Numbers::F64(words(bytes, |word| i64::from_le_bytes(word) as f64)),
            _ => Numbers::F32(words(bytes, |word| half(u16::from_le_bytes(word)))),
        })
    }

    fn array(&mut self, representation: Representation, kind: Kind) -> Result<Value, Error> {
        let is_text = matches!(kind, Kind::Token | Kind::String | Kind::Asset);
        let kind_shape = shape(kind);
        if !is_text && kind_shape.is_none() {
            return Ok(Value::None);
        }
        if representation.payload() == 0 {
            return Ok(if is_text {
                Value::Strings(Vec::new())
            } else {
                Value::Numbers(Numbers::F64(Vec::new()), kind_shape.map_or(1, |shape| shape.0))
            });
        }
        let mut cursor = self.cursor(representation.payload())?;
        if self.minor < 5 {
            cursor.u32()?;
        }
        let count = if self.minor < 7 { cursor.u32()? as usize } else { cursor.count(self.budget.values)? };
        if is_text {
            return Ok(Value::Strings(self.items(&mut cursor, count, kind)?));
        }
        let Some((components, width)) = kind_shape else { return Ok(Value::None) };
        let total = count.checked_mul(components).ok_or(Error::TooComplex)?;
        self.budget.take(total)?;
        let mut result;
        if representation.is_compressed() && count >= MINIMUM_COMPRESSED_COUNT {
            if components != 1 {
                return Err(Error::Malformed);
            }
            result = self.compressed(&mut cursor, kind, width, count)?;
        } else {
            if total > cursor.remaining() / width {
                return Err(Error::Malformed);
            }
            result = Reader::numbers(&mut cursor, kind, width, total)?;
        }
        if is_quaternion(kind) {
            real_first_numbers(&mut result);
        }
        Ok(Value::Numbers(result, components))
    }

    fn compressed(
        &mut self,
        cursor: &mut Cursor<'a>,
        kind: Kind,
        width: usize,
        count: usize,
    ) -> Result<Numbers, Error> {
        match kind {
            Kind::Int => Ok(Numbers::I32(Reader::integers(cursor, count)?)),
            Kind::Int64 => Ok(Numbers::F64(
                integers64(Reader::block(cursor)?, count)?.into_iter().map(|value| value as f64).collect(),
            )),
            Kind::UInt => Ok(Numbers::F64(
                Reader::integers(cursor, count)?.into_iter().map(|value| f64::from(value as u32)).collect(),
            )),
            Kind::UInt64 => Ok(Numbers::F64(
                integers64(Reader::block(cursor)?, count)?.into_iter().map(|value| value as u64 as f64).collect(),
            )),
            Kind::Half | Kind::Float | Kind::Double => match cursor.u8()? {
                b'i' => Ok(Numbers::I32(Reader::integers(cursor, count)?)),
                b't' => {
                    let size = cursor.u32()? as usize;
                    if size > cursor.remaining() / width || size > count {
                        return Err(Error::Malformed);
                    }
                    let table = Reader::numbers(cursor, kind, width, size)?;
                    let indices = Reader::integers(cursor, count)?;
                    let lookup = |index: i32| -> Result<usize, Error> {
                        if index < 0 || index as usize >= table.len() {
                            Err(Error::Malformed)
                        } else {
                            Ok(index as usize)
                        }
                    };
                    Ok(match &table {
                        Numbers::F32(values) => Numbers::F32(
                            indices
                                .iter()
                                .map(|&index| lookup(index).map(|at| values[at]))
                                .collect::<Result<_, _>>()?,
                        ),
                        Numbers::F64(values) => Numbers::F64(
                            indices
                                .iter()
                                .map(|&index| lookup(index).map(|at| values[at]))
                                .collect::<Result<_, _>>()?,
                        ),
                        Numbers::I32(values) => Numbers::I32(
                            indices
                                .iter()
                                .map(|&index| lookup(index).map(|at| values[at]))
                                .collect::<Result<_, _>>()?,
                        ),
                    })
                }
                _ => Err(Error::Malformed),
            },
            _ => Err(Error::Malformed),
        }
    }

    fn inlined(&mut self, representation: Representation, kind: Kind) -> Result<Value, Error> {
        let payload = representation.payload();
        let low = payload as u32;
        let small = |index: u32| f64::from((payload >> (8 * index)) as u8 as i8);
        use Kind::*;
        Ok(match kind {
            Bool => Value::Bool(low & 0xff != 0),
            UChar => Value::Number(f64::from(low & 0xff)),
            Int | Int64 => Value::Number(f64::from(low as i32)),
            UInt | UInt64 => Value::Number(f64::from(low)),
            Half => Value::Number(f64::from(half(low as u16))),
            Float | Double | TimeCode => Value::Number(f64::from(f32::from_bits(low))),
            String => Value::Str(self.string(payload)?),
            Token => Value::Str(self.token(payload)?),
            Asset => Value::Asset(self.token(payload)?),
            Vec2d | Vec2f | Vec2h | Vec2i => Value::Numbers(Numbers::F64((0..2).map(small).collect()), 2),
            Vec3d | Vec3f | Vec3h | Vec3i => Value::Numbers(Numbers::F64((0..3).map(small).collect()), 3),
            Vec4d | Vec4f | Vec4h | Vec4i => Value::Numbers(Numbers::F64((0..4).map(small).collect()), 4),
            Matrix2d | Matrix3d | Matrix4d => {
                let size = if kind == Matrix2d {
                    2
                } else if kind == Matrix3d {
                    3
                } else {
                    4
                };
                let mut values = vec![0.0; size * size];
                for index in 0..size {
                    values[index * size + index] = small(index as u32);
                }
                Value::Numbers(Numbers::F64(values), size * size)
            }
            Specifier | Permission | Variability => Value::Number(f64::from(low)),
            Dictionary => Value::Dictionary(Vec::new()),
            _ => Value::None,
        })
    }

    fn stored(&mut self, representation: Representation, kind: Kind, depth: usize) -> Result<Value, Error> {
        let mut cursor = self.cursor(representation.payload())?;
        if let Some((components, width)) = shape(kind) {
            let mut values = Reader::numbers(&mut cursor, kind, width, components)?;
            if is_quaternion(kind) {
                real_first_numbers(&mut values);
            }
            return Ok(if components == 1 { Value::Number(values.get(0)) } else { Value::Numbers(values, components) });
        }
        match kind {
            Kind::TokenVector | Kind::PathVector | Kind::StringVector => {
                let count = cursor.count(MAX_ENTRIES)?;
                Ok(Value::Strings(self.items(&mut cursor, count, kind)?))
            }
            Kind::DoubleVector => {
                let count = cursor.count(MAX_ENTRIES)?;
                if count > cursor.remaining() / 8 {
                    return Err(Error::Malformed);
                }
                self.budget.take(count)?;
                Ok(Value::Numbers(Reader::numbers(&mut cursor, Kind::Double, 8, count)?, 1))
            }
            Kind::TokenListOp | Kind::StringListOp | Kind::PathListOp => {
                let element = match kind {
                    Kind::StringListOp => Kind::StringVector,
                    Kind::PathListOp => Kind::PathVector,
                    _ => Kind::TokenVector,
                };
                let lists = self.list_operation(&mut cursor, |reader, cursor| {
                    let count = cursor.count(MAX_ENTRIES)?;
                    reader.items(cursor, count, element)
                })?;
                Ok(Value::Strings(lists))
            }
            Kind::ReferenceListOp | Kind::PayloadListOp => {
                let is_payload = kind == Kind::PayloadListOp;
                let lists = self.list_operation(&mut cursor, |reader, cursor| reader.references(cursor, is_payload))?;
                Ok(Value::References(lists))
            }
            Kind::Payload => Ok(Value::References(vec![self.reference(&mut cursor, true)?])),
            Kind::VariantSelectionMap => self.read_dictionary(&mut cursor, 1024, |reader, cursor| {
                let index = u64::from(cursor.u32()?);
                Ok(Rc::new(Value::Str(reader.string(index)?)))
            }),
            Kind::Dictionary => self.read_dictionary(&mut cursor, 4096, |reader, cursor| {
                let representation = reader.recursive(cursor)?;
                reader.decode(representation, depth + 1)
            }),
            _ => Ok(Value::None),
        }
    }

    fn read_dictionary(
        &mut self,
        cursor: &mut Cursor<'a>,
        limit: usize,
        mut value: impl FnMut(&mut Self, &mut Cursor<'a>) -> Result<Rc<Value>, Error>,
    ) -> Result<Value, Error> {
        let count = cursor.count(limit)?;
        self.budget.take(count)?;
        let mut result: SymMap<Rc<Value>> = SymMap::default();
        for _ in 0..count {
            let index = u64::from(cursor.u32()?);
            let key = self.string(index)?;
            let entry = value(self, cursor)?;
            result.insert(key, entry);
        }
        Ok(Value::Dictionary(result.into_entries()))
    }

    fn items(&mut self, cursor: &mut Cursor<'a>, count: usize, kind: Kind) -> Result<Vec<Sym>, Error> {
        if count > cursor.remaining() / 4 {
            return Err(Error::Malformed);
        }
        self.budget.take(count)?;
        let mut result = Vec::with_capacity(count);
        for _ in 0..count {
            let index = u64::from(cursor.u32()?);
            result.push(match kind {
                Kind::PathVector => self.path(index)?,
                Kind::String | Kind::StringVector => self.string(index)?,
                _ => self.token(index)?,
            });
        }
        Ok(result)
    }

    fn list_operation<Item>(
        &mut self,
        cursor: &mut Cursor<'a>,
        mut items: impl FnMut(&mut Self, &mut Cursor<'a>) -> Result<Vec<Item>, Error>,
    ) -> Result<Vec<Item>, Error> {
        let header = cursor.u8()?;
        let mut lists: Vec<(u8, Vec<Item>)> = Vec::new();
        for flag in [2u8, 4, 32, 64, 8, 16] {
            if header & flag != 0 {
                lists.push((flag, items(self, cursor)?));
            }
        }
        let mut result = Vec::new();
        for flag in [2u8, 32, 4, 64] {
            if let Some(at) = lists.iter().position(|entry| entry.0 == flag) {
                result.append(&mut lists.swap_remove(at).1);
            }
        }
        Ok(result)
    }

    fn references(&mut self, cursor: &mut Cursor<'a>, is_payload: bool) -> Result<Vec<Reference>, Error> {
        let count = cursor.count(1024)?;
        self.budget.take(count)?;
        let mut result = Vec::new();
        for _ in 0..count {
            result.push(self.reference(cursor, is_payload)?);
        }
        Ok(result)
    }

    fn reference(&mut self, cursor: &mut Cursor<'a>, is_payload: bool) -> Result<Reference, Error> {
        let asset_index = u64::from(cursor.u32()?);
        let asset = self.string(asset_index)?;
        let path_index = u64::from(cursor.u32()?);
        let prim_path = self.path(path_index)?;
        if !is_payload || self.minor >= 8 {
            cursor.advance(16)?;
        }
        if !is_payload {
            let count = cursor.count(4096)?;
            self.budget.take(count)?;
            for _ in 0..count {
                cursor.u32()?;
                self.recursive(cursor)?;
            }
        }
        let prim_path = if self.symbols.text(prim_path) == "/" { EMPTY } else { prim_path };
        Ok(Reference { asset, prim_path })
    }
}

fn real_first_numbers(values: &mut Numbers) {
    match values {
        Numbers::F32(values) => real_first(values),
        Numbers::F64(values) => real_first(values),
        Numbers::I32(values) => real_first(values),
    }
}

#[cfg(test)]
mod tests {
    use super::half;

    fn reference_half(bits: u16) -> f32 {
        let sign: f32 = if bits & 0x8000 != 0 { -1.0 } else { 1.0 };
        let exponent = i32::from((bits >> 10) & 0x1f);
        let mantissa = f32::from(bits & 0x3ff);
        if exponent == 0 {
            return sign * mantissa / 1024.0 * 2f32.powi(-14);
        }
        if exponent == 31 {
            return if mantissa == 0.0 { sign * f32::INFINITY } else { f32::NAN };
        }
        sign * (1.0 + mantissa / 1024.0) * 2f32.powi(exponent - 15)
    }

    #[test]
    fn half_matches_reference_for_all_bits() {
        for bits in 0u16..=u16::MAX {
            assert_eq!(half(bits).to_bits(), reference_half(bits).to_bits(), "0x{bits:04x}");
        }
    }
}
