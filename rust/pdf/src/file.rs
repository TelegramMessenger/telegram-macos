use std::{
    collections::{BTreeMap, HashMap, HashSet},
    rc::Rc,
};

use crate::{
    Bytes, Dict, Lexer, Object, Reference, Stream, Unpack,
    budget::{Bill, Budget},
    cipher::Cipher,
    lexer::beyond_free,
    painter::Stencils,
    shading::Gradients,
    tables::{Entry, Index},
};

pub const MAX_INPUT: usize = 64 << 20;
pub const MAX_PIXELS: usize = 1 << 24;
const MOST_PAGES: usize = 100_000;
pub(crate) const MOST_OBJECTS: usize = 1 << 22;
const MOST_KEPT: usize = 1 << 16;
const MOST_ITEMS: usize = 1 << 21;
const MOST_NUMBERS: usize = 1 << 16;
const MOST_PAGE_ITEMS: usize = 1 << 22;
const DEEPEST: usize = 32;
const MOST_KEPT_BYTES: usize = 32 << 20;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PageBox {
    pub left: f64,
    pub bottom: f64,
    pub right: f64,
    pub top: f64,
}

impl PageBox {
    const LETTER: Self = Self { left: 0., bottom: 0., right: 612., top: 792. };
    pub fn width(self) -> f64 {
        self.right - self.left
    }
    pub fn height(self) -> f64 {
        self.top - self.bottom
    }
    pub fn is_empty(self) -> bool {
        let (w, h) = (self.width(), self.height());
        !(w > 0. && h > 0. && w.is_finite() && h.is_finite())
    }
    pub fn meeting(self, other: Self) -> Self {
        Self {
            left: self.left.max(other.left),
            bottom: self.bottom.max(other.bottom),
            right: self.right.min(other.right),
            top: self.top.min(other.top),
        }
    }
}

#[derive(Clone, Debug)]
pub enum PageObjects<'a> {
    Empty,
    Contents(Object<'a>),
    Selected(Dict<'a>),
}

impl<'a> PageObjects<'a> {
    fn from_page(page: &Dict<'a>) -> Self {
        if page.get("Annots").is_none() && page.get("Group").is_none() {
            return page.get("Contents").cloned().map_or(Self::Empty, Self::Contents);
        }
        let kept =
            page.pairs().iter().filter(|p| matches!(&*p.0, b"Annots" | b"Contents" | b"Group")).cloned().collect();
        Self::Selected(Dict(kept))
    }

    pub fn get(&self, key: &str) -> Option<&Object<'a>> {
        match self {
            Self::Empty => None,
            Self::Contents(contents) => (key == "Contents").then_some(contents),
            Self::Selected(dict) => dict.get(key),
        }
    }

    pub fn iter(&self) -> impl Iterator<Item = (&'static str, &Object<'a>)> {
        ["Annots", "Contents", "Group"].into_iter().filter_map(|key| self.get(key).map(|v| (key, v)))
    }
}

#[derive(Clone, Debug)]
pub struct Page<'a> {
    pub dictionary: PageObjects<'a>,
    pub resources: Dict<'a>,
    pub bounds: PageBox,
    pub turns: u8,
    pub unit: f64,
}

impl Page<'_> {
    pub fn size(&self) -> (f64, f64) {
        let w = self.bounds.width() * self.unit;
        let h = self.bounds.height() * self.unit;
        if self.turns % 2 == 1 { (h, w) } else { (w, h) }
    }
}

struct Decoding<'a> {
    bytes: Bytes<'a>,
    bill: Bill,
}

#[derive(Default)]
struct Visited {
    ordinary: Vec<u64>,
    other: HashSet<Reference>,
    open: Vec<Reference>,
    counted: usize,
}

impl Visited {
    fn insert(&mut self, reference: Reference) -> bool {
        if reference.generation != 0 || reference.number >= MOST_OBJECTS {
            return self.other.insert(reference);
        }
        let slot = reference.number / 64;
        if self.ordinary.len() <= slot {
            self.ordinary.resize(slot + 1, 0)
        }
        let bit = 1 << (reference.number % 64);
        let fresh = self.ordinary[slot] & bit == 0;
        self.ordinary[slot] |= bit;
        fresh
    }
}

pub struct File<'a> {
    pub(crate) bytes: &'a [u8],
    pub(crate) base: usize,
    pub(crate) entries: Index<Entry>,
    known: Index<Object<'a>>,
    pub(crate) stencils: Stencils,
    pub(crate) gradients: Gradients<'a>,
    decoded: HashMap<Reference, Option<Decoding<'a>>>,
    kept_bytes: usize,
    opening: Vec<usize>,
    pub(crate) packs: HashMap<usize, Index<Object<'a>>>,
    pub(crate) repaired: bool,
    pub(crate) cipher: Option<Cipher>,
    items: usize,
    nodes: usize,
    page_items: usize,
    pub trailer: BTreeMap<String, Object<'a>>,
    pub pages: Vec<Page<'a>>,
    pub budget: Budget<'a>,
    pub(crate) unpacker: &'a dyn Unpack,
}

pub(crate) fn find(bytes: &[u8], word: &[u8]) -> Option<usize> {
    let len = word.len();
    if len == 0 || len > bytes.len() {
        return None;
    }
    let first = word[0];
    let limit = bytes.len() - len + 1;
    if len == 1 {
        let (chunks, tail) = bytes[..limit].as_chunks::<32>();
        for (idx, chunk) in chunks.iter().enumerate() {
            let mut any = false;
            for &b in chunk {
                any |= b == first;
            }
            if any {
                return Some(idx * 32 + chunk.iter().position(|&b| b == first)?);
            }
        }
        return tail.iter().position(|&b| b == first).map(|i| chunks.len() * 32 + i);
    }
    let last_idx = len - 1;
    let last = word[last_idx];
    let mid = &word[1..last_idx];
    let first_chunks = bytes[..limit].as_chunks::<32>().0;
    let last_chunks = bytes[last_idx..].as_chunks::<32>().0;
    for (idx, (a, b)) in first_chunks.iter().zip(last_chunks).enumerate() {
        let mut any = false;
        for i in 0..32 {
            any |= (a[i] == first) & (b[i] == last);
        }
        if any {
            for i in 0..32 {
                if a[i] == first && b[i] == last {
                    let pos = idx * 32 + i;
                    if mid.is_empty() || &bytes[pos + 1..pos + last_idx] == mid {
                        return Some(pos);
                    }
                }
            }
        }
    }
    for at in first_chunks.len() * 32..limit {
        if bytes[at] == first
            && bytes[at + last_idx] == last
            && (mid.is_empty() || &bytes[at + 1..at + last_idx] == mid)
        {
            return Some(at);
        }
    }
    None
}

impl<'a> File<'a> {
    pub fn open(bytes: &'a [u8]) -> Option<Self> {
        Self::with_options(bytes, &|| false, &())
    }

    pub fn with_options(bytes: &'a [u8], cancelled: &'a dyn Fn() -> bool, unpacker: &'a dyn Unpack) -> Option<Self> {
        if bytes.len() > MAX_INPUT {
            return None;
        }
        let base = find(&bytes[..bytes.len().min(4096)], b"%PDF-")?;
        let mut file = Self {
            bytes,
            base,
            entries: Index::default(),
            known: Index::default(),
            stencils: Stencils::default(),
            gradients: Gradients::default(),
            decoded: HashMap::new(),
            kept_bytes: 0,
            opening: Vec::new(),
            packs: HashMap::new(),
            repaired: false,
            cipher: None,
            items: 0,
            nodes: 0,
            page_items: 0,
            trailer: BTreeMap::new(),
            pages: Vec::new(),
            budget: Budget::new((1 << 27) + bytes.len() * 12, cancelled),
            unpacker,
        };
        if !file.read_tables() || !file.open_root() {
            file.repair();
            if !file.open_root() {
                return None;
            }
        }
        (!file.budget.stopped()).then_some(file)
    }

    pub fn size(&self, index: usize) -> Option<(f64, f64)> {
        self.pages.get(index).map(Page::size)
    }

    pub fn is_encrypted(&self) -> bool {
        self.cipher.is_some()
    }

    pub fn keeps_metadata(&self) -> bool {
        self.cipher.as_ref().is_some_and(|cipher| cipher.keeps_metadata)
    }

    pub fn decrypt_stream(&mut self, offset: usize, len: usize, reference: Reference) -> Option<Vec<u8>> {
        let end = offset.checked_add(len)?;
        let slice = self.bytes.get(offset..end)?;
        let Some(cipher) = self.cipher.as_ref() else {
            return Some(slice.to_vec());
        };
        if self.budget.charge(slice.len(), 4) {
            Some(cipher.decrypt(slice, reference, false))
        } else {
            Some(Vec::new())
        }
    }

    pub(crate) fn clear_cache(&mut self) {
        self.known = Index::default();
        self.stencils = Stencils::default();
        self.gradients = Gradients::default();
        self.decoded.clear();
        self.kept_bytes = 0;
        self.budget.void();
        self.packs.clear();
        self.items = 0;
    }

    pub(crate) fn root(&mut self) -> Option<Dict<'a>> {
        self.dictionary(self.trailer.get("Root").cloned().as_ref())
    }

    fn open_root(&mut self) -> bool {
        let Some(root) = self.root() else { return false };
        if let Some(encryption) = self.dictionary(self.trailer.get("Encrypt").cloned().as_ref())
            && self.cipher.is_none()
        {
            let ids = self.array(self.trailer.get("ID").cloned().as_ref());
            let id = self.resolve(ids.as_ref().and_then(|a| a.first()));
            let resolved =
                Dict::new(encryption.pairs().iter().map(|(k, v)| (k.clone(), self.resolve(Some(v)))).collect());
            let Some(cipher) = Cipher::new(&resolved, id.string().unwrap_or_default(), self) else { return false };
            self.cipher = Some(cipher);
            self.decoded.clear();
            self.kept_bytes = 0;
            self.known = Index::default();
            self.packs.clear();
        }
        self.pages.clear();
        self.nodes = 0;
        self.page_items = 0;
        let counted = self.dictionary(root.get("Pages")).and_then(|tree| self.integer(tree.get("Count")));
        let counted = counted.and_then(|count| usize::try_from(count).ok()).unwrap_or_default();
        self.collect(root.get("Pages"), [None; 4], 0, &mut Visited { counted, ..Visited::default() });
        if self.pages.is_empty() && self.repaired {
            for n in self.entries.numbers() {
                if self.budget.left() == 0 || self.pages.len() >= MOST_PAGES {
                    break;
                }
                if let Some(page) = self.dictionary(Some(&Object::indirect(n)))
                    && self.resolve(page.get("Type")).name() == Some("Page")
                {
                    let mut family = vec![page];
                    while family.len() < 64
                        && let Some(parent) = family.last().and_then(|node| self.dictionary(node.get("Parent")))
                    {
                        family.push(parent);
                    }
                    let inherited = family.iter().rev().fold([None; 4], |above, node| Self::attributes(node, above));
                    self.add_page(&family[0], inherited);
                }
            }
        }
        !self.pages.is_empty()
    }

    fn attributes<'b>(dict: &'b Dict<'a>, mut inherited: [Option<&'b Object<'a>>; 4]) -> [Option<&'b Object<'a>>; 4] {
        for (slot, key) in inherited.iter_mut().zip(["Resources", "MediaBox", "CropBox", "Rotate"]) {
            if let Some(value) = dict.get(key) {
                *slot = Some(value)
            }
        }
        inherited
    }

    fn collect(
        &mut self,
        node: Option<&Object<'a>>,
        inherited: [Option<&Object<'a>>; 4],
        depth: usize,
        seen: &mut Visited,
    ) {
        self.nodes += 1;
        if depth >= 64 || self.pages.len() >= MOST_PAGES || self.nodes > MOST_PAGES * 2 || !self.budget.spend(64) {
            return;
        }
        let reference = node.and_then(Object::reference);
        if let Some(reference) = reference
            && !seen.insert(reference)
            && (self.pages.len() >= seen.counted || seen.open.contains(&reference))
        {
            return;
        }
        let Some(dict) = self.dictionary(node) else { return };
        let attributes = Self::attributes(&dict, inherited);
        if let Some(children) = self.array(dict.get("Kids"))
            && self.resolve(dict.get("Type")).name() != Some("Page")
        {
            seen.open.extend(reference);
            for child in children.iter() {
                if self.nodes > MOST_PAGES * 2 {
                    break;
                }
                self.collect(Some(child), attributes, depth + 1, seen)
            }
            if reference.is_some() {
                seen.open.pop();
            }
        } else {
            self.add_page(&dict, attributes)
        }
    }

    fn add_page(&mut self, page: &Dict<'a>, [resources, media, crop, rotate]: [Option<&Object<'a>>; 4]) {
        let media = self.bounds(media).filter(|b| !b.is_empty()).unwrap_or(PageBox::LETTER);
        let bounds = self.bounds(crop).map(|b| b.meeting(media)).filter(|b| !b.is_empty()).unwrap_or(media);
        let turns = (self.integer(rotate).unwrap_or_default().rem_euclid(360) / 90) as u8;
        let resources = self.dictionary(resources).unwrap_or_default();
        if self.page_items >= MOST_PAGE_ITEMS {
            return;
        }
        let dictionary = PageObjects::from_page(page);
        self.page_items += 1
            + dictionary.iter().map(|(_, v)| v.weight()).sum::<usize>()
            + resources.pairs().iter().map(|p| p.1.weight()).sum::<usize>();
        let unit = self.number(page.get("UserUnit")).unwrap_or(1.).clamp(0.01, 1000.);
        self.pages.push(Page { dictionary, resources, bounds, turns, unit })
    }

    pub fn resolve(&mut self, value: Option<&Object<'a>>) -> Object<'a> {
        let mut value = value.cloned().unwrap_or_default();
        for _ in 0..32 {
            let Object::Reference(reference) = value else { return value };
            value = self.load(reference.number);
        }
        Object::Null
    }

    pub fn number(&mut self, value: Option<&Object<'a>>) -> Option<f64> {
        self.resolve(value).number().filter(|x| x.is_finite())
    }
    pub fn integer(&mut self, value: Option<&Object<'a>>) -> Option<i64> {
        self.resolve(value).integer()
    }
    pub fn name(&mut self, value: Option<&Object<'a>>) -> Option<Bytes<'a>> {
        if let Object::Name(name) = self.resolve(value) { Some(name) } else { None }
    }
    pub fn array(&mut self, value: Option<&Object<'a>>) -> Option<Rc<[Object<'a>]>> {
        if let Object::Array(values) = self.resolve(value)
            && self.budget.charge(values.len(), 2)
        {
            Some(values)
        } else {
            None
        }
    }
    pub fn numbers(&mut self, value: Option<&Object<'a>>) -> Option<Vec<f64>> {
        Some(self.array(value)?.iter().take(MOST_NUMBERS).map(|o| self.number(Some(o)).unwrap_or(0.)).collect())
    }
    pub fn dictionary(&mut self, value: Option<&Object<'a>>) -> Option<Dict<'a>> {
        match self.resolve(value) {
            Object::Dictionary(dict) => Some(dict),
            Object::Stream(stream) => Some(stream.dictionary.clone()),
            _ => None,
        }
    }
    pub fn stream(&mut self, value: Option<&Object<'a>>) -> Option<Rc<Stream<'a>>> {
        if let Object::Stream(stream) = self.resolve(value) { Some(stream) } else { None }
    }
    pub fn bounds(&mut self, value: Option<&Object<'a>>) -> Option<PageBox> {
        let sides = self.array(value)?;
        let mut values = [0.; 4];
        for (i, side) in sides.iter().take(MOST_NUMBERS).enumerate() {
            let n = match side {
                Object::Number(n) if n.is_finite() => *n,
                Object::Reference(_) => self.number(Some(side)).unwrap_or_default(),
                _ => 0.,
            };
            if i < 4 {
                values[i] = n
            }
        }
        if sides.len() < 4 {
            return None;
        }
        let [a, b, c, d] = values;
        Some(PageBox { left: a.min(c), bottom: b.min(d), right: a.max(c), top: b.max(d) })
    }

    pub fn matrix(&mut self, value: Option<&Object<'a>>) -> [f64; 6] {
        self.numbers(value).and_then(|v| v.get(..6)?.try_into().ok()).unwrap_or([1., 0., 0., 1., 0., 0.])
    }

    pub(crate) fn kept_data(&mut self, stream: &Stream<'a>) -> Option<Bytes<'a>> {
        match self.decoded.get(&stream.reference) {
            Some(Some(kept)) if self.budget.repeat(&kept.bill) => {
                let bytes = kept.bytes.clone();
                return (self.budget.left() != 0).then_some(bytes);
            }
            Some(_) => {}
            None => {
                self.decoded.insert(stream.reference, None);
                return self.data(stream);
            }
        }
        let (bytes, bill) = Budget::record(self, |file| file.data(stream));
        let bytes = bytes?;
        if let Some(bill) = bill
            && bytes.len() <= MOST_KEPT_BYTES - self.kept_bytes
        {
            self.kept_bytes += bytes.len();
            self.decoded.insert(stream.reference, Some(Decoding { bytes: bytes.clone(), bill }));
        }
        Some(bytes)
    }

    pub fn load(&mut self, number: usize) -> Object<'a> {
        if let Some(value) = self.known.get(number) {
            return value.clone();
        }
        let Some(&entry) = self.entries.get(number) else { return Object::Null };
        if self.opening.len() >= DEEPEST || self.budget.left() == 0 || self.opening.contains(&number) {
            return Object::Null;
        }
        self.budget.pause();
        self.opening.push(number);
        let value = match entry {
            Entry::Free => None,
            Entry::Place(offset) => self.read(number, offset).or_else(|| {
                if self.repaired || self.budget.left() == 0 {
                    return None;
                }
                self.repair();
                let &Entry::Place(offset) = self.entries.get(number)? else { return None };
                self.read(number, offset)
            }),
            Entry::Packed(stream) => {
                let objects = if self.pack(stream) { self.packs.get(&stream) } else { None };
                objects.and_then(|objects| objects.get(number)).cloned()
            }
        }
        .unwrap_or_default();
        self.opening.pop();
        self.budget.resume();
        if self.budget.left() != 0 {
            if self.known.len() >= MOST_KEPT || self.items > MOST_ITEMS {
                self.clear_cache()
            }
            self.known.insert(number, value.clone());
        }
        value
    }

    pub(crate) fn read(&mut self, number: usize, place: usize) -> Option<Object<'a>> {
        let mut lexer = Lexer::at(self.bytes, place, true);
        let result = self.read_object(number, &mut lexer);
        self.count(&lexer, place);
        result
    }

    fn read_object(&mut self, number: usize, lexer: &mut Lexer<'a>) -> Option<Object<'a>> {
        if self.budget.left() == 0 || lexer.integer()? != number {
            return None;
        }
        let reference = Reference { number, generation: lexer.integer()? };
        if lexer.next()?.word() != Some("obj") {
            return None;
        }
        let mut object = lexer.next().unwrap_or_default();
        if matches!(object, Object::Word(_)) {
            return Some(Object::Null);
        }
        if let Object::Dictionary(dict) = &object {
            lexer.skip_space();
            if lexer.starts(b"stream") {
                let start = lexer.at + 6;
                let (offset, raw) = self.stream_body(dict, start);
                self.decrypt(&mut object, reference);
                let Object::Dictionary(dictionary) = object else { return None };
                return Some(Object::Stream(Rc::new(Stream { dictionary, bytes: Bytes::new(raw), offset, reference })));
            }
        }
        self.decrypt(&mut object, reference);
        Some(object)
    }

    fn stream_body(&mut self, dict: &Dict<'a>, mut start: usize) -> (usize, &'a [u8]) {
        let bytes = self.bytes;
        let first = start;
        while bytes.get(start) == Some(&32) {
            start += 1
        }
        self.budget.spend(beyond_free(start - first));
        start += usize::from(bytes.get(start) == Some(&13));
        start += usize::from(bytes.get(start) == Some(&10));
        let data = &bytes[start..];
        if let Some(length) =
            self.integer(dict.get("Length")).and_then(|n| usize::try_from(n).ok()).filter(|&n| n > 0 && n <= data.len())
        {
            let mut check = Lexer::at(data, length, false);
            check.skip_space();
            self.budget.spend(beyond_free(check.at - length));
            if check.starts(b"endstream") || check.starts(b"endobj") {
                return (start, &data[..length]);
            }
        }
        let mark = find(data, b"endstream");
        let mut end = mark.or_else(|| find(data, b"endobj")).unwrap_or(data.len());
        self.budget.spend(mark.unwrap_or(data.len()));
        if end > 0 && data[end - 1] == 10 {
            end -= 1
        }
        if end > 0 && data[end - 1] == 13 {
            end -= 1
        }
        (start, &data[..end])
    }

    pub(crate) fn count(&mut self, lexer: &Lexer<'_>, from: usize) {
        self.items += lexer.made;
        self.budget.spend(lexer.at - from + lexer.looked + 64);
        self.budget.charge(lexer.made, 24);
    }

    fn decrypt(&mut self, object: &mut Object<'a>, reference: Reference) {
        let Some(cipher) = &self.cipher else { return };
        match object {
            Object::String(bytes) => {
                *bytes = if self.budget.charge(bytes.len() + 128, 4) {
                    Bytes::owned(cipher.decrypt(bytes, reference, true))
                } else {
                    Bytes::new(&[])
                };
            }
            Object::Array(array) => {
                for value in Rc::make_mut(array) {
                    self.decrypt(value, reference)
                }
            }
            Object::Dictionary(dict) => {
                for (_, value) in Rc::make_mut(&mut dict.0) {
                    self.decrypt(value, reference)
                }
            }
            _ => {}
        }
    }

    pub fn plain(&mut self, stream: &Stream<'a>) -> Bytes<'a> {
        if self.cipher.is_none() || self.name(stream.dictionary.get("Type")).as_deref() == Some(b"XRef") {
            return stream.bytes.clone();
        }
        if self.cipher.as_ref().is_some_and(|cipher| cipher.keeps_metadata)
            && self.name(stream.dictionary.get("Type")).as_deref() == Some(b"Metadata")
        {
            return stream.bytes.clone();
        }
        let Some(cipher) = self.cipher.as_ref() else { return stream.bytes.clone() };
        if self.budget.charge(stream.bytes.len(), 4) {
            Bytes::owned(cipher.decrypt(&stream.bytes, stream.reference, false))
        } else {
            Bytes::new(&[])
        }
    }

    pub(crate) fn pack(&mut self, number: usize) -> bool {
        if self.packs.contains_key(&number) {
            return true;
        }
        self.packs.insert(number, Index::default());
        let Some(&Entry::Place(place)) = self.entries.get(number) else { return false };
        let Some(Object::Stream(stream)) = self.read(number, place) else { return false };
        let Some(count) = self.integer(stream.dictionary.get("N")) else { return false };
        let Some(first) = self.integer(stream.dictionary.get("First")) else { return false };
        let (Ok(count), Ok(first)) = (usize::try_from(count), usize::try_from(first)) else { return false };
        if count > MOST_OBJECTS {
            return false;
        }
        let Some(data) = self.data(&stream) else { return false };
        let mut header = Lexer::new(&data[..first.min(data.len())], false);
        let mut objects = Index::default();
        let start = self.items;
        for _ in 0..count {
            if self.items - start > MOST_ITEMS || self.budget.left() == 0 {
                break;
            }
            let (Some(id), Some(offset)) = (header.integer(), header.integer()) else { break };
            let mut lexer = Lexer::from_bytes(data.clone(), true);
            lexer.at = first + offset;
            let value = lexer.next();
            self.count(&lexer, first + offset);
            if let Some(value) = value
                && !matches!(value, Object::Word(_))
            {
                objects.insert(id, value)
            }
        }
        self.packs.insert(number, objects);
        true
    }
}

impl Object<'_> {
    pub(crate) fn indirect(number: usize) -> Self {
        Self::Reference(Reference { number, generation: 0 })
    }
}

#[cfg(test)]
mod kept_tests {
    use super::*;

    const DOCUMENT: &[u8] = b"%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page /Parent 2 0 R >> endobj\n4 0 obj << /Length 9 /Filter /ASCIIHexDecode >> stream\n41424344>\nendstream endobj\n";

    #[test]
    fn a_kept_stream_gives_the_same_bytes_and_costs_the_same() {
        let mut file = File::open(DOCUMENT).unwrap();
        let stream = file.stream(Some(&Object::indirect(4))).unwrap();
        let mut costs = Vec::new();
        for _ in 0..4 {
            let (work, data) = (file.budget.left(), file.budget.data());
            assert_eq!(&*file.kept_data(&stream).unwrap(), b"ABCD");
            costs.push((work - file.budget.left(), data - file.budget.data()));
        }
        assert!(costs.iter().all(|&cost| cost == costs[0]));
        assert_eq!(file.kept_bytes, 4);
        file.budget = Budget::new(costs[0].0, &|| false);
        file.kept_data(&stream);
        assert_eq!(file.budget.left(), 0);
    }

    #[test]
    fn find_matches_reference_across_lengths_alignments_and_overlaps() {
        fn reference(bytes: &[u8], word: &[u8]) -> Option<usize> {
            let mut at = 0;
            while at + word.len() <= bytes.len() {
                at += bytes[at..=bytes.len() - word.len()].iter().position(|&b| b == word[0])?;
                if bytes[at..].starts_with(word) {
                    return Some(at);
                }
                at += 1;
            }
            None
        }

        assert_eq!(find(b"", b""), None);
        assert_eq!(find(b"", b"a"), None);
        assert_eq!(find(b"abc", b"abcd"), None);
        assert_eq!(find(b"abc", b"abc"), Some(0));

        let needles: &[&[u8]] = &[b"x", b"ab", b"aba", b"end", b"eexec", b"endobj", b"endstream", b"/FontMatrix", b"aaab"];
        for &needle in needles {
            for hay_len in 0..=80 {
                let mut miss = vec![b'a'; hay_len];
                assert_eq!(find(&miss, needle), reference(&miss, needle), "miss len={hay_len} needle={needle:?}");
                if hay_len >= needle.len() {
                    for pos in 0..=hay_len - needle.len() {
                        miss.fill(needle[0]);
                        if needle.len() > 1 {
                            for i in (0..hay_len).step_by(3) {
                                miss[i] = needle[needle.len() - 1];
                            }
                        }
                        miss[pos..pos + needle.len()].copy_from_slice(needle);
                        assert_eq!(
                            find(&miss, needle),
                            reference(&miss, needle),
                            "hit len={hay_len} pos={pos} needle={needle:?}"
                        );
                    }
                }
            }
        }

        let mut state = 0x2545_f491_4f6c_dd1du64;
        let alphabet = b"abcefdmnsrt/() ";
        for len in [31, 32, 33, 63, 64, 65, 200] {
            let data: Vec<u8> = (0..len)
                .map(|_| {
                    state ^= state << 13;
                    state ^= state >> 7;
                    state ^= state << 17;
                    alphabet[(state >> 16) as usize % alphabet.len()]
                })
                .collect();
            for &needle in needles {
                assert_eq!(find(&data, needle), reference(&data, needle), "rand len={len} needle={needle:?}");
            }
        }
    }
}
