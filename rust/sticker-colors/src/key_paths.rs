//! `LottieKeyPathColors` of the portable renderer: fills and strokes chosen by a key path get a new color.

use std::borrow::Cow;
use std::collections::{HashMap, HashSet};

const MAXIMUM_NESTING: usize = 256;

#[derive(Clone, Copy, Debug)]
pub struct KeyPathColor<'a> {
    pub key_path: &'a str,
    pub rgb: [f64; 3],
}

#[derive(Default)]
struct Shape<'a> {
    kind: Cow<'a, str>,
    name: Cow<'a, str>,
    color: Option<usize>,
    shapes: Vec<Shape<'a>>,
}

#[derive(Default)]
struct Layer<'a> {
    kind: Option<f64>,
    name: Cow<'a, str>,
    asset: Cow<'a, str>,
    shapes: Vec<Shape<'a>>,
}

type Assets<'a> = HashMap<Cow<'a, str>, Vec<Layer<'a>>>;

struct Reader<'a> {
    json: &'a [u8],
    index: usize,
    nesting: usize,
    refused: bool,
}

fn space(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r')
}

const EACH: u64 = 0x0101_0101_0101_0101;

/// The high bit of every byte of `word` that equals `byte`.
fn equal(word: u64, byte: u8) -> u64 {
    let low = !(EACH * 0x80);
    let other = word ^ (EACH * u64::from(byte));
    !(((other & low) + low) | other | low)
}

/// Inside a value `depth` brackets deep, walks eight bytes at a time over all that cannot close it.
/// Returns where byte by byte reading goes on, outside a string.
fn walk(json: &[u8], mut index: usize, depth: &mut usize) -> usize {
    let mut inside = 0;
    while let Some(Ok(bytes)) = json.get(index..index + 8).map(<[u8; 8]>::try_from) {
        let word = u64::from_le_bytes(bytes);
        if equal(word, b'\\') != 0 {
            break;
        }
        // The bytes from an opening quote to the one before the closing quote.
        let mut string = equal(word, b'"');
        string ^= string << 8;
        string ^= string << 16;
        string ^= string << 32;
        string ^= inside;
        let folded = word | (EACH * 0x20);
        let open = (equal(folded, b'{') & !string).count_ones() as usize;
        let close = (equal(folded, b'}') & !string).count_ones() as usize;
        if close >= *depth {
            break;
        }
        *depth = *depth + open - close;
        inside = (string >> 63) * (EACH * 0x80);
        index += 8;
    }
    if inside != 0 {
        while index < json.len() && json[index] != b'"' {
            index += if json[index] == b'\\' { 2 } else { 1 };
        }
        index = json.len().min(index + 1);
    }
    index
}

fn skip(json: &[u8], mut index: usize) -> usize {
    let mut depth = 0_usize;
    while index < json.len() {
        if depth > 0 {
            index = walk(json, index, &mut depth);
            if index == json.len() {
                break;
            }
        }
        match json[index] {
            b'"' => {
                index += 1;
                while index < json.len() && json[index] != b'"' {
                    index += if json[index] == b'\\' { 2 } else { 1 };
                }
                index = json.len().min(index + 1);
                if depth == 0 {
                    return index;
                }
                continue;
            }
            b'{' | b'[' => depth += 1,
            b'}' | b']' => {
                if depth == 0 {
                    return index;
                }
                depth -= 1;
                if depth == 0 {
                    return index + 1;
                }
            }
            b',' | b' ' | b'\t' | b'\n' | b'\r' if depth == 0 => return index,
            _ => {}
        }
        index += 1;
    }
    index
}

fn hex(digits: Option<&[u8]>) -> Option<u32> {
    digits?.iter().try_fold(0, |value, &digit| Some(value * 16 + char::from(digit).to_digit(16)?))
}

/// The text of a JSON string without its quotes; `None` for an escape that JSON doesn't have.
fn unescape(mut bytes: &[u8]) -> Option<String> {
    let mut out = Vec::with_capacity(bytes.len());
    while let Some(at) = bytes.iter().position(|&b| b == b'\\') {
        out.extend_from_slice(&bytes[..at]);
        let escape = *bytes.get(at + 1)?;
        bytes = &bytes[at + 2..];
        out.push(match escape {
            b'"' | b'\\' | b'/' => escape,
            b'b' => 8,
            b'f' => 12,
            b'n' => b'\n',
            b'r' => b'\r',
            b't' => b'\t',
            b'u' => {
                let mut code = hex(bytes.get(..4))?;
                bytes = &bytes[4..];
                if (0xd800..0xdc00).contains(&code) {
                    let low = hex(bytes.strip_prefix(b"\\u")?.get(..4))?;
                    bytes = &bytes[6..];
                    code = 0x10000 + ((code - 0xd800) << 10) + low.checked_sub(0xdc00).filter(|&l| l < 0x400)?;
                }
                let mut utf8 = [0; 4];
                out.extend_from_slice(char::from_u32(code)?.encode_utf8(&mut utf8).as_bytes());
                continue;
            }
            _ => return None,
        });
    }
    out.extend_from_slice(bytes);
    String::from_utf8(out).ok()
}

impl<'a> Reader<'a> {
    fn next_is(&mut self, byte: u8) -> bool {
        while self.json.get(self.index).is_some_and(|&b| space(b)) {
            self.index += 1;
        }
        self.json.get(self.index) == Some(&byte)
    }

    fn text(&mut self) -> Cow<'a, str> {
        self.next_is(b'"');
        let start = self.index;
        self.index = skip(self.json, start);
        let json = self.json;
        let raw = &json[start.min(json.len())..self.index.min(json.len())];
        if raw.first() != Some(&b'"') {
            return String::from_utf8_lossy(raw);
        }
        let inner = if raw.len() > 1 { &raw[1..raw.len() - 1] } else { &[] };
        if !raw.contains(&b'\\') {
            return String::from_utf8_lossy(inner);
        }
        // Foundation has its own ideas of broken strings: those are refused.
        match unescape(inner).filter(|_| raw.len() > 1 && raw.ends_with(b"\"")) {
            Some(text) => text.into(),
            None => {
                self.refused = true;
                Cow::default()
            }
        }
    }

    fn string(&mut self) -> Cow<'a, str> {
        if self.next_is(b'"') { self.text() } else { Cow::default() }
    }

    fn list(&mut self, open: u8, close: u8, mut element: impl FnMut(&mut Self) -> bool) {
        if !self.next_is(open) {
            return;
        }
        self.index += 1;
        while self.index < self.json.len() && !self.next_is(close) {
            if !element(self) {
                self.index = self.json.len();
                return;
            }
            if self.next_is(b',') {
                self.index += 1;
            }
        }
        self.index += 1;
    }

    fn value(&mut self, read: impl FnOnce(&mut Self)) {
        self.next_is(b',');
        let start = self.index;
        read(self);
        if self.index != start {
            return;
        }
        self.index = skip(self.json, start);
        if self.index == start {
            self.index = self.json.len();
        }
    }

    fn members(&mut self, mut read: impl FnMut(&mut Self, &str)) {
        self.list(b'{', b'}', |reader| {
            if !reader.next_is(b'"') {
                return false;
            }
            let key = reader.text();
            if !reader.next_is(b':') {
                return false;
            }
            reader.index += 1;
            reader.value(|reader| read(reader, &key));
            true
        });
    }

    fn items(&mut self, mut read: impl FnMut(&mut Self)) {
        self.list(b'[', b']', |reader| {
            reader.value(&mut read);
            true
        });
    }

    fn animation(&mut self) -> (Vec<Layer<'a>>, Assets<'a>) {
        let mut layers = Vec::new();
        let mut assets = Assets::new();
        self.members(|reader, key| {
            if key == "layers" {
                layers = reader.layers();
            }
            if key != "assets" {
                return;
            }
            reader.items(|reader| {
                let mut id = None;
                let mut inner = Vec::new();
                reader.members(|reader, key| {
                    if key == "id" {
                        id = Some(reader.text());
                    }
                    if key == "layers" {
                        inner = reader.layers();
                    }
                });
                if let Some(id) = id {
                    // Swift treats composed and decomposed letters as one id.
                    reader.refused |= !id.is_ascii();
                    assets.insert(id, inner);
                }
            });
        });
        (layers, assets)
    }

    fn layers(&mut self) -> Vec<Layer<'a>> {
        let mut layers = Vec::new();
        self.items(|reader| {
            let mut layer = Layer::default();
            reader.members(|reader, key| match key {
                "ty" => {
                    let text = reader.text();
                    // Swift also reads hexadecimal numbers.
                    reader.refused |= text.contains(['x', 'X']);
                    layer.kind = text.parse().ok();
                }
                "nm" => layer.name = reader.string(),
                "refId" => {
                    layer.asset = reader.text();
                    reader.refused |= !layer.asset.is_ascii();
                }
                "shapes" => layer.shapes = reader.shapes(),
                _ => {}
            });
            layers.push(layer);
        });
        layers
    }

    fn shapes(&mut self) -> Vec<Shape<'a>> {
        let mut shapes = Vec::new();
        if self.nesting == MAXIMUM_NESTING {
            self.refused = true;
            self.index = self.json.len();
            return shapes;
        }
        self.nesting += 1;
        self.items(|reader| {
            let mut shape = Shape::default();
            reader.members(|reader, key| match key {
                "ty" => shape.kind = reader.string(),
                "nm" => shape.name = reader.string(),
                "c" => shape.color = Some(reader.index),
                "it" => shape.shapes = reader.shapes(),
                _ => {}
            });
            shapes.push(shape);
        });
        self.nesting -= 1;
        shapes
    }
}

/// The matching of rlottie's key paths, as in `TLottieNative.cpp`.
struct KeyPath<'a> {
    keys: Vec<&'a str>,
}

fn c_string(text: &str) -> &str {
    text.split('\0').next().unwrap_or_default()
}

impl<'a> KeyPath<'a> {
    fn new(text: &'a str) -> Option<Self> {
        let text = c_string(text);
        if text.is_empty() {
            return None;
        }
        Some(Self { keys: text.strip_suffix('.').unwrap_or(text).split('.').collect() })
    }

    fn matches(&self, key: &str, depth: usize) -> bool {
        key == "__" || self.keys.get(depth).is_some_and(|&k| k == key || k == "*" || k == "**")
    }

    fn enter(&self, name: &str, depth: usize) -> Option<usize> {
        let name = c_string(name);
        if !self.matches(name, depth) {
            return None;
        }
        if name == "__" {
            return Some(depth);
        }
        let last = self.keys.len() - 1;
        let globstar = self.keys[depth] == "**";
        if depth >= last && !globstar {
            return None;
        }
        Some(if !globstar {
            depth + 1
        } else if depth != last && self.keys[depth + 1] == name {
            depth + 2
        } else {
            depth
        })
    }

    fn selects(&self, name: &str, depth: usize) -> bool {
        let name = c_string(name);
        if !self.matches(name, depth) || depth >= self.keys.len() {
            return false;
        }
        let last = self.keys.len() - 1;
        let ends_with_globstar = self.keys[last] == "**";
        if self.keys[depth] != "**" {
            let matched = self.keys[depth] == name || self.keys[depth] == "*";
            return matched && (depth == last || depth + 1 == last && ends_with_globstar);
        }
        if depth != last && self.keys[depth + 1] == name {
            return depth + 1 == last || depth + 2 == last && ends_with_globstar;
        }
        depth == last
    }
}

struct Painter<'a, 'p> {
    assets: &'p Assets<'a>,
    path: KeyPath<'p>,
    color: usize,
    edits: &'p mut Vec<(usize, usize)>,
    visited: HashSet<(&'p str, usize)>,
}

impl<'p> Painter<'_, 'p> {
    fn layers(&mut self, layers: &'p [Layer<'_>], depth: usize, nesting: usize) -> Option<()> {
        if nesting == MAXIMUM_NESTING {
            return None;
        }
        for layer in layers {
            let Some(next) = self.path.enter(&layer.name, depth) else { continue };
            if layer.kind == Some(4.0) {
                self.shapes(&layer.shapes, next);
            } else if layer.kind == Some(0.0)
                && let Some(inner) = self.assets.get(&layer.asset)
                && self.visited.insert((&layer.asset, next))
            {
                self.layers(inner, next, nesting + 1)?;
            }
        }
        Some(())
    }

    fn shapes(&mut self, shapes: &[Shape<'_>], depth: usize) {
        for shape in shapes {
            if shape.kind == "gr" {
                if let Some(next) = self.path.enter(&shape.name, depth) {
                    self.shapes(&shape.shapes, next);
                }
            } else if (shape.kind == "fl" || shape.kind == "st")
                && let Some(old) = shape.color
                && self.path.selects(&shape.name, depth)
            {
                self.edits.push((old, self.color));
            }
        }
    }
}

/// `json` with the colors written into the fills and strokes their key paths select, a later color
/// winning. `None` for what is left to Swift: groups or compositions nested deeper than 256, a
/// broken escaped string, an asset id outside ASCII, a layer type with an `x` or a color component outside
/// 0...1 (Swift's `LottieColorValue` holds none).
pub fn paint_key_paths(json: &[u8], colors: &[KeyPathColor<'_>]) -> Option<Vec<u8>> {
    if colors.iter().any(|c| c.rgb.iter().any(|v| !(0.0..=1.0).contains(v))) {
        return None;
    }
    let mut reader = Reader { json, index: 0, nesting: 0, refused: false };
    let (layers, assets) = reader.animation();
    if reader.refused {
        return None;
    }
    let mut edits = Vec::new();
    for (color, entry) in colors.iter().enumerate() {
        let Some(path) = KeyPath::new(entry.key_path) else { continue };
        let mut painter = Painter { assets: &assets, path, color, edits: &mut edits, visited: HashSet::new() };
        painter.layers(&layers, 0, 0)?;
    }
    edits.sort_by_key(|&(start, _)| start);
    let values: Vec<String> = colors
        .iter()
        .map(|c| {
            let [r, g, b] = c.rgb.map(super::swift_double);
            format!(r#"{{"a":0,"k":[{r},{g},{b},1]}}"#)
        })
        .collect();
    let mut result = Vec::with_capacity(json.len());
    let mut copied = 0;
    for (at, &(start, color)) in edits.iter().enumerate() {
        if edits.get(at + 1).is_some_and(|next| next.0 == start) {
            continue;
        }
        result.extend_from_slice(json.get(copied..start)?);
        result.extend_from_slice(values[color].as_bytes());
        copied = skip(json, start).min(json.len());
    }
    result.extend_from_slice(&json[copied..]);
    Some(result)
}
