use std::{
    cell::Cell,
    env,
    fs::File as DiskFile,
    io::{self, BufReader, BufWriter, Read, Write},
};
use telegram_pdf::{File, Lexer, Object, Reference, names};

struct Expanded<'a>(&'a [u8]);

impl telegram_pdf::Unpack for Expanded<'_> {
    fn unpack(
        &self,
        filter: &str,
        _: &[u8],
        _: &telegram_pdf::Dict<'_>,
        limit: usize,
        _: &mut telegram_pdf::budget::Budget<'_>,
    ) -> Option<Vec<u8>> {
        (filter == "FlateDecode" && !self.0.is_empty() && self.0.len() <= limit).then(|| self.0.to_vec())
    }
}

#[derive(Default)]
struct Record(Vec<u8>);

impl Record {
    fn int(&mut self, n: usize) {
        self.0.extend((n as u64).to_le_bytes())
    }
    fn number(&mut self, n: f64) {
        self.0.extend(n.to_le_bytes())
    }
    fn data(&mut self, bytes: &[u8]) {
        self.int(bytes.len());
        self.0.extend_from_slice(bytes)
    }
    fn text(&mut self, text: &str) {
        self.data(text.as_bytes())
    }
    fn dict(&mut self, dict: &telegram_pdf::Dict<'_>) {
        self.int(dict.pairs().len());
        for (key, value) in dict.pairs() {
            self.data(key);
            self.object(value)
        }
    }
    fn object(&mut self, value: &Object<'_>) {
        match value {
            Object::Null => self.0.push(0),
            Object::Bool(b) => self.0.push(if *b { 2 } else { 1 }),
            Object::Number(x) => {
                self.0.push(3);
                self.number(*x)
            }
            Object::Name(name) => {
                self.0.push(4);
                self.data(name)
            }
            Object::Word(word) => {
                self.0.push(5);
                self.data(word)
            }
            Object::String(string) => {
                self.0.push(6);
                self.data(string)
            }
            Object::Array(array) => {
                self.0.push(7);
                self.int(array.len());
                for value in array.iter() {
                    self.object(value)
                }
            }
            Object::Dictionary(dict) => {
                self.0.push(8);
                self.dict(dict)
            }
            Object::Reference(r) => {
                self.0.push(9);
                self.int(r.number);
                self.int(r.generation)
            }
            Object::Stream(stream) => {
                self.0.push(10);
                self.dict(&stream.dictionary);
                self.int(stream.reference.number);
                self.int(stream.reference.generation);
                self.data(&stream.bytes);
            }
        }
    }

    fn names(&mut self) {
        let glyphs = &*names::GLYPHS;
        for table in [&names::WINDOWS, &names::MAC, &names::SYMBOL, &names::DINGBATS] {
            for ch in table.iter() {
                self.int(ch.map_or(usize::MAX, |x| x as usize))
            }
        }
        for name in glyphs.standard_codes.iter() {
            self.text(name.unwrap_or_default())
        }
        for name in glyphs.standard.iter().chain(glyphs.mac_order.iter()) {
            self.text(name)
        }
        let mut keys: Vec<_> = glyphs.scalars.keys().copied().collect();
        keys.sort_unstable();
        keys.extend(["uni0041.alt", "uni0000", "u1F607", "uniD800", "u110000", ".notdef", "unknown"]);
        for key in keys {
            self.text(key);
            let ch = glyphs.scalar(key);
            self.int(ch.map_or(usize::MAX, |x| x as usize));
            self.text(ch.and_then(|x| glyphs.name(x)).unwrap_or_default())
        }
    }

    fn run(&mut self, mode: u8, input: &[u8]) {
        if mode == 3 {
            self.names();
            return;
        }
        if mode == 1 || mode == 2 {
            let mut lexer = Lexer::new(input, mode == 2);
            for token in lexer.by_ref() {
                self.object(&token)
            }
            self.int(lexer.at);
            self.int(lexer.made);
            return;
        }
        let looks = Cell::new(0);
        let cancel = || {
            looks.set(looks.get() + 1);
            mode == 5 || (mode == 4 && looks.get() >= 20)
        };
        let (expanded, input) = if mode == 6 {
            let size = u32::from_le_bytes(input[..4].try_into().expect("size")) as usize;
            input[4..].split_at(size)
        } else {
            (&[][..], input)
        };
        let services = Expanded(expanded);
        let Some(mut file) = File::with_options(input, &cancel, &services) else {
            self.int(usize::MAX);
            self.int(looks.get());
            return;
        };
        self.int(file.pages.len());
        self.int(file.budget.left());
        self.int(file.budget.data());
        self.int(file.trailer.len());
        for (key, value) in &file.trailer {
            self.text(key);
            self.object(value)
        }
        for page in &file.pages {
            let b = page.bounds;
            for n in [b.left, b.bottom, b.right, b.top, page.unit] {
                self.number(n)
            }
            self.int(page.turns.into());
            self.number(page.size().0);
            self.number(page.size().1);
            self.int(page.dictionary.iter().count());
            for (key, value) in page.dictionary.iter() {
                self.text(key);
                self.object(value)
            }
            self.dict(&page.resources);
        }
        for number in 1..=12 {
            let value = file.resolve(Some(&Object::Reference(Reference { number, generation: 0 })));
            self.object(&value);
            if let Object::Stream(stream) = value {
                self.data(&file.plain(&stream))
            }
        }
        self.int(file.budget.left());
        self.int(file.budget.data());
        self.int(looks.get())
    }
}

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args_os().collect();
    let mut input = BufReader::new(DiskFile::open(&args[1])?);
    let mut output = BufWriter::new(DiskFile::create(&args[2])?);
    let mut data = Vec::new();
    let mut record = Record::default();
    let mut mode = [0];
    while input.read(&mut mode)? != 0 {
        let mut size = [0; 4];
        input.read_exact(&mut size)?;
        let n = u32::from_le_bytes(size) as usize;
        if n > telegram_pdf::MAX_INPUT {
            return Err(io::ErrorKind::InvalidData.into());
        }
        data.resize(n, 0);
        input.read_exact(&mut data)?;
        record.0.clear();
        record.run(mode[0], &data);
        output.write_all(&(record.0.len() as u32).to_le_bytes())?;
        output.write_all(&record.0)?;
    }
    output.flush()
}
