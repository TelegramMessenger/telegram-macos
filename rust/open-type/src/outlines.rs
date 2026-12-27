use crate::face::Face;
use path_raster::{CharacterMap, Contours, Outlines as RasterOutlines, uint};
use std::ops::Range;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct GlyphOutline {
    points: Vec<[f32; 2]>,
    starts: Vec<usize>,
}

impl GlyphOutline {
    pub fn new() -> Self {
        Self { points: Vec::new(), starts: vec![0] }
    }

    pub fn clear(&mut self) {
        self.points.clear();
        self.starts.clear();
        self.starts.push(0);
    }

    pub fn len(&self) -> usize {
        self.starts.len().saturating_sub(1)
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn points(&self) -> &[[f32; 2]] {
        &self.points
    }

    pub fn iter(&self) -> impl Iterator<Item = &[[f32; 2]]> {
        self.starts.windows(2).map(|window| &self.points[window[0]..window[1]])
    }

    pub fn to_vecs(&self) -> Vec<Vec<[f32; 2]>> {
        self.iter().map(|contour| contour.to_vec()).collect()
    }
}

#[derive(Clone, Debug)]
pub struct Outlines<'a> {
    ascent: f32,
    descent: f32,
    x_height: f32,
    units_per_em: f32,
    glyphs: usize,
    metrics: usize,
    advances: &'a [u8],
    characters: CharacterMap<'a>,
    kerning: Option<&'a [u8]>,
    outlines: RasterOutlines<'a>,
    bytes: &'a [u8],
    glyf: Option<(usize, usize)>,
}

impl<'a> Outlines<'a> {
    pub fn new(face: &Face<'a>) -> Option<Self> {
        let head = face.table(b"head")?;
        let units = uint(head, 18, 2).filter(|&u| u > 0)?;
        let format = uint(head, 50, 2)?;
        let glyphs = face.table(b"maxp").and_then(|maxp| uint(maxp, 4, 2)).filter(|&g| g > 0)?;
        let line = face.table(b"hhea")?;
        let ascent_raw = uint(line, 4, 2)?;
        let descent_raw = uint(line, 6, 2)?;
        let metrics = uint(line, 34, 2).filter(|&m| m > 0)?;
        let advances = face.table(b"hmtx")?;
        let characters = face.table(b"cmap").and_then(select_character_map)?;
        let locations = face.table(b"loca")?;
        let kerning = face.table(b"kern");
        let units_per_em = units as f32;
        let ascent = signed(ascent_raw) / units_per_em;
        let descent = -signed(descent_raw) / units_per_em;
        let outlines = RasterOutlines {
            locations,
            has_long_locations: format != 0,
            glyphs,
            units_per_em: units as f64,
            size: None,
        };
        let mut this = Self {
            ascent,
            descent,
            x_height: 0.0,
            units_per_em,
            glyphs,
            metrics,
            advances,
            characters,
            kerning,
            outlines,
            bytes: face.raw_bytes(),
            glyf: face.table_bounds(b"glyf"),
        };
        let traits = face.table(b"OS/2");
        let height = traits
            .and_then(|t| uint(t, 0, 2))
            .and_then(|version| if version > 1 { traits.and_then(|t| uint(t, 86, 2)) } else { None })
            .unwrap_or(0);
        this.x_height = if height > 0 {
            signed(height) / units_per_em
        } else if let Some(glyph) = this.glyph('x') {
            let mut contours = Contours::new();
            let mut room = RasterOutlines::MOST_STEPS;
            let is_whole =
                this.outlines.outline(glyph, &mut room, &mut contours, |start, count| this.glyf_part(start, count));
            if is_whole {
                contours.points().iter().fold(0.0_f32, |acc, point| {
                    let y = point[1] as f32;
                    if y > acc { y } else { acc }
                })
            } else {
                0.0
            }
        } else {
            0.0
        };
        Some(this)
    }

    pub fn ascent(&self) -> f32 {
        self.ascent
    }

    pub fn descent(&self) -> f32 {
        self.descent
    }

    pub fn x_height(&self) -> f32 {
        self.x_height
    }

    pub fn glyph_count(&self) -> usize {
        self.glyphs
    }

    pub fn glyph(&self, scalar: char) -> Option<usize> {
        self.characters.glyph(scalar as usize).filter(|&g| g < self.glyphs)
    }

    pub fn advance(&self, glyph: usize) -> f32 {
        let index = glyph.min(self.metrics - 1);
        uint(self.advances, index * 4, 2).unwrap_or(0) as f32 / self.units_per_em
    }

    pub fn kerning(&self, first: usize, second: usize) -> f32 {
        let Some(file) = self.kerning else { return 0.0 };
        if uint(file, 0, 2) != Some(0) {
            return 0.0;
        }
        let Some(count) = uint(file, 2, 2) else { return 0.0 };
        let pair = (first << 16) | second;
        let mut start = 4usize;
        for _ in 0..count.min(8) {
            let (Some(size), Some(kind), Some(pairs)) = (
                start.checked_add(2).and_then(|at| uint(file, at, 2)),
                start.checked_add(4).and_then(|at| uint(file, at, 2)),
                start.checked_add(6).and_then(|at| uint(file, at, 2)),
            ) else {
                break;
            };
            if kind == 1
                && let Some(entries_start) = start.checked_add(14)
            {
                let index = first_index(pairs, |slot| {
                    entries_start.checked_add(slot * 6).and_then(|at| uint(file, at, 4)).unwrap_or(usize::MAX) >= pair
                });
                if let Some(at) = entries_start.checked_add(index * 6)
                    && uint(file, at, 4) == Some(pair)
                    && let Some(value) = at.checked_add(4).and_then(|pos| uint(file, pos, 2))
                {
                    return signed(value) / self.units_per_em;
                }
            }
            let Some(next) = start.checked_add(size.max(6)) else { break };
            start = next;
        }
        0.0
    }

    pub fn outline_into(&self, glyph: usize, scratch: &mut Contours, out: &mut GlyphOutline) {
        scratch.clear();
        out.clear();
        let mut room = RasterOutlines::MOST_STEPS;
        let is_whole = self.outlines.outline(glyph, &mut room, scratch, |start, count| self.glyf_part(start, count));
        if !is_whole {
            return;
        }
        out.points.reserve(scratch.points().len());
        out.starts.reserve(scratch.len());
        for contour in scratch.iter() {
            for point in contour {
                out.points.push([point[0] as f32, point[1] as f32]);
            }
            out.starts.push(out.points.len());
        }
    }

    pub fn outline(&self, glyph: usize) -> Vec<Vec<[f32; 2]>> {
        let mut scratch = Contours::new();
        let mut room = RasterOutlines::MOST_STEPS;
        let is_whole =
            self.outlines.outline(glyph, &mut room, &mut scratch, |start, count| self.glyf_part(start, count));
        if !is_whole {
            return Vec::new();
        }
        scratch.iter().map(|contour| contour.iter().map(|p| [p[0] as f32, p[1] as f32]).collect()).collect()
    }

    fn glyf_part(&self, start: usize, count: usize) -> Option<&'a [u8]> {
        let (offset, length) = self.glyf?;
        if count == 0 || start > length.checked_sub(count)? {
            return None;
        }
        let begin = offset.checked_add(start)?;
        let end = begin.checked_add(count)?;
        self.bytes.get(begin..end)
    }
}

fn signed(value: usize) -> f32 {
    f32::from(value as u16 as i16)
}

fn first_index(count: usize, is_after: impl Fn(usize) -> bool) -> usize {
    let (mut low, mut high) = (0, count);
    while low < high {
        let middle = (low + high) / 2;
        if is_after(middle) {
            high = middle;
        } else {
            low = middle + 1;
        }
    }
    low
}

fn select_character_map(file: &[u8]) -> Option<CharacterMap<'_>> {
    let count = uint(file, 2, 2).unwrap_or(0);
    let mut starts = Vec::new();
    for index in 0..count {
        let kind = uint(file, 4 + index * 8, 4).unwrap_or(0x1_0000);
        if (kind < 0x1_0000 || kind == 0x3_0001 || kind == 0x3_000A)
            && let Some(offset) = uint(file, 8 + index * 8, 4)
        {
            starts.push(offset);
        }
    }
    let start = [12, 4]
        .into_iter()
        .find_map(|format| starts.iter().copied().find(|&offset| uint(file, offset, 2) == Some(format)))?;
    file.get(start..).map(CharacterMap::new)
}

#[derive(Clone, Debug)]
pub struct OwnedOutlines {
    bytes: Vec<u8>,
    ascent: f32,
    descent: f32,
    x_height: f32,
    units_per_em: f32,
    glyphs: usize,
    metrics: usize,
    advances: Range<usize>,
    cmap: Range<usize>,
    loca: Range<usize>,
    has_long_locations: bool,
    kerning: Option<Range<usize>>,
    glyf: Option<(usize, usize)>,
}

impl OwnedOutlines {
    pub fn new(bytes: Vec<u8>) -> Option<Self> {
        let (
            ascent,
            descent,
            x_height,
            units_per_em,
            glyphs,
            metrics,
            advances,
            cmap,
            loca,
            has_long_locations,
            kerning,
            glyf,
        ) = {
            let faces = Face::faces(&bytes);
            let face = faces.first()?;
            let outlines = Outlines::new(face)?;
            let range = |tag: &[u8; 4]| -> Option<Range<usize>> {
                let (offset, length) = face.table_bounds(tag)?;
                if length == 0 || length > crate::face::MAXIMUM_TABLE_BYTES {
                    return None;
                }
                let end = offset.checked_add(length)?;
                (end <= bytes.len()).then_some(offset..end)
            };
            let advances = range(b"hmtx")?;
            let cmap_table = range(b"cmap")?;
            let cmap_slice = &bytes[cmap_table.clone()];
            let cmap_offset = select_character_map_offset(cmap_slice)?;
            let cmap = cmap_table.start + cmap_offset..cmap_table.end;
            let loca = range(b"loca")?;
            let kerning = range(b"kern");
            (
                outlines.ascent,
                outlines.descent,
                outlines.x_height,
                outlines.units_per_em,
                outlines.glyphs,
                outlines.metrics,
                advances,
                cmap,
                loca,
                outlines.outlines.has_long_locations,
                kerning,
                outlines.glyf,
            )
        };
        Some(Self {
            bytes,
            ascent,
            descent,
            x_height,
            units_per_em,
            glyphs,
            metrics,
            advances,
            cmap,
            loca,
            has_long_locations,
            kerning,
            glyf,
        })
    }

    fn view(&self) -> Outlines<'_> {
        Outlines {
            ascent: self.ascent,
            descent: self.descent,
            x_height: self.x_height,
            units_per_em: self.units_per_em,
            glyphs: self.glyphs,
            metrics: self.metrics,
            advances: &self.bytes[self.advances.clone()],
            characters: CharacterMap::new(&self.bytes[self.cmap.clone()]),
            kerning: self.kerning.clone().map(|range| &self.bytes[range]),
            outlines: RasterOutlines {
                locations: &self.bytes[self.loca.clone()],
                has_long_locations: self.has_long_locations,
                glyphs: self.glyphs,
                units_per_em: self.units_per_em as f64,
                size: None,
            },
            bytes: &self.bytes,
            glyf: self.glyf,
        }
    }

    pub fn ascent(&self) -> f32 {
        self.ascent
    }

    pub fn descent(&self) -> f32 {
        self.descent
    }

    pub fn x_height(&self) -> f32 {
        self.x_height
    }

    pub fn glyph(&self, scalar: char) -> Option<usize> {
        self.view().glyph(scalar)
    }

    pub fn advance(&self, glyph: usize) -> f32 {
        self.view().advance(glyph)
    }

    pub fn kerning(&self, first: usize, second: usize) -> f32 {
        self.view().kerning(first, second)
    }

    pub fn outline(&self, glyph: usize) -> Vec<Vec<[f32; 2]>> {
        self.view().outline(glyph)
    }
}

fn select_character_map_offset(file: &[u8]) -> Option<usize> {
    let count = uint(file, 2, 2).unwrap_or(0);
    let mut starts = Vec::new();
    for index in 0..count {
        let kind = uint(file, 4 + index * 8, 4).unwrap_or(0x1_0000);
        if (kind < 0x1_0000 || kind == 0x3_0001 || kind == 0x3_000A)
            && let Some(offset) = uint(file, 8 + index * 8, 4)
        {
            starts.push(offset);
        }
    }
    [12, 4]
        .into_iter()
        .find_map(|format| starts.iter().copied().find(|&offset| uint(file, offset, 2) == Some(format)))
        .filter(|&start| start <= file.len())
}
