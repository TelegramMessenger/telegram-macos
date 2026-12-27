use std::collections::{HashMap, HashSet};

use crate::pdf_image::PdfImageHeader;
use crate::pdf_scan::{Filter, PdfStreamScan, Structure, encoded_bytes, hides_filter};

pub const MAXIMUM_BYTES: i64 = 512 * 1024 * 1024;
pub const MAXIMUM_OBJECTS: usize = 16384;
pub const MAXIMUM_DEPTH: usize = 64;
const FLATE_FACTOR: i64 = 1032;
const PARSED_OBJECT_FACTOR: i64 = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Limit,
    Busy,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Value {
    Dictionary(usize),
    Array(usize),
    Stream(usize),
    Name(Vec<u8>),
    String,
    Integer(i64),
    Real,
    Boolean(bool),
    Null,
    Missing,
    Unreadable,
}

#[derive(Debug, Default)]
pub struct Dictionary {
    entries: Vec<(String, Value)>,
    sorted: Vec<usize>,
}

impl Dictionary {
    pub fn new(entries: Vec<(String, Value)>) -> Self {
        let mut sorted: Vec<usize> = (0..entries.len()).collect();
        sorted.sort_by(|&a, &b| entries[a].0.cmp(&entries[b].0));
        Self { entries, sorted }
    }

    fn get(&self, key: &str) -> Option<&Value> {
        let first = self.sorted.partition_point(|&at| self.entries[at].0.as_str() < key);
        let (name, value) = &self.entries[*self.sorted.get(first)?];
        (name == key).then_some(value)
    }
}

#[derive(Debug)]
pub struct Stream {
    pub dictionary: Option<usize>,
    pub image_content: Option<Vec<u8>>,
}

#[derive(Debug, Default)]
pub struct Objects {
    pub dictionaries: Vec<Dictionary>,
    pub arrays: Vec<Vec<Value>>,
    pub streams: Vec<Stream>,
}

#[derive(Clone, Copy, Debug)]
pub struct Measured {
    pub length: i64,
    pub consumed: i64,
    pub complete: bool,
}

pub struct WorkingSet<'a> {
    maximum: i64,
    bytes: i64,
    grant: Box<dyn FnMut(i64) -> bool + 'a>,
}

impl<'a> WorkingSet<'a> {
    pub fn new(maximum: i64, grant: impl FnMut(i64) -> bool + 'a) -> Self {
        Self { maximum, bytes: 0, grant: Box::new(grant) }
    }

    pub fn bytes(&self) -> i64 {
        self.bytes
    }

    pub fn reserve(&mut self, more: i64) -> Result<(), Refusal> {
        if more < 0 || more > self.maximum - self.bytes {
            return Err(Refusal::Limit);
        }
        if more == 0 {
            return Ok(());
        }
        if !(self.grant)(more) {
            return Err(Refusal::Busy);
        }
        self.bytes += more;
        Ok(())
    }

    fn measure(&self, factor: i64, inflate: impl FnOnce(i64) -> Measured) -> Result<Measured, Refusal> {
        let limit = (self.maximum - self.bytes) / factor;
        let measured = inflate(limit);
        if measured.complete && measured.length > limit {
            return Err(Refusal::Limit);
        }
        Ok(measured)
    }

    pub fn reserve_structures(
        &mut self,
        scan: &PdfStreamScan,
        data: &[u8],
        mut inflate: impl FnMut(Structure, i64) -> Measured,
    ) -> Result<(), Refusal> {
        let mut end = 0;
        for &structure in &scan.structures {
            if structure.start < end {
                return Err(Refusal::Limit);
            }
            match structure.filter {
                Filter::None => continue,
                Filter::Other => return Err(Refusal::Limit),
                Filter::Flate => {
                    let measured = self.measure(PARSED_OBJECT_FACTOR, |limit| inflate(structure, limit))?;
                    let consumed = usize::try_from(measured.consumed).map_err(|_| Refusal::Limit)?;
                    end = structure.start.checked_add(consumed).ok_or(Refusal::Limit)?;
                    if scan.hides(structure.start..end) {
                        return Err(Refusal::Limit);
                    }
                    let expanded = if measured.complete {
                        measured.length
                    } else {
                        let encoded = encoded_bytes(structure, data) as i64;
                        measured.length.max(encoded.saturating_mul(FLATE_FACTOR))
                    };
                    self.reserve(expanded.saturating_mul(PARSED_OBJECT_FACTOR).saturating_add(4096))?;
                }
            }
        }
        Ok(())
    }
}

fn raster_bytes(width: i64, height: i64, bits_per_component: i64) -> i64 {
    width * height * ((bits_per_component + 7) / 8 * 8).max(8)
}

type Measure<'a> = Box<dyn FnMut(&[u8], i64) -> Measured + 'a>;

pub struct PdfBudget<'a> {
    objects: &'a Objects,
    input_bytes: i64,
    measure: Measure<'a>,
    encoded: Option<&'a HashMap<usize, Vec<u8>>>,
    dictionaries: HashSet<usize>,
    content_dictionaries: HashSet<usize>,
    content_identities: HashSet<usize>,
    streams: HashSet<usize>,
    content_streams: Vec<usize>,
    visited: usize,
}

impl<'a> PdfBudget<'a> {
    pub fn new(objects: &'a Objects, input_bytes: i64, measure: impl FnMut(&[u8], i64) -> Measured + 'a) -> Self {
        Self {
            objects,
            input_bytes,
            measure: Box::new(measure),
            encoded: None,
            dictionaries: HashSet::new(),
            content_dictionaries: HashSet::new(),
            content_identities: HashSet::new(),
            streams: HashSet::new(),
            content_streams: Vec::new(),
            visited: 0,
        }
    }

    pub fn content_streams(&self) -> &[usize] {
        &self.content_streams
    }

    pub fn reserve_page(
        &mut self,
        set: &mut WorkingSet,
        page: usize,
        encoded: &'a HashMap<usize, Vec<u8>>,
    ) -> Result<(), Refusal> {
        self.encoded = Some(encoded);
        self.dictionary(set, page, 0, false, true)?;
        let mut ancestor = page;
        let mut inherited = HashSet::new();
        while inherited.insert(ancestor) {
            let dictionary = self.look(ancestor)?;
            if let Some(&Value::Dictionary(resources)) = dictionary.get("Resources") {
                self.dictionary(set, resources, 0, false, false)?;
                break;
            }
            if inherited.len() > MAXIMUM_DEPTH {
                return Err(Refusal::Limit);
            }
            let Some(&Value::Dictionary(parent)) = dictionary.get("Parent") else { break };
            ancestor = parent;
        }
        Ok(())
    }

    pub fn reserve_inline_image(
        &mut self,
        set: &mut WorkingSet,
        stream: usize,
        content_bytes: i64,
    ) -> Result<(), Refusal> {
        self.stream(set, stream, 0, false, Some(content_bytes))
    }

    fn look(&self, dictionary: usize) -> Result<&'a Dictionary, Refusal> {
        self.objects.dictionaries.get(dictionary).ok_or(Refusal::Limit)
    }

    fn value(&mut self, set: &mut WorkingSet, value: &'a Value, depth: usize, content: bool) -> Result<(), Refusal> {
        self.visited += 1;
        if self.visited > MAXIMUM_OBJECTS || depth > MAXIMUM_DEPTH {
            return Err(Refusal::Limit);
        }
        match *value {
            Value::Dictionary(dictionary) => self.dictionary(set, dictionary, depth, content, false),
            Value::Stream(stream) => self.stream(set, stream, depth, content, None),
            Value::Array(list) => {
                let list = self.objects.arrays.get(list).ok_or(Refusal::Limit)?;
                if list.len() > MAXIMUM_OBJECTS - self.visited {
                    return Err(Refusal::Limit);
                }
                for item in list {
                    self.value(set, item, depth + 1, content)?;
                }
                Ok(())
            }
            Value::Missing | Value::Unreadable => Err(Refusal::Limit),
            _ => Ok(()),
        }
    }

    fn dictionary(
        &mut self,
        set: &mut WorkingSet,
        identity: usize,
        depth: usize,
        content: bool,
        skip_parent: bool,
    ) -> Result<(), Refusal> {
        if content {
            if !self.content_dictionaries.insert(identity) {
                return Ok(());
            }
            self.dictionaries.insert(identity);
        } else if !self.dictionaries.insert(identity) {
            return Ok(());
        }
        let dictionary = self.look(identity)?;
        if depth > MAXIMUM_DEPTH || dictionary.entries.len() > MAXIMUM_OBJECTS - self.visited {
            return Err(Refusal::Limit);
        }
        for (key, value) in &dictionary.entries {
            if skip_parent && key == "Parent" {
                continue;
            }
            self.value(set, value, depth + 1, content || key == "Contents" || key == "CharProcs")?;
        }
        Ok(())
    }

    fn stream(
        &mut self,
        set: &mut WorkingSet,
        identity: usize,
        depth: usize,
        content: bool,
        inline_bytes: Option<i64>,
    ) -> Result<(), Refusal> {
        let stream = self.objects.streams.get(identity).ok_or(Refusal::Limit)?;
        let at = stream.dictionary.ok_or(Refusal::Limit)?;
        let dictionary = self.look(at)?;
        let subtype = self.name(dictionary.get("Subtype"));
        let image = inline_bytes.is_some() || subtype.is_some_and(|name| name == b"Image");
        if !image
            && (content
                || subtype.is_some_and(|name| name == b"Form")
                || dictionary.get("PatternType") == Some(&Value::Integer(1)))
            && self.content_identities.insert(identity)
        {
            self.content_streams.push(identity);
        }
        if inline_bytes.is_none() && !self.streams.insert(identity) {
            return Ok(());
        }
        let mut raster = 0;
        if image {
            let (width, height) = self.size(dictionary)?;
            if !(1..=65536).contains(&width) || !(1..=65536).contains(&height) {
                return Err(Refusal::Limit);
            }
            let bits = match pair(dictionary, "BitsPerComponent", "BPC") {
                Some(&Value::Integer(bits)) => bits,
                Some(_) => return Err(Refusal::Limit),
                None => 8,
            };
            if !(1..=32).contains(&bits) {
                return Err(Refusal::Limit);
            }
            raster = raster_bytes(width, height, bits);
            set.reserve(raster)?;
        }
        let encoded = match inline_bytes {
            None => self.encoded.and_then(|streams| streams.get(&identity)).map(Vec::as_slice),
            Some(_) => None,
        };
        let mut expanded = inline_bytes.or(encoded.map(|data| data.len() as i64)).unwrap_or(self.input_bytes);
        if !(0..=MAXIMUM_BYTES / 2).contains(&expanded) {
            return Err(Refusal::Limit);
        }
        let filters = self.filters(dictionary)?;
        for (index, &filter) in filters.iter().enumerate() {
            let parameters = self.parameters(dictionary, index)?;
            predictor(set, parameters)?;
            let last = index + 1 == filters.len();
            let factor = match filter {
                b"FlateDecode" | b"Fl" => match encoded.filter(|data| index == 0 && !hides_filter(data)) {
                    Some(data) => {
                        let measure = &mut self.measure;
                        let measured = set.measure(2, |limit| measure(data, limit))?;
                        if measured.complete {
                            let rest = (data.len() as i64).saturating_sub(measured.consumed);
                            expanded = measured.length.saturating_add(rest.saturating_mul(FLATE_FACTOR));
                            1
                        } else {
                            FLATE_FACTOR
                        }
                    }
                    None => FLATE_FACTOR,
                },
                b"LZWDecode" | b"LZW" => 4096,
                b"RunLengthDecode" | b"RL" => 128,
                b"ASCIIHexDecode" | b"AHx" | b"ASCII85Decode" | b"A85" => 1,
                b"DCTDecode" | b"DCT" | b"JPXDecode" => {
                    if !image || !last {
                        return Err(Refusal::Limit);
                    }
                    1
                }
                b"CCITTFaxDecode" | b"CCF" => {
                    let parameters = parameters.filter(|_| image && last).ok_or(Refusal::Limit)?;
                    let (Some(&Value::Boolean(false)), Some(&Value::Integer(columns)), Some(&Value::Integer(rows))) =
                        (parameters.get("EndOfBlock"), parameters.get("Columns"), parameters.get("Rows"))
                    else {
                        return Err(Refusal::Limit);
                    };
                    let (width, height) = self.size(dictionary)?;
                    if columns <= 0 || rows <= 0 || columns > width || rows > height {
                        return Err(Refusal::Limit);
                    }
                    expanded = expanded.max(raster);
                    1
                }
                _ => return Err(Refusal::Limit),
            };
            if expanded > MAXIMUM_BYTES / factor {
                return Err(Refusal::Limit);
            }
            expanded *= factor;
        }
        if expanded > MAXIMUM_BYTES / 2 {
            return Err(Refusal::Limit);
        }
        set.reserve(expanded.saturating_mul(2))?;
        self.dictionary(set, at, depth + 1, false, false)?;
        if image && filters.iter().any(|&name| matches!(name, b"DCTDecode" | b"DCT" | b"JPXDecode")) {
            let header = stream.image_content.as_deref().and_then(PdfImageHeader::parse).ok_or(Refusal::Limit)?;
            let real = raster_bytes(header.width, header.height, header.bits_per_component);
            set.reserve((real - raster).max(0))?;
        }
        Ok(())
    }

    fn size(&self, dictionary: &Dictionary) -> Result<(i64, i64), Refusal> {
        match (pair(dictionary, "Width", "W"), pair(dictionary, "Height", "H")) {
            (Some(&Value::Integer(width)), Some(&Value::Integer(height))) => Ok((width, height)),
            _ => Err(Refusal::Limit),
        }
    }

    fn name(&self, value: Option<&'a Value>) -> Option<&'a [u8]> {
        match value {
            Some(Value::Name(name)) => Some(name),
            _ => None,
        }
    }

    fn filters(&self, dictionary: &'a Dictionary) -> Result<Vec<&'a [u8]>, Refusal> {
        let Some(value) = pair(dictionary, "Filter", "F") else { return Ok(Vec::new()) };
        if let Some(name) = self.name(Some(value)) {
            return Ok(vec![name]);
        }
        let &Value::Array(list) = value else { return Err(Refusal::Limit) };
        let names = self.objects.arrays.get(list).filter(|names| names.len() <= 8).ok_or(Refusal::Limit)?;
        names.iter().map(|name| self.name(Some(name)).ok_or(Refusal::Limit)).collect()
    }

    fn parameters(&self, dictionary: &'a Dictionary, index: usize) -> Result<Option<&'a Dictionary>, Refusal> {
        match pair(dictionary, "DecodeParms", "DP") {
            None | Some(Value::Null | Value::Missing) => Ok(None),
            Some(&Value::Dictionary(parameters)) if index == 0 => self.look(parameters).map(Some),
            Some(&Value::Array(list)) => {
                let list = self.objects.arrays.get(list).filter(|list| list.len() <= 8).ok_or(Refusal::Limit)?;
                match list.get(index) {
                    Some(Value::Null) => Ok(None),
                    Some(&Value::Dictionary(parameters)) => self.look(parameters).map(Some),
                    _ => Err(Refusal::Limit),
                }
            }
            Some(_) => Err(Refusal::Limit),
        }
    }
}

fn pair<'a>(dictionary: &'a Dictionary, key: &str, alternate: &str) -> Option<&'a Value> {
    dictionary.get(key).or_else(|| dictionary.get(alternate))
}

fn predictor(set: &mut WorkingSet, parameters: Option<&Dictionary>) -> Result<(), Refusal> {
    let Some(parameters) = parameters else { return Ok(()) };
    let integer = |key, usual| match parameters.get(key) {
        Some(&Value::Integer(value)) => value,
        _ => usual,
    };
    let predictor = integer("Predictor", 1);
    if !matches!(predictor, 1 | 2 | 10..=15) {
        return Err(Refusal::Limit);
    }
    let (columns, colors, bits) = (integer("Columns", 1), integer("Colors", 1), integer("BitsPerComponent", 8));
    if !(1..=65536).contains(&columns) || !(1..=32).contains(&colors) || !matches!(bits, 1 | 2 | 4 | 8 | 16) {
        return Err(Refusal::Limit);
    }
    if predictor != 1 {
        set.reserve((columns * colors * bits + 7) / 8 * 4)?;
    }
    Ok(())
}
