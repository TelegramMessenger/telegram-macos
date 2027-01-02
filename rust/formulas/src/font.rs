use std::fmt;
use std::ops::Range;

use path_raster::{cff, uint};

use crate::numbers::{Bounds, least, most};

pub const MAXIMUM_FONT_BYTES: usize = 1 << 20;
const MAXIMUM_STEPS: usize = 1 << 20;
const MAXIMUM_VARIANTS: usize = 1 << 14;
const MAXIMUM_PARTS: usize = 16;
const MAXIMUM_STACK: usize = 48;
const PAGE: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FontError {
    pub table: &'static str,
}

impl fmt::Display for FontError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "the font has no readable table {}", self.table)
    }
}

impl std::error::Error for FontError {}

#[derive(Clone, Copy, Debug)]
pub(crate) enum Constant {
    AxisHeight = 1,
    AccentBaseHeight = 2,
    SubscriptShiftDown = 4,
    SubscriptTopMax = 5,
    SubscriptBaselineDropMin = 6,
    SuperscriptShiftUp = 7,
    SuperscriptBottomMin = 9,
    SuperscriptBaselineDropMax = 10,
    SubSuperscriptGapMin = 11,
    SuperscriptBottomMaxWithSubscript = 12,
    SpaceAfterScript = 13,
    UpperLimitGapMin = 14,
    UpperLimitBaselineRiseMin = 15,
    LowerLimitGapMin = 16,
    LowerLimitBaselineDropMin = 17,
    StackTopShiftUp = 18,
    StackTopDisplayStyleShiftUp = 19,
    StackBottomShiftDown = 20,
    StackBottomDisplayStyleShiftDown = 21,
    StackGapMin = 22,
    StackDisplayStyleGapMin = 23,
    FractionNumeratorShiftUp = 28,
    FractionNumeratorDisplayStyleShiftUp = 29,
    FractionDenominatorShiftDown = 30,
    FractionDenominatorDisplayStyleShiftDown = 31,
    FractionNumeratorGapMin = 32,
    FractionNumDisplayStyleGapMin = 33,
    FractionRuleThickness = 34,
    FractionDenominatorGapMin = 35,
    FractionDenomDisplayStyleGapMin = 36,
    OverbarVerticalGap = 39,
    OverbarRuleThickness = 40,
    OverbarExtraAscender = 41,
    UnderbarVerticalGap = 42,
    UnderbarRuleThickness = 43,
    UnderbarExtraDescender = 44,
    RadicalVerticalGap = 45,
    RadicalDisplayStyleVerticalGap = 46,
    RadicalRuleThickness = 47,
    RadicalExtraAscender = 48,
    RadicalKernBeforeDegree = 49,
    RadicalKernAfterDegree = 50,
}

const CONSTANTS: usize = 51;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Part {
    pub glyph: u16,
    pub start_connector: u16,
    pub end_connector: u16,
    pub advance: u16,
    pub repeats: bool,
}

#[derive(Clone, Copy, Debug)]
struct Entry {
    glyph: u16,
    start: u16,
    end: u16,
}

impl Entry {
    fn find(entries: &[Self], glyph: u16) -> Option<Range<usize>> {
        let index = entries.binary_search_by_key(&glyph, |entry| entry.glyph).ok()?;
        Some(entries[index].start.into()..entries[index].end.into())
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Glyph {
    pub bounds: Bounds,
    pub advance: u16,
    pub italic: i16,
    pub top_accent: Option<i16>,
}

#[derive(Clone, Debug)]
pub struct Font {
    pub(crate) units_per_em: f64,
    pub(crate) script_scale: f64,
    pub(crate) script_of_script_scale: f64,
    pub(crate) degree_raise: f64,
    pub(crate) connector_overlap: u16,
    pub(crate) has_control_boxes: bool,
    script_primes: [u16; 3],
    constants: [i16; CONSTANTS],
    pages: Vec<u16>,
    characters: Vec<u16>,
    pub(crate) glyphs: Vec<Glyph>,
    taller: Vec<Entry>,
    wider: Vec<Entry>,
    variants: Vec<u16>,
    assemblies: Vec<Entry>,
    wide_assemblies: Vec<Entry>,
    parts: Vec<Part>,
}

impl Font {
    pub fn read(bytes: &[u8]) -> Result<Self, FontError> {
        Self::read_with(bytes, false)
    }

    pub fn read_with_control_boxes(bytes: &[u8]) -> Result<Self, FontError> {
        Self::read_with(bytes, true)
    }

    fn read_with(bytes: &[u8], has_control_boxes: bool) -> Result<Self, FontError> {
        if bytes.len() > MAXIMUM_FONT_BYTES {
            return Err(FontError { table: "directory" });
        }
        let file = File { bytes };
        let table = |tag: &'static str| file.table(tag.as_bytes()).ok_or(FontError { table: tag });
        let read = |tag: &'static str, at: usize| file.unsigned(at).ok_or(FontError { table: tag });
        let units_per_em = read("head", table("head")? + 18)?;
        if units_per_em == 0 {
            return Err(FontError { table: "head" });
        }
        let count = usize::from(read("maxp", table("maxp")? + 4)?);
        let advances = file.advances(table("hhea")?, table("hmtx")?, count).ok_or(FontError { table: "hmtx" })?;
        let (pages, characters) = file.characters(table("cmap")?, count).ok_or(FontError { table: "cmap" })?;
        let boxes = Outlines::new(bytes, table("CFF ")?)
            .and_then(|outlines| outlines.boxes(count, has_control_boxes))
            .ok_or(FontError { table: "CFF " })?;
        let glyphs = advances
            .into_iter()
            .zip(boxes)
            .map(|(advance, bounds)| Glyph { bounds, advance, italic: 0, top_accent: None })
            .collect();
        let mut font = Self {
            units_per_em: units_per_em.into(),
            script_scale: 0.0,
            script_of_script_scale: 0.0,
            degree_raise: 0.0,
            connector_overlap: 0,
            has_control_boxes,
            script_primes: [0; 3],
            constants: [0; CONSTANTS],
            pages,
            characters,
            glyphs,
            taller: Vec::new(),
            wider: Vec::new(),
            variants: Vec::new(),
            assemblies: Vec::new(),
            wide_assemblies: Vec::new(),
            parts: Vec::new(),
        };
        font.read_math(file, table("MATH")?).ok_or(FontError { table: "MATH" })?;
        if let Some(substitutions) = file.table(b"GSUB") {
            font.script_primes = ['\u{2032}', '\u{2033}', '\u{2034}']
                .map(|prime| file.script_form(substitutions, font.glyph_of(prime), count).unwrap_or(0));
        }
        Ok(font)
    }

    pub fn units_per_em(&self) -> f64 {
        self.units_per_em
    }

    pub(crate) fn constant(&self, constant: Constant) -> i16 {
        self.constants[constant as usize]
    }

    pub(crate) fn glyph_of(&self, character: char) -> u16 {
        let code = character as usize;
        let page = self.pages.get(code / PAGE).copied().unwrap_or(0);
        self.characters[usize::from(page) * PAGE + code % PAGE]
    }

    /// The glyph that the font draws for a prime in a script, if it has its own one.
    pub(crate) fn script_prime(&self, character: char) -> Option<u16> {
        let index = u32::from(character).checked_sub(0x2032)?;
        self.script_primes.get(index as usize).copied().filter(|glyph| *glyph != 0)
    }

    pub(crate) fn glyph_of_cluster(&self, cluster: &str) -> u16 {
        let mut glyphs = cluster.chars().map(|character| self.glyph_of(character));
        let first = glyphs.next().unwrap_or(0);
        if glyphs.any(|glyph| glyph == 0) { 0 } else { first }
    }

    pub(crate) fn glyph(&self, glyph: u16) -> &Glyph {
        &self.glyphs[usize::from(glyph)]
    }

    pub(crate) fn taller(&self, glyph: u16) -> &[u16] {
        Entry::find(&self.taller, glyph).map_or(&[], |range| &self.variants[range])
    }

    pub(crate) fn taller_or_same<'a>(&'a self, glyph: &'a u16) -> &'a [u16] {
        Some(self.taller(*glyph)).filter(|variants| !variants.is_empty()).unwrap_or(std::slice::from_ref(glyph))
    }

    pub(crate) fn wider_or_same<'a>(&'a self, glyph: &'a u16) -> &'a [u16] {
        Some(self.wider(*glyph)).filter(|variants| !variants.is_empty()).unwrap_or(std::slice::from_ref(glyph))
    }

    pub(crate) fn wider(&self, glyph: u16) -> &[u16] {
        Entry::find(&self.wider, glyph).map_or(&[], |range| &self.variants[range])
    }

    pub(crate) fn parts(&self, glyph: u16) -> &[Part] {
        Entry::find(&self.assemblies, glyph).map_or(&[], |range| &self.parts[range])
    }

    pub(crate) fn wide_parts(&self, glyph: u16) -> &[Part] {
        Entry::find(&self.wide_assemblies, glyph).map_or(&[], |range| &self.parts[range])
    }

    fn read_math(&mut self, file: File<'_>, table: usize) -> Option<()> {
        let [constants, glyphs, variants] = [4, 6, 8].map(|at| Some(table + usize::from(file.unsigned(table + at)?)));
        let constants = constants?;
        self.script_scale = f64::from(file.signed(constants)?) / 100.0;
        self.script_of_script_scale = f64::from(file.signed(constants + 2)?) / 100.0;
        for (index, constant) in self.constants.iter_mut().enumerate() {
            *constant = file.signed(constants + 8 + index * 4)?;
        }
        self.degree_raise = f64::from(file.signed(constants + 8 + CONSTANTS * 4)?) / 100.0;
        self.read_glyph_values(file, glyphs?)?;
        self.read_variants(file, variants?)
    }

    fn read_glyph_values(&mut self, file: File<'_>, table: usize) -> Option<()> {
        for (at, is_italic) in [(0, true), (2, false)] {
            let values = table + usize::from(file.unsigned(table + at)?);
            let coverage = values + usize::from(file.unsigned(values)?);
            let count = usize::from(file.unsigned(values + 2)?);
            for (index, glyph) in file.covered(coverage, self.glyphs.len(), count)?.into_iter().enumerate() {
                let value = file.signed(values + 4 + index * 4)?;
                let glyph = &mut self.glyphs[usize::from(glyph)];
                if is_italic { glyph.italic = value } else { glyph.top_accent = Some(value) }
            }
        }
        Some(())
    }

    fn read_variants(&mut self, file: File<'_>, table: usize) -> Option<()> {
        self.connector_overlap = file.unsigned(table)?;
        let taller = usize::from(file.unsigned(table + 6)?);
        let wider = usize::from(file.unsigned(table + 8)?);
        for (at, count, skipped) in [(2, taller, 0), (4, wider, taller)] {
            if count == 0 {
                continue;
            }
            let coverage = table + usize::from(file.unsigned(table + at)?);
            for (index, glyph) in file.covered(coverage, self.glyphs.len(), count)?.into_iter().enumerate() {
                let construction = table + usize::from(file.unsigned(table + 10 + (skipped + index) * 2)?);
                let start = self.variants.len();
                for variant in 0..usize::from(file.unsigned(construction + 2)?) {
                    let glyph = file.glyph(construction + 4 + variant * 4, self.glyphs.len())?;
                    self.variants.push(glyph);
                }
                let entry = Entry { glyph, start: start as u16, end: self.variants.len() as u16 };
                if self.variants.len() > MAXIMUM_VARIANTS {
                    return None;
                }
                let assembly = self.read_parts(file, construction, glyph)?;
                if at == 2 {
                    self.taller.push(entry);
                    self.assemblies.extend(assembly);
                } else {
                    self.wider.push(entry);
                    self.wide_assemblies.extend(assembly);
                }
            }
        }
        Some(())
    }

    fn read_parts(&mut self, file: File<'_>, construction: usize, glyph: u16) -> Option<Option<Entry>> {
        let assembly = match file.unsigned(construction)? {
            0 => return Some(None),
            offset => construction + usize::from(offset),
        };
        let count = usize::from(file.unsigned(assembly + 4)?);
        let start = self.parts.len();
        if count > MAXIMUM_PARTS || start + count > MAXIMUM_VARIANTS {
            return None;
        }
        for part in 0..count {
            let at = assembly + 6 + part * 10;
            self.parts.push(Part {
                glyph: file.glyph(at, self.glyphs.len())?,
                start_connector: file.unsigned(at + 2)?,
                end_connector: file.unsigned(at + 4)?,
                advance: file.unsigned(at + 6)?,
                repeats: file.unsigned(at + 8)? & 1 != 0,
            });
        }
        Some(Some(Entry { glyph, start: start as u16, end: self.parts.len() as u16 }))
    }
}

#[derive(Clone, Copy)]
struct File<'a> {
    bytes: &'a [u8],
}

impl File<'_> {
    fn unsigned(self, at: usize) -> Option<u16> {
        uint(self.bytes, at, 2).map(|value| value as u16)
    }

    fn signed(self, at: usize) -> Option<i16> {
        self.unsigned(at).map(|value| value as i16)
    }

    fn glyph(self, at: usize, count: usize) -> Option<u16> {
        self.unsigned(at).filter(|glyph| usize::from(*glyph) < count)
    }

    fn table(self, tag: &[u8]) -> Option<usize> {
        let count = usize::from(self.unsigned(4)?);
        let record = (0..count).map(|record| 12 + record * 16).find(|at| self.bytes.get(*at..at + 4) == Some(tag))?;
        uint(self.bytes, record + 8, 4).filter(|offset| *offset < self.bytes.len())
    }

    fn advances(self, header: usize, metrics: usize, count: usize) -> Option<Vec<u16>> {
        let last = usize::from(self.unsigned(header + 34)?).checked_sub(1)?;
        (0..count).map(|glyph| self.unsigned(metrics + glyph.min(last) * 4)).collect()
    }

    fn characters(self, table: usize, count: usize) -> Option<(Vec<u16>, Vec<u16>)> {
        let tables = usize::from(self.unsigned(table + 2)?);
        let groups = (0..tables)
            .filter_map(|record| uint(self.bytes, table + 8 + record * 8, 4))
            .map(|offset| table + offset)
            .find(|at| self.unsigned(*at) == Some(12))?;
        let mut pages = Vec::new();
        let mut characters = vec![0; PAGE];
        let mut next = 0;
        for group in 0..uint(self.bytes, groups + 12, 4)? {
            let at = groups + 16 + group * 12;
            let [first, last, glyph] = [0, 4, 8].map(|part| uint(self.bytes, at + part, 4));
            let (first, last, glyph) = (first?, last?, glyph?);
            if first < next || last < first || last > 0x10FFFF || glyph + (last - first) >= count {
                return None;
            }
            for (index, code) in (first..=last).enumerate() {
                if pages.len() <= code / PAGE {
                    pages.resize(code / PAGE + 1, 0);
                }
                let page = &mut pages[code / PAGE];
                if *page == 0 {
                    *page = (characters.len() / PAGE) as u16;
                    characters.resize(characters.len() + PAGE, 0);
                }
                characters[usize::from(*page) * PAGE + code % PAGE] = (glyph + index) as u16;
            }
            next = last + 1;
        }
        Some((pages, characters))
    }

    fn script_form(self, table: usize, glyph: u16, glyphs: usize) -> Option<u16> {
        let offset = |from: usize, at: usize| self.unsigned(at).map(|offset| from + usize::from(offset));
        let [features, lookups] = [offset(table, table + 6)?, offset(table, table + 8)?];
        let feature = (0..usize::from(self.unsigned(features)?))
            .map(|record| features + 2 + record * 6)
            .find(|at| self.bytes.get(*at..at + 4) == Some(b"ssty"))?;
        let feature = offset(features, feature + 4)?;
        for used in 0..usize::from(self.unsigned(feature + 2)?) {
            let index = usize::from(self.unsigned(feature + 4 + used * 2)?);
            let lookup = offset(lookups, lookups + 2 + index * 2)?;
            for part in 0..usize::from(self.unsigned(lookup + 4)?) {
                let mut at = offset(lookup, lookup + 6 + part * 2)?;
                let mut kind = self.unsigned(lookup)?;
                if kind == 7 {
                    kind = self.unsigned(at + 2)?;
                    at += uint(self.bytes, at + 4, 4)?;
                }
                if kind != 3 {
                    continue;
                }
                let sets = usize::from(self.unsigned(at + 4)?);
                let covered = self.covered(offset(at, at + 2)?, glyphs, sets)?;
                if let Ok(found) = covered.binary_search(&glyph) {
                    return self.glyph(offset(at, at + 6 + found * 2)? + 2, glyphs);
                }
            }
        }
        None
    }

    fn covered(self, table: usize, glyphs: usize, count: usize) -> Option<Vec<u16>> {
        let records = usize::from(self.unsigned(table + 2)?);
        let mut covered = Vec::with_capacity(count.min(glyphs));
        let mut next = 0;
        for record in 0..records {
            let (first, last) = match self.unsigned(table)? {
                1 => self.unsigned(table + 4 + record * 2).map(|glyph| (glyph, glyph))?,
                2 => {
                    let at = table + 4 + record * 6;
                    if usize::from(self.unsigned(at + 4)?) != covered.len() {
                        return None;
                    }
                    (self.unsigned(at)?, self.unsigned(at + 2)?)
                }
                _ => return None,
            };
            if usize::from(first) < next || last < first || usize::from(last) >= glyphs {
                return None;
            }
            covered.extend(first..=last);
            next = usize::from(last) + 1;
        }
        (covered.len() == count).then_some(covered)
    }
}

struct Outlines<'a> {
    bytes: &'a [u8],
    letters: Vec<Range<usize>>,
    subroutines: Vec<Range<usize>>,
}

impl<'a> Outlines<'a> {
    fn new(bytes: &'a [u8], start: usize) -> Option<Self> {
        let index = |at: usize| cff::index(bytes, at, |_| true, |range| (range.end <= bytes.len()).then_some(range));
        let dictionary = |range: Range<usize>| {
            let operand = |key: u8, at: &mut usize| cff::integer(bytes, key, at, None);
            cff::dictionary(bytes, range, false, usize::MAX, operand)
        };
        let offset = |value: Option<&i32>| usize::try_from(*value?).ok()?.checked_add(start);
        let (_, names_end) = index(start + uint(bytes, start + 2, 1)?)?;
        let (tops, _) = index(names_end)?;
        let top = dictionary(tops.into_iter().next()?)?;
        let (letters, _) = index(offset(top.get(&17)?.last())?)?;
        let [size, private] = top.get(&18)?[..] else { return None };
        let private = offset(Some(&private))?;
        let area = private..private.checked_add(usize::try_from(size).ok()?).filter(|end| *end <= bytes.len())?;
        let local = usize::try_from(*dictionary(area)?.get(&19)?.last()?).ok()?;
        let (subroutines, _) = index(private.checked_add(local)?)?;
        Some(Self { bytes, letters, subroutines })
    }

    fn boxes(&self, count: usize, has_control_boxes: bool) -> Option<Vec<Bounds>> {
        let mut steps = 0;
        let boxes = self.letters.iter().map(|letter| {
            let mut pen =
                Pen { stack: [0; MAXIMUM_STACK], count: 0, path: Path { has_control_boxes, ..Path::default() } };
            self.run(letter.clone(), &mut pen, 0, &mut steps)?;
            Some(pen.path.bounds)
        });
        boxes.collect::<Option<Vec<_>>>().filter(|boxes| boxes.len() == count)
    }

    fn run(&self, range: Range<usize>, pen: &mut Pen, depth: usize, steps: &mut usize) -> Option<()> {
        if depth > 10 {
            return None;
        }
        let mut bytes = self.bytes[range].iter();
        while let Some(&command) = bytes.next() {
            *steps += 1;
            if *steps > MAXIMUM_STEPS {
                return None;
            }
            match command {
                28 | 32..=254 => {
                    let first = i32::from(command);
                    let mut next = || bytes.next().map(|byte| i32::from(*byte));
                    *pen.stack.get_mut(pen.count)? = match command {
                        28 => i32::from(next()? as i8) << 8 | next()?,
                        29..=246 => first - 139,
                        247..=250 => (first - 247) * 256 + 108 + next()?,
                        _ => (251 - first) * 256 - 108 - next()?,
                    };
                    pen.count += 1;
                }
                10 => {
                    pen.count = pen.count.checked_sub(1)?;
                    let number = pen.stack[pen.count].checked_add(cff::bias(self.subroutines.len()))?;
                    let subroutine = self.subroutines.get(usize::try_from(number).ok()?)?;
                    self.run(subroutine.clone(), pen, depth + 1, steps)?;
                }
                11 | 14 => return Some(()),
                _ => pen.draw(command)?,
            }
        }
        None
    }
}

struct Pen {
    stack: [i32; MAXIMUM_STACK],
    count: usize,
    path: Path,
}

impl Pen {
    fn draw(&mut self, command: u8) -> Option<()> {
        let (stack, path) = (self.stack.get(..self.count)?, &mut self.path);
        let count = stack.len();
        match (command, stack) {
            (4, [.., dy]) => path.move_by(0, *dy),
            (21, [.., dx, dy]) => path.move_by(*dx, *dy),
            (22, [.., dx]) => path.move_by(*dx, 0),
            (5, _) if count.is_multiple_of(2) => cff::lines(command, stack, |step| path.line(step)),
            (6 | 7, _) => cff::lines(command, stack, |step| path.line(step)),
            (8, _) if count.is_multiple_of(6) => stack.as_chunks().0.iter().for_each(|steps| path.curve(*steps)),
            (30 | 31, _) if count % 4 < 2 => cff::alternating_curves(command, stack, |steps| path.curve(steps)),
            _ => return None,
        }
        self.count = 0;
        Some(())
    }
}

#[derive(Default)]
struct Path {
    has_control_boxes: bool,
    bounds: Bounds,
    x: i64,
    y: i64,
}

impl Path {
    fn move_by(&mut self, dx: i32, dy: i32) {
        self.x += i64::from(dx);
        self.y += i64::from(dy);
    }

    fn line(&mut self, [dx, dy]: [i32; 2]) {
        let bounds = Bounds {
            x: self.x as f64 + f64::from(dx.min(0)),
            y: self.y as f64 + f64::from(dy.min(0)),
            width: f64::from(dx.unsigned_abs()),
            height: f64::from(dy.unsigned_abs()),
        };
        self.bounds = self.bounds.joined(bounds);
        self.move_by(dx, dy);
    }

    fn curve(&mut self, steps: [i32; 6]) {
        let [dx1, dy1, dx2, dy2, dx3, dy3] = steps.map(i64::from);
        let span = if self.has_control_boxes { control_span } else { span };
        let (left, right) = span(self.x, dx1, dx2, dx3);
        let (bottom, top) = span(self.y, dy1, dy2, dy3);
        self.bounds = self.bounds.joined(Bounds { x: left, y: bottom, width: right - left, height: top - bottom });
        self.x += dx1 + dx2 + dx3;
        self.y += dy1 + dy2 + dy3;
    }
}

fn control_span(start: i64, first: i64, second: i64, third: i64) -> (f64, f64) {
    let points = [start, start + first, start + first + second, start + first + second + third];
    points.iter().fold((f64::INFINITY, f64::NEG_INFINITY), |(low, high), point| {
        (least(low, *point as f64), most(high, *point as f64))
    })
}

fn span(start: i64, first: i64, second: i64, third: i64) -> (f64, f64) {
    if ((first | second | third) >= 0) | ((-first | -second | -third) >= 0) {
        let last = first + second + third;
        return ((start + last.min(0)) as f64, (start + last.max(0)) as f64);
    }
    turning_span(start, first, second, third)
}

fn turning_span(start: i64, first: i64, second: i64, third: i64) -> (f64, f64) {
    let a = (first - 2 * second + third) as f64;
    let b = (first - second) as f64;
    let c = first as f64;
    let root = (b * b - a * c).sqrt();
    let end = (first + second + third) as f64;
    let (mut low, mut high) = (least(0.0, end), most(0.0, end));
    let mut turn = |t: f64| {
        if t > 0.0 && t < 1.0 {
            let offset = t * (3.0 * c + t * (a * t - 3.0 * b));
            low = least(low, offset);
            high = most(high, offset);
        }
    };
    if a == 0.0 {
        turn(c / (2.0 * b));
    } else {
        turn((b + root) / a);
        turn((b - root) / a);
    }
    (start as f64 + low, start as f64 + high)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_curve_in_one_direction_needs_no_root() {
        let bits = |(low, high): (f64, f64)| (low.to_bits(), high.to_bits());
        let same = |start, first, second, third| {
            let steps = (start, first, second, third);
            assert_eq!(
                bits(span(start, first, second, third)),
                bits(turning_span(start, first, second, third)),
                "{steps:?}"
            );
        };
        for steps in 0..29_791 {
            let [first, second, third] = [steps % 31, steps / 31 % 31, steps / 961].map(|step| step - 15);
            same(steps % 7 - 3, first, second, third);
        }
        let mut state = 1u64;
        let mut below = |limit: u64| {
            state = state.wrapping_mul(0x5851_F42D_4C95_7F2D).wrapping_add(0x1405_7B7E_F767_814F);
            ((state >> 33) % limit) as i64
        };
        for _ in 0..200_000 {
            let mut step = || {
                let limit = 1 << below(16);
                [below(limit), 0, 1, 32_768][below(16).min(3) as usize]
            };
            let (first, second, third) = (step(), step(), step());
            same(0, first, second, third);
            same(1 << 40, -first, -second, -third);
            same(-7, first, -second, third);
        }
    }

    #[test]
    fn numbers_are_the_ones_of_the_shared_reader() {
        for first in (32..=254).chain([28]) {
            for next in 0..=255 {
                let bytes = [first, next, 7, 22, 14];
                let mut at = 1;
                let number = cff::integer(&bytes, first, &mut at, None).unwrap();
                let bytes = [&bytes[..at], &bytes[3..]].concat();
                let outlines = Outlines { bytes: &bytes, letters: Vec::new(), subroutines: Vec::new() };
                let mut pen = Pen { stack: [0; MAXIMUM_STACK], count: 0, path: Path::default() };
                assert_eq!(outlines.run(0..bytes.len(), &mut pen, 0, &mut 0), Some(()));
                assert_eq!(pen.path.x, i64::from(number));
                assert_eq!(outlines.run(0..at - 1, &mut pen, 0, &mut 0), None);
            }
        }
    }
}
