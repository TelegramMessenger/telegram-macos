pub mod cmap;
mod compact;
mod truetype;
mod type1;

use crate::{
    Bytes, Dict, File, Object, Stream,
    budget::{Budget, Hold},
    matrix::Matrix,
    names::{DINGBATS, GLYPHS, MAC, SYMBOL, WINDOWS, dingbat, windows_order},
};
use cmap::CharacterMap;
use compact::Compact;
use path_raster::{Contours, Point};
use std::{borrow::Cow, collections::HashMap, rc::Rc};
use truetype::{Fallback, TrueType};
use type1::Type1;

const CACHE_SIZE: usize = 1 << 14;
const CACHE_POINTS: usize = 1 << 18;

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum Family {
    Sans,
    Serif,
    Mono,
}

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub struct Style {
    pub family: Family,
    pub bold: bool,
    pub italic: bool,
}

impl Style {
    fn select(name: &str, flags: i64) -> Self {
        let has = |words: &[&str]| words.iter().any(|word| name.contains(word));
        let fixed = flags & 1 != 0 && !has(&["arial", "helvetica", "times"]);
        let family = if fixed || has(&["courier", "mono", "consol", "typewriter"]) {
            Family::Mono
        } else if has(&["arial", "helvetica", "sans", "verdana", "calibri", "tahoma"]) {
            Family::Sans
        } else if flags & 2 != 0
            || has(&[
                "times", "roman", "serif", "georgia", "garamond", "palatino", "cambria", "bookman", "century", "song",
                "ming",
            ])
        {
            Family::Serif
        } else {
            Family::Sans
        };
        Self {
            family,
            bold: has(&["bold", "black", "heavy", "demi"]) || flags & (1 << 18) != 0,
            italic: has(&["italic", "oblique"]) || flags & 64 != 0,
        }
    }
}

pub trait FontSource {
    fn replacements(&self, style: Style) -> Vec<&[u8]>;
    fn decode(&self, _encoding: u32, _bytes: &[u8]) -> Option<String> {
        None
    }
}

impl FontSource for () {
    fn replacements(&self, _: Style) -> Vec<&[u8]> {
        Vec::new()
    }
}

pub struct Fonts<'a> {
    source: &'a dyn FontSource,
    cache: HashMap<Style, Rc<[Fallback<'a>]>>,
    pub(crate) text_only: bool,
}

impl<'a> Fonts<'a> {
    pub fn new(source: &'a dyn FontSource) -> Self {
        Self { source, cache: HashMap::new(), text_only: false }
    }

    fn get(&mut self, style: Style) -> Rc<[Fallback<'a>]> {
        self.cache
            .entry(style)
            .or_insert_with(|| {
                self.source
                    .replacements(style)
                    .into_iter()
                    .filter_map(|bytes| Fallback::new(Bytes::new(bytes)))
                    .collect()
            })
            .clone()
    }
}

#[derive(Clone, Debug)]
pub struct Letter {
    pub code: i64,
    pub is_space: bool,
    pub advance: f64,
    pub origin: Point,
    pub text: Option<Rc<str>>,
}

enum Program<'a> {
    TrueType(Box<TrueType<'a>>),
    Compact(Box<Compact<'a>>),
    Type1(Box<Type1>),
    System(Rc<[Fallback<'a>]>),
}

impl<'a> Program<'a> {
    fn read(data: Bytes<'a>, budget: &mut Budget<'_>) -> Option<Self> {
        if data.len() <= 4 {
            return None;
        }
        if matches!(data[0], 0x25 | 0x80) {
            return Some(Self::Type1(Box::new(Type1::new(&data, budget)?)));
        }
        if data.starts_with(&[1, 0]) {
            return Some(Self::Compact(Box::new(Compact::new(data, budget)?)));
        }
        let font = TrueType::new(data, budget)?;
        if let Some(compact) = font.compact().and_then(|bytes| Compact::new(bytes, budget)) {
            return Some(Self::Compact(Box::new(compact)));
        }
        Some(Self::TrueType(Box::new(font)))
    }
}

struct Encoding {
    names: Vec<Option<Cow<'static, str>>>,
    explicit: bool,
    symbolic: bool,
    painted: bool,
    special: Option<&'static [Option<char>; 256]>,
    dingbats: bool,
}

impl Encoding {
    fn read<'a>(&mut self, coding: &Object<'a>, program: &Program<'_>, file: &mut File<'a>) {
        let details = file.dictionary(Some(coding));
        let base = coding.name().is_none().then(|| file.name(details.as_ref()?.get("BaseEncoding"))).flatten();
        let base = coding.name().or_else(|| base.as_ref().map(Bytes::text));
        let differences = details.as_ref().and_then(|d| d.get("Differences"));
        self.explicit = base.is_some() || differences.is_some();
        self.names = (0..256)
            .map(|code| {
                let name = match base {
                    Some("WinAnsiEncoding") => WINDOWS[code].and_then(|c| GLYPHS.name(c)),
                    Some("MacRomanEncoding") => MAC[code].and_then(|c| GLYPHS.name(c)),
                    Some("StandardEncoding") => GLYPHS.standard_codes[code],
                    _ => match program {
                        Program::Type1(font) => return font.codes.get(&code).cloned(),
                        Program::TrueType(_) if !self.symbolic => GLYPHS.standard_codes[code],
                        Program::System(_) if self.special.is_none() => GLYPHS.standard_codes[code],
                        _ => None,
                    },
                };
                name.map(Cow::Borrowed)
            })
            .collect();
        let mut code = 0i64;
        if let Some(entries) = file.array(differences) {
            for entry in entries.iter() {
                let value = file.resolve(Some(entry));
                if let Some(n) = value.integer() {
                    code = n;
                } else if let Some(name) = value.name() {
                    if let Some(slot) = self.names.get_mut(code as usize) {
                        *slot = Some(Cow::Owned(name.to_owned()));
                    }
                    code += 1;
                }
            }
        }
    }

    fn name(&self, code: usize) -> Option<&str> {
        self.names.get(code)?.as_deref()
    }

    fn text(&self, code: usize) -> Option<Rc<str>> {
        if let Some(name) = self.name(code)
            && let Some(text) = GLYPHS.text(name)
        {
            return Some(Rc::from(text));
        }
        self.scalar(code).map(|c| Rc::from(c.encode_utf8(&mut [0; 4]) as &str))
    }

    fn scalar(&self, code: usize) -> Option<char> {
        if let Some(name) = self.name(code) {
            return GLYPHS.scalar(name).or_else(|| dingbat(name).filter(|_| self.dingbats));
        }
        self.special
            .and_then(|table| *table.get(code)?)
            .or_else(|| if self.painted { None } else { *WINDOWS.get(code)? })
    }
}

#[derive(Default)]
struct Metrics {
    widths: HashMap<i64, f64>,
    usual: f64,
    vertical: HashMap<i64, (f64, Point)>,
    default_vertical: (f64, f64),
}

impl Metrics {
    fn simple<'a>(dict: &Dict<'a>, desc: &Dict<'a>, painted: bool, file: &mut File<'a>) -> Self {
        let first = file.integer(dict.get("FirstChar")).unwrap_or(0);
        let unit = if painted { 1. } else { 0.001 };
        let mut widths = HashMap::new();
        if let Some(values) = file.numbers(dict.get("Widths")) {
            for (code, width) in (first..).zip(values) {
                if (0..=255).contains(&code) {
                    widths.insert(code, width * unit);
                }
            }
        }
        let usual = file.number(desc.get("MissingWidth")).unwrap_or(0.) * unit;
        Self { widths, usual, ..Self::default() }
    }

    fn keyed<'a>(dict: &Dict<'a>, vertical: bool, file: &mut File<'a>) -> Self {
        let mut result = Self {
            usual: file.number(dict.get("DW")).unwrap_or(1000.) / 1000.,
            default_vertical: (-1., 0.88),
            ..Self::default()
        };
        if let Some(list) = file.array(dict.get("W")) {
            Self::ranges(&list, 1, file, |code, w| {
                result.widths.insert(code, w[0] / 1000.);
            });
        }
        if vertical {
            if let Some(pair) = file.numbers(dict.get("DW2"))
                && let [top, advance, ..] = pair[..]
            {
                result.default_vertical = (advance / 1000., top / 1000.);
            }
            if let Some(list) = file.array(dict.get("W2")) {
                Self::ranges(&list, 3, file, |code, w| {
                    result.vertical.insert(code, (w[0] / 1000., [w[1] / 1000., w[2] / 1000.]));
                });
            }
        }
        result
    }

    fn ranges<'a>(mut list: &[Object<'a>], size: usize, file: &mut File<'a>, mut store: impl FnMut(i64, &[f64])) {
        while let [start, end, rest @ ..] = list {
            let Some(first) = file.integer(Some(start)) else { break };
            if let Some(widths) = file.numbers(Some(end)) {
                for (code, w) in (first..).zip(widths.chunks_exact(size)) {
                    if (0..=65535).contains(&code) {
                        store(code, w);
                    }
                }
                list = rest;
            } else {
                let Some(items) = rest.get(..size) else { break };
                let Some(last) = file.integer(Some(end)) else { break };
                if !(0..65536).contains(&(last - first)) || !file.budget.charge((last - first + 1) as usize, 16) {
                    break;
                }
                let mut w = [0.; 3];
                for (value, item) in w.iter_mut().zip(items) {
                    *value = file.number(Some(item)).unwrap_or(0.);
                }
                for code in first.max(0)..=last.min(65535) {
                    store(code, &w);
                }
                list = &rest[size..];
            }
        }
    }

    fn width(&self, code: i64) -> f64 {
        self.widths.get(&code).copied().unwrap_or(self.usual)
    }
}

struct Cache<T> {
    simple: Vec<Option<T>>,
    keyed: HashMap<i64, T>,
}

impl<T> Cache<T> {
    fn new() -> Self {
        Self { simple: Vec::new(), keyed: HashMap::new() }
    }
    fn get(&self, key: i64) -> Option<&T> {
        if (0..256).contains(&key) { self.simple.get(key as usize)?.as_ref() } else { self.keyed.get(&key) }
    }
    fn insert(&mut self, key: i64, value: T) -> &T {
        if (0..256).contains(&key) {
            if self.simple.is_empty() {
                self.simple.resize_with(256, || None);
            }
            self.simple[key as usize].insert(value)
        } else {
            self.keyed.entry(key).or_insert(value)
        }
    }
}

pub struct Font<'a> {
    pub is_vertical: bool,
    pub is_painted: bool,
    pub matrix: Matrix,
    pub resources: Option<Dict<'a>>,
    program: Program<'a>,
    names: Encoding,
    encoding: CharacterMap,
    unicode: Option<CharacterMap>,
    keyed: bool,
    ordering: &'static str,
    metrics: Metrics,
    glyphs: Option<Vec<u16>>,
    order: &'static str,
    procedures: Dict<'a>,
    source: &'a dyn FontSource,
    letters: Cache<Letter>,
    outlines: Cache<Contours>,
    points: usize,
    letter_count: usize,
    deferred: std::collections::HashSet<i64>,
    outline_count: usize,
    _hold: Hold,
}
impl<'a> Font<'a> {
    pub fn read(dict: &Dict<'a>, file: &mut File<'a>, fonts: &mut Fonts<'a>) -> Option<Self> {
        if !file.budget.spend(1 << 16) {
            return None;
        }
        let kind = file.name(dict.get("Subtype"));
        let keyed = kind.as_deref() == Some(b"Type0");
        let painted = kind.as_deref() == Some(b"Type3");
        let inner = if keyed {
            let value = dict.get("DescendantFonts");
            file.array(value)
                .and_then(|list| file.dictionary(list.first()))
                .or_else(|| file.dictionary(value))
                .unwrap_or_default()
        } else {
            dict.clone()
        };
        let desc = file.dictionary(inner.get("FontDescriptor")).unwrap_or_default();
        let flags = file.integer(desc.get("Flags")).unwrap_or(0);
        let name = file.name(inner.get("BaseFont")).or_else(|| file.name(dict.get("BaseFont")));
        let matrix = if painted { Matrix(file.matrix(dict.get("FontMatrix"))) } else { Matrix::default() };
        let resources = file.dictionary(dict.get("Resources"));
        let procedures = file.dictionary(dict.get("CharProcs")).unwrap_or_default();
        let unicode = file
            .stream(dict.get("ToUnicode"))
            .and_then(|stream| CharacterMap::read(&stream, file))
            .or_else(|| CharacterMap::unicode(file.name(dict.get("ToUnicode")).filter(|_| keyed)?.text()));
        let ordering = Self::ordering(&inner, file);
        let coding = file.resolve(dict.get("Encoding"));
        let simple = (!keyed).then(|| Metrics::simple(dict, &desc, painted, file));
        let needs_glyphs = keyed
            && unicode.is_none()
            && file.resolve(dict.get("Encoding")).name().is_some_and(|name| name.starts_with("Identity"));
        let unread = fonts.text_only
            && !needs_glyphs
            && simple
                .as_ref()
                .is_none_or(|simple| !simple.widths.is_empty() && Self::names_without_program(&coding, &name, file));
        let mut embedded = None;
        for key in ["FontFile2", "FontFile3", "FontFile"] {
            if unread {
                if desc.get(key).is_some() {
                    embedded = Some(Program::System(Rc::default()));
                }
            } else if let Some(bytes) = file.stream(desc.get(key)).and_then(|s| file.kept_data(&s))
                && let Some(program) = Program::read(bytes, &mut file.budget)
            {
                embedded = Some(program);
            }
        }
        let mut names = Encoding {
            names: Vec::new(),
            explicit: false,
            painted,
            symbolic: flags & 4 != 0,
            special: None,
            dingbats: false,
        };
        let mut order = "";
        let program = embedded.unwrap_or_else(|| {
            if painted {
                return Program::System(Rc::default());
            }
            let lower = name
                .as_ref()
                .and_then(|s| s.text().rsplit('+').find(|s| !s.is_empty()))
                .unwrap_or_default()
                .to_lowercase();
            if !keyed {
                names.dingbats = lower.contains("dingbats");
                names.special = if names.dingbats {
                    Some(&DINGBATS)
                } else if lower.starts_with("symbol") {
                    Some(&SYMBOL)
                } else {
                    None
                };
            }
            order = windows_order(&lower);
            let choice = Style::select(&lower, flags);
            Program::System(fonts.get(choice))
        });
        let encoding = if keyed {
            file.stream(Some(&coding))
                .and_then(|stream| CharacterMap::read(&stream, file))
                .unwrap_or_else(|| CharacterMap::named(coding.name().unwrap_or("Identity-H")))
        } else {
            names.read(&coding, &program, file);
            CharacterMap::default()
        };
        let metrics = simple.unwrap_or_else(|| Metrics::keyed(&inner, encoding.is_vertical, file));
        let glyphs = if keyed {
            file.stream(inner.get("CIDToGIDMap")).and_then(|s| file.kept_data(&s)).map(|bytes| {
                file.budget.charge(bytes.len().min(65536), 16);
                bytes.as_chunks::<2>().0.iter().take(65536).copied().map(u16::from_be_bytes).collect::<Vec<_>>()
            })
        } else {
            None
        };
        let known = metrics.widths.len()
            + metrics.vertical.len()
            + glyphs.iter().flatten().filter(|&&n| n != 0).count()
            + names.names.iter().flatten().count();
        let memory = encoding.memory() + unicode.as_ref().map_or(0, CharacterMap::memory) + known * 64 + (1 << 12);
        Some(Self {
            is_vertical: encoding.is_vertical,
            is_painted: painted,
            matrix,
            resources,
            program,
            names,
            encoding,
            unicode,
            keyed,
            ordering,
            metrics,
            glyphs,
            order,
            procedures,
            source: fonts.source,
            letters: Cache::new(),
            outlines: Cache::new(),
            points: 0,
            letter_count: 0,
            deferred: Default::default(),
            outline_count: 0,
            _hold: file.budget.hold(memory)?,
        })
    }

    /// The Adobe character collection of a CID font whose CIDs 1 to 95 are the printable ASCII letters.
    fn ordering(inner: &Dict<'a>, file: &mut File<'a>) -> &'static str {
        let info = file.dictionary(inner.get("CIDSystemInfo"));
        let name = file.resolve(info.as_ref().and_then(|info| info.get("Ordering")));
        let name = name.string().or_else(|| name.name().map(str::as_bytes));
        ["Japan1", "GB1", "CNS1", "Korea1"].into_iter().find(|&known| name == Some(known.as_bytes())).unwrap_or("")
    }

    fn names_without_program(coding: &Object<'a>, name: &Option<Bytes<'a>>, file: &mut File<'a>) -> bool {
        if name.as_ref().is_some_and(|name| {
            let name = name.text().to_lowercase();
            name.contains("symbol") || name.contains("dingbats")
        }) {
            return false;
        }
        let details = if coding.name().is_none() { file.dictionary(Some(coding)) } else { None };
        let base = details.and_then(|details| file.name(details.get("BaseEncoding")));
        matches!(
            coding.name().or_else(|| base.as_ref().map(Bytes::text)),
            Some("WinAnsiEncoding" | "MacRomanEncoding" | "StandardEncoding")
        )
    }

    fn translated(&self, code: i64, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        self.unicode.as_ref().and_then(|map| map.text(code, budget))
    }

    fn text(&self, code: i64, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        self.translated(code, budget)
            .or_else(|| self.encoding.letter(code, |id, bytes| self.source.decode(id, bytes)))
            .or_else(|| self.embedded_text(code, budget))
    }

    /// The text of a glyph number (`Identity` encodings with no `ToUnicode`) read from the embedded font itself.
    fn embedded_text(&self, code: i64, budget: &mut Budget<'_>) -> Option<Rc<str>> {
        if !self.encoding.is_identity || self.unicode.is_some() {
            return None;
        }
        let id = usize::try_from(code).ok()?;
        let glyph = match &self.glyphs {
            Some(ids) => usize::from(*ids.get(id)?),
            None => id,
        };
        let known = match &self.program {
            Program::TrueType(font) => font.text_of(glyph, budget),
            Program::Compact(font) => {
                font.text_of(font.keyed(id).filter(|_| self.glyphs.is_none()).unwrap_or(glyph), budget)
            }
            _ => None,
        };
        known.or_else(|| self.latin(id))
    }

    /// CIDs 1 to 94 of the Adobe Japan1, GB1, CNS1 and Korea1 collections are the proportional Latin letters.
    fn latin(&self, cid: usize) -> Option<Rc<str>> {
        let keyed_by_cid = !matches!(self.program, Program::TrueType(_));
        let last = if self.ordering == "Japan1" { 94 } else { 95 };
        if self.ordering.is_empty() || !keyed_by_cid || !(1..=last).contains(&cid) {
            return None;
        }
        let ch = if self.ordering == "Japan1" && cid == 61 { '\u{a5}' } else { char::from(0x1f + cid as u8) };
        Some(Rc::from(ch.encode_utf8(&mut [0; 4]) as &str))
    }

    fn cost(&self) -> usize {
        self.encoding.cost() + self.unicode.as_ref().map_or(0, CharacterMap::cost)
    }

    pub fn letter(&mut self, bytes: &[u8], at: &mut usize, budget: &mut Budget<'_>) -> Option<Letter> {
        let first = *bytes.get(*at)?;
        budget.spend(32 + self.encoding.choices());
        let (code, size) = if self.keyed {
            self.encoding.next(bytes, at)?
        } else {
            *at += 1;
            (i64::from(first), 1)
        };
        let key = if self.keyed { code << 3 | size as i64 } else { code };
        if let Some(letter) = self.letters.get(key) {
            let mut letter = letter.clone();
            if !self.deferred.is_empty() && self.deferred.contains(&key) {
                letter.text = self.translated(code, budget);
            }
            return Some(letter);
        }
        budget.spend(self.cost());
        let letter = if self.keyed {
            self.keyed_letter(code, size, budget)
        } else {
            let advance =
                self.metrics.widths.get(&code).copied().unwrap_or_else(|| self.advance(code as usize, budget));
            let text = self.translated(code, budget).or_else(|| self.names.text(code as usize));
            Letter { code, is_space: code == 32, advance, origin: [0.; 2], text }
        };
        if self.letter_count > CACHE_SIZE {
            self.letters = Cache::new();
            self.letter_count = 0;
            self.deferred.clear();
        }
        self.letter_count += 1;
        let mut cached = letter.clone();
        if cached.text.as_ref().is_some_and(|s| s.len() > cmap::LONG_TEXT) && self.unicode.is_some() {
            self.deferred.insert(key);
            cached.text = None;
        }
        self.letters.insert(key, cached);
        Some(letter)
    }

    /// The number a CID font lists the width of a letter under.
    fn counted(&self, character: i64, code: i64) -> i64 {
        let roman = (character == code && !self.ordering.is_empty()).then(|| self.encoding.roman(code));
        roman.flatten().unwrap_or(character)
    }

    fn keyed_letter(&self, code: i64, size: usize, budget: &mut Budget<'_>) -> Letter {
        let map = &self.encoding;
        let character = map.character(code, size);
        let counted = self.counted(character, code);
        let width =
            if map.is_mixed && character == 0 { if size == 1 { 0.5 } else { 1. } } else { self.metrics.width(counted) };
        let key = character
            | if map.is_unicode || map.is_mixed || map.has_encoding() || self.unicode.is_some() {
                code << 24
            } else {
                0
            };
        let (advance, origin) = if self.is_vertical {
            let (step, top) = self.metrics.default_vertical;
            self.metrics.vertical.get(&counted).copied().unwrap_or((step, [width / 2., top]))
        } else {
            (width, [0.; 2])
        };
        Letter { code: key, is_space: size == 1 && code == 32, advance, origin, text: self.text(code, budget) }
    }

    fn advance(&mut self, code: usize, budget: &mut Budget<'_>) -> f64 {
        if !self.metrics.widths.is_empty() {
            return self.metrics.usual;
        }
        let name = self.names.name(code);
        match &mut self.program {
            Program::TrueType(font) => {
                font.glyph(code, name, self.names.explicit, self.names.symbolic, budget).and_then(|g| font.advance(g))
            }
            Program::Type1(font) => name.and_then(|name| font.advance(name, budget)),
            Program::Compact(_) => None,
            Program::System(fonts) => {
                self.names.scalar(code).and_then(|ch| fonts.iter().find_map(|font| font.advance(ch)))
            }
        }
        .unwrap_or(self.metrics.usual)
    }

    pub fn procedure(&self, code: i64, file: &mut File<'a>) -> Option<Rc<Stream<'a>>> {
        file.stream(self.procedures.get(self.names.name(code as usize)?))
    }

    pub fn outline(&mut self, code: i64, budget: &mut Budget<'_>) -> &Contours {
        if self.outlines.get(code).is_none() {
            budget.spend(self.cost());
            let outline =
                if self.keyed { self.keyed_outline(code, budget) } else { self.simple_outline(code as usize, budget) }
                    .unwrap_or_default();
            self.points += outline.points().len();
            if self.outline_count > CACHE_SIZE || self.points > CACHE_POINTS {
                self.outlines = Cache::new();
                self.points = 0;
                self.outline_count = 0;
            }
            self.outline_count += 1;
            return self.outlines.insert(code, outline);
        }
        self.outlines.get(code).expect("cached outline")
    }

    fn keyed_outline(&self, key: i64, budget: &mut Budget<'_>) -> Option<Contours> {
        let id = (key & 0xffffff) as usize;
        let glyph = self.glyphs.as_ref().and_then(|ids| ids.get(id)).copied().filter(|&n| n != 0).map(usize::from);
        let code = key >> 24;
        match &self.program {
            Program::TrueType(font) => {
                let index = if self.encoding.is_unicode && self.glyphs.is_none() {
                    font.unicode(usize::try_from(code).ok()?, budget)?
                } else {
                    glyph.unwrap_or(if self.glyphs.is_some() { 0 } else { id })
                };
                Some(font.outline(index, budget))
            }
            Program::Compact(font) => Some(font.outline(glyph.or_else(|| font.keyed(id))?, budget)),
            Program::Type1(font) => Some(font.outline(font.keyed(id)?, budget)),
            Program::System(fonts) => {
                let numbered = self.encoding.is_identity && self.unicode.is_none();
                let ch = match self.text(if numbered { id as i64 } else { code }, budget) {
                    Some(text) => text.chars().next()?,
                    None if self.encoding.is_identity => {
                        let known = id.checked_sub(3).and_then(|index| self.order.chars().nth(index));
                        known.or_else(|| GLYPHS.placed(id))?
                    }
                    None => return None,
                };
                let width = if self.encoding.is_mixed { 1. } else { self.metrics.width(self.counted(id as i64, code)) };
                fonts.iter().find_map(|font| font.outline(ch, width))
            }
        }
    }

    fn simple_outline(&mut self, code: usize, budget: &mut Budget<'_>) -> Option<Contours> {
        let name = self.names.name(code);
        match &mut self.program {
            Program::TrueType(font) => {
                let glyph = font.glyph(code, name, self.names.explicit, self.names.symbolic, budget)?;
                Some(font.outline(glyph, budget))
            }
            Program::Compact(font) => {
                let glyph = name
                    .and_then(|name| font.named(name))
                    .or_else(|| font.code(code))
                    .or_else(|| font.is_keyed.then_some(code))?;
                Some(font.outline(glyph, budget))
            }
            Program::Type1(font) => Some(font.outline(name?, budget)),
            Program::System(fonts) => {
                let ch = self.names.scalar(code)?;
                let width = self.metrics.widths.get(&(code as i64)).copied().unwrap_or(0.);
                fonts.iter().find_map(|font| font.outline(ch, width))
            }
        }
    }
}
