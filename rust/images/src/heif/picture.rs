use super::boxes::{Atom, Fields, code};
use super::color::Color;
use super::items::Items;
use crate::limits::{MAXIMUM_SOURCE_PIXELS, valid_source};
use std::ops::Range;

const MAXIMUM_TILES: usize = 1024;
const UNDERSTOOD: [u32; 12] = [
    code(b"ispe"),
    code(b"irot"),
    code(b"imir"),
    code(b"clap"),
    code(b"colr"),
    code(b"pixi"),
    code(b"hvcC"),
    code(b"av1C"),
    code(b"auxC"),
    code(b"pasp"),
    code(b"clli"),
    code(b"mdcv"),
];
const ALPHA_NAMES: [&[u8]; 2] = [b"urn:mpeg:hevc:2015:auxid:1\0", b"urn:mpeg:mpegB:cicp:systems:auxiliary:alpha\0"];
const TURNS: [[i64; 4]; 8] = [
    [1, 0, 0, 1],
    [-1, 0, 0, 1],
    [-1, 0, 0, -1],
    [1, 0, 0, -1],
    [0, 1, 1, 0],
    [0, -1, 1, 0],
    [0, -1, -1, 0],
    [0, 1, -1, 0],
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Brand,
    Container,
    Property,
    Codec,
    Coded,
    Grid,
    Tiles,
    Alpha,
    Aperture,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Codec {
    Hevc,
    Av1,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Coded {
    pub configuration: Range<usize>,
    pub data: Range<usize>,
}

#[derive(Clone, Debug)]
pub struct Layer {
    pub codec: Codec,
    pub columns: usize,
    pub rows: usize,
    pub cell: (usize, usize),
    pub size: (usize, usize),
    pub pictures: Vec<Coded>,
    largest_tile_bytes: usize,
    pub color: Color,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Area {
    pub x: i64,
    pub y: i64,
    pub width: i64,
    pub height: i64,
}

#[derive(Clone, Debug)]
pub struct Picture {
    pub kind: &'static str,
    pub width: i64,
    pub height: i64,
    pub orientation: usize,
    pub area: Area,
    pub colour: Layer,
    pub alpha: Option<Layer>,
    pub ranges: Vec<Range<usize>>,
}

pub fn has_header(data: &[u8]) -> bool {
    data.len() >= 12 && &data[4..8] == b"ftyp"
}

impl Picture {
    pub fn extents(&self, coded: &Coded) -> &[Range<usize>] {
        &self.ranges[coded.data.clone()]
    }

    pub fn decoding_bytes(&self) -> u64 {
        let aligned = |side: usize| side.max(160).next_multiple_of(64) as u64;
        let mut kept = 0;
        let mut frame = 0;
        let mut coded = 0;
        for layer in std::iter::once(&self.colour).chain(&self.alpha) {
            kept += (layer.columns * layer.cell.0 * layer.cell.1) as u64 * 3;
            frame = frame.max(aligned(layer.cell.0) * aligned(layer.cell.1));
            coded = coded.max(layer.largest_tile_bytes as u64);
        }
        let strip = self.area.width as u64 * self.colour.cell.1.min(128) as u64 * 4;
        strip + kept * if self.alpha.is_some() { 2 } else { 1 } + frame * 12 + coded * 2 + 8 * 1024 * 1024
    }

    pub fn parse(bytes: &[u8]) -> Result<Self, Refusal> {
        let mut file = Fields::new(bytes, 0..bytes.len());
        let first = file.next_box().filter(|atom| atom.kind == code(b"ftyp")).ok_or(Refusal::Brand)?;
        let kind = kind(bytes, first.body).ok_or(Refusal::Brand)?;
        let mut meta = None;
        while meta.is_none()
            && let Some(atom) = file.next_box()
        {
            if atom.kind == code(b"meta") {
                meta = Some(atom.body);
            }
        }
        let items = Items::parse(bytes, meta.ok_or(Refusal::Container)?).ok_or(Refusal::Container)?;
        let properties = Properties::of(&items, items.primary).ok_or(Refusal::Property)?;
        let colour = layer(items.primary, bytes, &items)?;
        let mut alpha = None;
        let candidate = items.references.iter().find(|reference| {
            reference.kind == code(b"auxl")
                && items.targets[reference.to.clone()].contains(&items.primary)
                && is_alpha(reference.from, bytes, &items)
        });
        if let Some(reference) = candidate {
            let layer = layer(reference.from, bytes, &items).map_err(|_| Refusal::Alpha)?;
            if layer.size != colour.size {
                return Err(Refusal::Alpha);
            }
            alpha = Some(layer);
        }
        let mut area = Area { x: 0, y: 0, width: colour.size.0 as i64, height: colour.size.1 as i64 };
        let mut turn = TURNS[0];
        for property in properties.atoms() {
            let mut fields = Fields::new(bytes, property.body.clone());
            match property.kind {
                kind if kind == code(b"irot") => {
                    let quarters = fields.number(1).ok_or(Refusal::Property)?;
                    for _ in 0..quarters & 3 {
                        turn = then(turn, [0, 1, -1, 0]);
                    }
                }
                kind if kind == code(b"imir") => {
                    let axis = fields.number(1).ok_or(Refusal::Property)?;
                    turn = then(turn, if axis & 1 == 0 { [1, 0, 0, -1] } else { [-1, 0, 0, 1] });
                }
                kind if kind == code(b"clap") => {
                    area = cut(&mut fields, area, orientation(turn)).ok_or(Refusal::Aperture)?;
                }
                _ => {}
            }
        }
        let orientation = orientation(turn);
        Ok(Self {
            kind,
            width: area.width,
            height: area.height,
            orientation,
            area,
            colour,
            alpha,
            ranges: items.ranges,
        })
    }
}

struct Properties<'a> {
    items: &'a Items,
    id: u64,
}

impl<'a> Properties<'a> {
    fn of(items: &'a Items, id: u64) -> Option<Self> {
        for association in items.associations(id) {
            let property = items.properties.get(association.property.checked_sub(1)?)?;
            if association.is_essential && !UNDERSTOOD.contains(&property.kind) {
                return None;
            }
        }
        Some(Self { items, id })
    }

    fn atoms(&self) -> impl Iterator<Item = &'a Atom> + use<'a> {
        let items = self.items;
        items.associations(self.id).iter().map(move |association| &items.properties[association.property - 1])
    }

    fn find(&self, kind: u32) -> Option<&'a Atom> {
        self.atoms().find(|atom| atom.kind == kind)
    }
}

fn kind(bytes: &[u8], range: Range<usize>) -> Option<&'static str> {
    let mut fields = Fields::new(bytes, range);
    let major = fields.code()?;
    fields.take(4)?;
    let mut brands = [major; 64];
    let mut count = 1;
    while count < 64
        && let Some(brand) = fields.code()
    {
        brands[count] = brand;
        count += 1;
    }
    let brands = &brands[..count];
    let named = |names: &[&[u8; 4]]| names.iter().any(|name| brands.contains(&code(name)));
    if major == code(b"avis") || major == code(b"msf1") {
        None
    } else if named(&[b"heic", b"heix"]) {
        Some("public.heic")
    } else if major == code(b"avif") {
        Some("public.avif")
    } else if named(&[b"mif1", b"mif2", b"miaf", b"heim", b"heis"]) {
        Some("public.heif")
    } else {
        None
    }
}

fn is_alpha(id: u64, bytes: &[u8], items: &Items) -> bool {
    let Some(properties) = Properties::of(items, id) else { return false };
    let Some(property) = properties.find(code(b"auxC")) else { return false };
    let mut fields = Fields::new(bytes, property.body.clone());
    fields.version().is_some() && ALPHA_NAMES.iter().any(|name| bytes[fields.rest()].starts_with(name))
}

fn coded(id: u64, bytes: &[u8], items: &Items) -> Result<(Codec, (usize, usize), Coded, usize), Refusal> {
    let (codec, configuration) = match items.kind(id) {
        Some(kind) if kind == code(b"hvc1") => (Codec::Hevc, code(b"hvcC")),
        Some(kind) if kind == code(b"av01") => (Codec::Av1, code(b"av1C")),
        _ => return Err(Refusal::Codec),
    };
    let properties = Properties::of(items, id).ok_or(Refusal::Property)?;
    let data = items.extent_slot(id).ok_or(Refusal::Coded)?;
    let total: usize = items.ranges[data.clone()].iter().map(|range| range.len()).sum();
    let settings = properties.find(configuration).map(|atom| atom.body.clone()).ok_or(Refusal::Coded)?;
    let extent = properties.find(code(b"ispe")).map(|atom| atom.body.clone()).ok_or(Refusal::Coded)?;
    if total > bytes.len() || settings.is_empty() || settings.len() > 1 << 16 {
        return Err(Refusal::Coded);
    }
    let mut fields = Fields::new(bytes, extent);
    fields.version().ok_or(Refusal::Coded)?;
    let width = fields.number(4).ok_or(Refusal::Coded)?;
    let height = fields.number(4).ok_or(Refusal::Coded)?;
    if !valid_source(width as i64, height as i64) {
        return Err(Refusal::Coded);
    }
    Ok((codec, (width as usize, height as usize), Coded { configuration: settings, data }, total))
}

fn covers(whole: usize, count: usize, side: usize) -> bool {
    count * side >= whole && (count - 1) * side < whole
}

fn layer(id: u64, bytes: &[u8], items: &Items) -> Result<Layer, Refusal> {
    if items.kind(id) != Some(code(b"grid")) {
        let (codec, size, picture, largest_tile_bytes) = coded(id, bytes, items)?;
        let mut color = Color::default();
        if let Some(properties) = Properties::of(items, id) {
            color.read(bytes, properties.atoms().map(|atom| (atom.kind, atom.body.clone())));
        }
        return Ok(Layer { codec, columns: 1, rows: 1, cell: size, size, pictures: vec![picture], largest_tile_bytes, color });
    }
    let own = Properties::of(items, id).ok_or(Refusal::Property)?;
    let extents = items.extents(id).ok_or(Refusal::Grid)?;
    let reference = items
        .references
        .iter()
        .find(|reference| reference.kind == code(b"dimg") && reference.from == id)
        .ok_or(Refusal::Grid)?;
    let tiles = &items.targets[reference.to.clone()];
    if tiles.len() > MAXIMUM_TILES {
        return Err(Refusal::Grid);
    }
    let mut data = [0u8; 16];
    let mut length = 0;
    for extent in extents {
        let part = &bytes[extent.clone()];
        let part = &part[..part.len().min(16 - length)];
        data[length..length + part.len()].copy_from_slice(part);
        length += part.len();
    }
    let mut fields = Fields::new(&data[..length], 0..length);
    let version = fields.number(1);
    let flags = fields.number(1);
    let last_row = fields.number(1);
    let last_column = fields.number(1);
    let (Some(0), Some(flags), Some(last_row), Some(last_column)) = (version, flags, last_row, last_column) else {
        return Err(Refusal::Grid);
    };
    let wide = if flags & 1 == 0 { 2 } else { 4 };
    let (Some(width), Some(height)) = (fields.number(wide), fields.number(wide)) else { return Err(Refusal::Grid) };
    if !valid_source(width as i64, height as i64) || tiles.len() as u64 != (last_row + 1) * (last_column + 1) {
        return Err(Refusal::Grid);
    }
    let mut pictures = Vec::with_capacity(tiles.len());
    let mut found: Option<(Codec, (usize, usize))> = None;
    let mut room = bytes.len();
    let mut largest_tile_bytes = 0;
    for &tile in tiles {
        let (codec, size, picture, length) = coded(tile, bytes, items)?;
        if found.is_some_and(|found| found != (codec, size)) {
            return Err(Refusal::Tiles);
        }
        room = room.checked_sub(length).ok_or(Refusal::Tiles)?;
        largest_tile_bytes = largest_tile_bytes.max(length);
        found = Some((codec, size));
        pictures.push(picture);
    }
    let (codec, cell) = found.ok_or(Refusal::Tiles)?;
    let (columns, rows) = (last_column as usize + 1, last_row as usize + 1);
    let (width, height) = (width as usize, height as usize);
    if !covers(width, columns, cell.0)
        || !covers(height, rows, cell.1)
        || (pictures.len() * cell.0 * cell.1) as i64 > 2 * MAXIMUM_SOURCE_PIXELS
    {
        return Err(Refusal::Tiles);
    }
    let mut color = Color::default();
    color.read(bytes, own.atoms().map(|atom| (atom.kind, atom.body.clone())));
    if let Some(properties) = Properties::of(items, tiles[0]) {
        color.read(bytes, properties.atoms().map(|atom| (atom.kind, atom.body.clone())));
    }
    Ok(Layer { codec, columns, rows, cell, size: (width, height), pictures, largest_tile_bytes, color })
}

fn then(turn: [i64; 4], next: [i64; 4]) -> [i64; 4] {
    [
        next[0] * turn[0] + next[1] * turn[2],
        next[0] * turn[1] + next[1] * turn[3],
        next[2] * turn[0] + next[3] * turn[2],
        next[2] * turn[1] + next[3] * turn[3],
    ]
}

fn orientation(turn: [i64; 4]) -> usize {
    TURNS.iter().position(|candidate| *candidate == turn).unwrap_or(0) + 1
}

fn cut(fields: &mut Fields, area: Area, orientation: usize) -> Option<Area> {
    let mut values = [0i64; 8];
    for value in &mut values {
        *value = fields.number(4)? as i64;
    }
    let (across, down) = if orientation > 4 { (area.height, area.width) } else { (area.width, area.height) };
    let horizontal = side(values[0], values[1], values[4], values[5], across)?;
    let vertical = side(values[2], values[3], values[6], values[7], down)?;
    let within = |x: i64, y: i64| {
        let (right, bottom) = (area.width - 1, area.height - 1);
        match orientation {
            2 => (right - x, y),
            3 => (right - x, bottom - y),
            4 => (x, bottom - y),
            5 => (y, x),
            6 => (y, bottom - x),
            7 => (right - y, bottom - x),
            8 => (right - y, x),
            _ => (x, y),
        }
    };
    let first = within(horizontal.0, vertical.0);
    let last = within(horizontal.0 + horizontal.1 - 1, vertical.0 + vertical.1 - 1);
    Some(Area {
        x: area.x + first.0.min(last.0),
        y: area.y + first.1.min(last.1),
        width: (first.0 - last.0).abs() + 1,
        height: (first.1 - last.1).abs() + 1,
    })
}

fn side(length: i64, parts: i64, shift: i64, shift_parts: i64, whole: i64) -> Option<(i64, i64)> {
    if parts <= 0
        || shift_parts <= 0
        || shift_parts > i64::from(i32::MAX)
        || length / parts <= 0
        || length / parts > whole
    {
        return None;
    }
    let kept = length / parts;
    let spare = whole - kept;
    let start = (spare * shift_parts + 2 * i64::from(shift as i32)) / (2 * shift_parts);
    (0..=spare).contains(&start).then_some((start, kept))
}
