use crate::{
    Dict, File, Lexer, Object,
    file::{MOST_OBJECTS, find},
    space,
};
use std::collections::{HashMap, HashSet, btree_map};

#[derive(Clone, Copy)]
pub(crate) enum Entry {
    Free,
    Place(usize),
    Packed(usize),
}

pub(crate) struct Index<T> {
    dense: Vec<Option<T>>,
    sparse: HashMap<usize, T>,
    count: usize,
}

impl<T> Default for Index<T> {
    fn default() -> Self {
        Self { dense: Vec::new(), sparse: HashMap::new(), count: 0 }
    }
}

impl<T> Index<T> {
    pub(crate) fn get(&self, n: usize) -> Option<&T> {
        if let Some(Some(value)) = self.dense.get(n) {
            return Some(value);
        }
        self.sparse.get(&n)
    }

    pub(crate) fn len(&self) -> usize {
        self.count
    }

    pub(crate) fn numbers(&self) -> Vec<usize> {
        let mut keys = Vec::with_capacity(self.count);
        keys.extend(self.dense.iter().enumerate().filter_map(|(n, v)| v.as_ref().map(|_| n)));
        if !self.sparse.is_empty() {
            keys.extend(self.sparse.keys().copied());
            keys.sort_unstable()
        }
        keys
    }

    pub(crate) fn insert(&mut self, n: usize, value: T) {
        if n <= self.dense.len() + 32 && n <= self.count * 2 + 8 {
            if n >= self.dense.len() {
                self.dense.resize_with(n + 1, || None)
            }
            if self.dense[n].replace(value).is_none() && self.sparse.remove(&n).is_none() {
                self.count += 1
            }
        } else if self.sparse.insert(n, value).is_none() {
            self.count += 1
        }
    }
}

fn may_contain_header(block: &[u8; 33]) -> bool {
    let mut found = false;
    for i in 0..32 {
        let before = block[i];
        let byte = block[i + 1];
        found |= ((before <= 32) | (before == b'j') | (before == b'>')) & (byte.is_ascii_digit() | (byte == b't'));
    }
    found
}

impl<'a> File<'a> {
    fn add(&mut self, number: usize, entry: Entry) {
        if self.entries.len() >= MOST_OBJECTS {
            return;
        }
        if number == self.entries.dense.len() && self.entries.sparse.is_empty() {
            self.entries.dense.push(Some(entry));
            self.entries.count += 1;
        } else if self.entries.get(number).is_none() {
            self.entries.insert(number, entry)
        }
    }

    pub(crate) fn read_tables(&mut self) -> bool {
        let begin = self.bytes.len().saturating_sub(4096);
        let Some(at) = self.bytes[begin..].windows(9).rposition(|s| s == b"startxref") else { return false };
        let Some(first) = Lexer::at(self.bytes, begin + at + 9, false).integer() else { return false };
        let mut seen = HashSet::new();
        let mut waiting = vec![first as i64];
        while let Some(offset) = waiting.pop() {
            if !seen.insert(offset) || seen.len() >= 4096 {
                continue;
            }
            let Some(table) =
                self.table(offset + self.base as i64).or_else(|| if self.base > 0 { self.table(offset) } else { None })
            else {
                return false;
            };
            for (key, value) in table.pairs() {
                if let btree_map::Entry::Vacant(entry) = self.trailer.entry(key.text().to_owned()) {
                    entry.insert(value.clone());
                }
            }
            for key in ["Prev", "XRefStm"] {
                if let Some(offset) = table.get(key).and_then(Object::integer) {
                    waiting.push(offset)
                }
            }
        }
        self.trailer.contains_key("Root")
    }

    fn table(&mut self, place: i64) -> Option<Dict<'a>> {
        let place = usize::try_from(place).ok()?;
        if place >= self.bytes.len() {
            return None;
        }
        let mut lexer = Lexer::at(self.bytes, place, true);
        lexer.skip_space();
        let table = if self.budget.left() == 0 {
            None
        } else if lexer.starts(b"xref") {
            self.classic(&mut lexer)
        } else {
            self.table_stream(lexer.at)
        };
        self.count(&lexer, place);
        table
    }

    fn classic(&mut self, lexer: &mut Lexer<'a>) -> Option<Dict<'a>> {
        lexer.at += 4;
        loop {
            lexer.skip_space();
            if lexer.starts(b"trailer") {
                break;
            }
            let mut first = lexer.integer()?;
            let count = lexer.integer().filter(|&count| count <= MOST_OBJECTS)?;
            for index in 0..count {
                let (offset, generation, used) = self.classic_entry(lexer)?;
                if index == 0 && !used && first == 1 && offset == 0 && generation == 65535 {
                    first = 0
                }
                self.add(
                    first + index,
                    if used && offset > 0 { Entry::Place(offset + self.base) } else { Entry::Free },
                );
            }
        }
        lexer.at += 7;
        if let Object::Dictionary(dict) = lexer.next()? { Some(dict) } else { None }
    }

    fn classic_entry(&self, lexer: &mut Lexer<'a>) -> Option<(usize, usize, bool)> {
        lexer.skip_space();
        if let Some(row) = self.bytes[lexer.at..].first_chunk::<18>()
            && &row[10..] == b" 00000 n"
            && row[..10].iter().all(u8::is_ascii_digit)
        {
            let offset = row[..10].iter().fold(0, |value, byte| value * 10 + usize::from(byte - b'0'));
            lexer.at += 18;
            return Some((offset, 0, true));
        }
        let offset = lexer.integer()?;
        let generation = lexer.integer()?;
        lexer.skip_space();
        let used = *self.bytes.get(lexer.at)? == b'n';
        lexer.at += 1;
        Some((offset, generation, used))
    }

    fn table_stream(&mut self, place: usize) -> Option<Dict<'a>> {
        let number = Lexer::at(self.bytes, place, false).integer()?;
        let Object::Stream(stream) = self.read(number, place)? else { return None };
        let widths = self.numbers(stream.dictionary.get("W"))?;
        let &[a, b, c, ..] = widths.as_slice() else { return None };
        let [a, b, c] = [a, b, c].map(|x| x.clamp(0., 8.) as usize);
        let data = self.data(&stream)?;
        let size = a + b + c;
        if size == 0 {
            return None;
        }
        let sections =
            self.numbers(stream.dictionary.get("Index")).unwrap_or_else(|| vec![0., (data.len() / size) as f64]);
        let mut rows = data.chunks_exact(size);
        let field = |part: &[u8]| part.iter().fold(0u64, |acc, &x| acc << 8 | u64::from(x));
        for section in sections.as_chunks::<2>().0 {
            let base = section[0].clamp(0., 1e9) as usize;
            for (i, row) in rows.by_ref().take(section[1].clamp(0., 1e9) as usize).enumerate() {
                if self.entries.len() >= MOST_OBJECTS {
                    break;
                }
                let kind = if a == 0 { 1 } else { field(&row[..a]) };
                let first = field(&row[a..a + b]);
                if first >= 1 << 48 {
                    continue;
                }
                self.add(
                    base + i,
                    match kind {
                        1 => Entry::Place(first as usize + self.base),
                        2 => Entry::Packed(first as usize),
                        _ => Entry::Free,
                    },
                );
            }
        }
        Some(stream.dictionary.clone())
    }

    fn repair_dict(&mut self, start: usize, skip: usize) {
        let mut lexer = Lexer::at(self.bytes, start + skip, true);
        if let Some(Object::Dictionary(dict)) = lexer.next() {
            self.trailer.extend(dict.pairs().iter().map(|(k, v)| (k.text().to_owned(), v.clone())));
        }
        self.budget.spend(lexer.at - start + lexer.made * 4);
    }

    pub(crate) fn repair(&mut self) {
        self.repaired = true;
        self.entries = Index::default();
        self.clear_cache();
        let bytes = self.bytes;
        self.budget.spend(bytes.len());
        let mut packed = Vec::new();
        let mut at = 0;
        let mut next = 1;
        while at < bytes.len() && self.entries.len() < MOST_OBJECTS && self.budget.left() != 0 {
            if at >= next
                && let Some(block) = bytes[at - 1..].first_chunk()
            {
                next = at + 32;
                if !may_contain_header(block) {
                    at = next;
                    continue;
                }
            }
            let start = at == 0 || space(bytes[at - 1]) || matches!(bytes[at - 1], b'j' | b'>');
            if start && bytes[at].is_ascii_digit() {
                let mut lexer = Lexer::at(bytes, at, false);
                let first = at;
                if let Some(number) = lexer.integer()
                    && bytes.get(lexer.at).is_some_and(|&b| space(b))
                    && lexer.integer().is_some_and(|g| g < 65536)
                {
                    lexer.skip_space();
                    if lexer.starts(b"obj") {
                        self.entries.insert(number, Entry::Place(at));
                        at = lexer.at + 3;
                        let head = &bytes[at..bytes.len().min(at + 400)];
                        if head.contains(&b'O') && find(head, b"/ObjStm").is_some() {
                            packed.push(number)
                        }
                        if head.contains(&b'X') && find(head, b"/XRef").is_some() {
                            self.repair_dict(at, 0)
                        }
                        self.budget.spend(lexer.at - first);
                        continue;
                    }
                }
                while at < bytes.len() && bytes[at].is_ascii_digit() {
                    at += 1
                }
                self.budget.spend(lexer.at - first);
            } else if start && bytes[at..].starts_with(b"trailer") {
                self.repair_dict(at, 7);
                at += 7;
            } else {
                at += 1
            }
        }
        if self.cipher.is_some() || !self.trailer.contains_key("Encrypt") {
            let mut seen = HashSet::new();
            for number in packed {
                if seen.insert(number)
                    && self.pack(number)
                    && let Some(objects) = self.packs.get(&number)
                {
                    for id in objects.numbers() {
                        self.add(id, Entry::Packed(number))
                    }
                }
            }
        }
        if self.root().is_none_or(|dict| dict.get("Pages").is_none()) {
            for number in self.entries.numbers() {
                if self.budget.left() == 0 {
                    break;
                }
                let object = Object::indirect(number);
                if let Some(dict) = self.dictionary(Some(&object))
                    && self.resolve(dict.get("Type")).name() == Some("Catalog")
                {
                    self.trailer.insert("Root".into(), object);
                }
            }
        }
    }
}
