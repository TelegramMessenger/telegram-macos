use telegram_document_records::Preview;

pub const PARAGRAPH: u32 = 0;
pub const HEADING: u32 = 1;
pub const NUMBERS: u32 = 2;
pub const BULLETS: u32 = 3;
pub const ITEM: u32 = 4;
pub const CODE: u32 = 5;
pub const QUOTE: u32 = 6;
pub const DIVIDER: u32 = 7;
pub const TABLE: u32 = 8;
pub const HEADER_ROW: u32 = 9;
pub const ROW: u32 = 10;
pub const CELL: u32 = 11;

pub const EMPHASIS: u32 = 0x1;
pub const STRONG: u32 = 0x2;
pub const INLINE_CODE: u32 = 0x4;
pub const STRIKETHROUGH: u32 = 0x20;
pub const SOFT_BREAK: u32 = 0x40;
pub const HARD_BREAK: u32 = 0x80;
pub const HTML: u32 = 0x100;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Part {
    pub identity: u32,
    pub kind: u32,
    pub value: u32,
    pub hint: Option<&'static str>,
    pub columns: &'static [u32],
}

pub fn part(identity: u32, kind: u32) -> Part {
    Part { identity, kind, ..Part::default() }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Look<'a> {
    pub style: u32,
    pub link: Option<&'a str>,
    pub image: Option<&'a str>,
    pub title: Option<&'a str>,
}

#[derive(Clone, Default)]
struct Bytes(Vec<u8>);

impl Bytes {
    fn number(&mut self, number: u32) {
        self.0.extend(number.to_le_bytes());
    }

    fn content(&mut self, content: &[u8]) {
        self.number(content.len() as u32);
        self.0.extend(content);
    }
}

#[derive(Clone, Default)]
pub struct Draft {
    pub text: String,
    pub length: u32,
    pub count: u32,
    runs: Bytes,
    formulas: Bytes,
    pub formula_count: u32,
}

impl Draft {
    pub fn run(&mut self, text: &str, look: Look, parts: &[Part]) {
        let length = text.encode_utf16().count() as u32;
        self.raw_run(self.length, length, look, parts);
        self.text += text;
        self.length += length;
    }

    pub fn raw_run(&mut self, location: u32, length: u32, look: Look, parts: &[Part]) {
        let strings = [look.link, look.image, look.title];
        let flags = strings.iter().zip([1, 2, 4]).filter(|(string, _)| string.is_some()).map(|(_, flag)| flag);
        for number in [location, length, look.style << 3 | flags.sum::<u32>()] {
            self.runs.number(number);
        }
        strings.into_iter().flatten().for_each(|string| self.runs.content(string.as_bytes()));
        self.runs.number(parts.len() as u32);
        for part in parts {
            [part.identity, part.kind, part.value].iter().for_each(|&number| self.runs.number(number));
            self.runs.number(part.hint.is_some().into());
            part.hint.into_iter().for_each(|hint| self.runs.content(hint.as_bytes()));
            self.runs.number(part.columns.len() as u32);
            part.columns.iter().for_each(|&column| self.runs.number(column));
        }
        self.count += 1;
    }

    pub fn formula(&mut self, placeholder: &str, latex: &str, is_block: bool, picture: Option<(u32, u32, [f64; 5])>) {
        self.formulas.content(placeholder.as_bytes());
        self.formulas.content(latex.as_bytes());
        self.formulas.number(is_block.into());
        if let Some((width, height, [shown_width, shown_height, numbers @ ..])) = picture {
            let pixels = vec![7; (width * height * 4) as usize];
            let image = Preview { pixels: &pixels, width, height, size: [shown_width, shown_height] };
            self.formulas.content(&image.write().unwrap_or_default());
            numbers.iter().for_each(|number| self.formulas.0.extend(number.to_le_bytes()));
        } else {
            self.formulas.content(b"");
        }
        self.formula_count += 1;
    }

    pub fn message(&self) -> Vec<u8> {
        let mut markdown = Bytes(b"DOCMARK\x01".to_vec());
        markdown.content(self.text.as_bytes());
        markdown.number(self.count);
        markdown.0.extend(&self.runs.0);
        let mut message = Bytes(b"DOCMDPR2".to_vec());
        message.content(&markdown.0);
        message.number(self.formula_count);
        message.0.extend(&self.formulas.0);
        message.0
    }
}
