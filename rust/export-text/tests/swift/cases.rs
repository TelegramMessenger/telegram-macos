pub struct Case(pub Vec<u8>);

#[rustfmt::skip]
const PIECES: [&str; 96] = [
    "&", "<", ">", "\"", "'", "\\", "/", "%", "#", "\n", "\r", "\r\n", "\t", "\0", "\u{1}", "\u{1F}", "\u{7F}", " ",
    ".", "..", ":", "*", "?", "|", "a", "b ", "Hello ", "Привет ", "й", "и\u{306}", "é", "e\u{301}", "\u{301}",
    "\u{300}\u{323}", "\u{903}", "\u{FE0F}", "\u{200C}", "\u{200D}", "\u{200B}", "\u{2028}", "\u{2029}", "\u{2027}",
    "\u{202E}", "\u{2066}", "\u{61C}", "\u{200F}", "\u{600}", "\u{A0}", "\u{3000}", "\u{85}", "\u{FEFF}", "\u{FFFD}",
    "\u{10FFFF}", "👨‍👩‍👧", "👍🏽", "🏽", "🇺🇿", "🇺", "❤️", "#️⃣", "中文", "각", "\u{1100}\u{1161}\u{11A8}", "ﬁ", "ß", "İ",
    "ı", "क्षि", "مرحبا ", "שלום", "\u{E0041}", "\u{1D15E}", "\u{212B}", "\u{37E}", "&amp;", "&#39;", "</script>",
    "<!--", "-->", "<script>alert(1)</script>", "\" onload=\"x", "javascript:", "{{title}}", "{{", "}}", "]]>", "../",
    "..\\", "%2e%2e", "file://", "C:\\", "\u{E9}\u{301}", "x", "1", "_", "-",
];
#[rustfmt::skip]
const NAMES: [&str; 40] = [
    "", ".", "..", "...", " ", "CON", "con", "NUL", "nul.txt", "com1.tar.gz", "COM¹", "lpt9 ", "LPT0", "COM10",
    "conin$", "CONOUT$.log", "AUX .x", "PRN.", "cоn", "conın$", "report.pdf", "a.b.c", ".hidden", ".hidden.txt",
    "name.", "name. ", "name .", "a/b\\c", "a\u{301}.\u{301}b", "a.\u{200D}pdf", "a\u{600}.pdf", "Tom & Co. . ",
    "a.library-ms", "a.p d", "a.пдф", "\u{202E}gnp.exe", "\u{A0}x\u{3000}", "a.\u{301}", "x\u{600} ", "x\u{600}.",
];
const REPEATED: [&str; 14] =
    ["a", "ж", "й", "и\u{306}", "😀", "👨‍👩‍👧", "é", "e\u{301}", "각", "\u{1D15E}", "a ", " ", "\u{301}", "🇺🇿"];
const PREFIXES: [&str; 8] = ["", "1_", "12_", "-2147483648_", "ChatExport_", "0001_", "й_", "x\u{600}"];
const EXTENSIONS: [&str; 10] =
    ["", "txt", "pdf", "p.d", ".", " ", "a/b", "presentationformat", "\u{301}x", "very-long-extension-of-forty-signs-"];
#[rustfmt::skip]
const KEYS: [&str; 44] = [
    "id", "type", "date", "date_unixtime", "from", "from_id", "text", "text_entities", "reactions", "photo", "width",
    "height", "file", "file_name", "first_name", "last_name", "media_type", "media", "thumbnail", "duration",
    "status", "title", "poll", "question", "answers", "closed", "voters", "chosen", "total_voters", "webpage", "url",
    "site_name", "description", "location_information", "latitude", "longitude", "address", "edited", "href",
    "user_id", "document_id", "emoji", "count", "created_unixtime",
];
const NUMBERS: [f64; 22] = [
    0.0,
    -0.0,
    1.0,
    -1.0,
    0.1,
    0.5,
    41.311081,
    69.240562,
    -122.0312186,
    1e15,
    1e16,
    1e17,
    123456789012345680.0,
    1e-4,
    1e-5,
    9.999999999999999e-5,
    5e-324,
    f64::MIN_POSITIVE,
    f64::MAX,
    f64::MIN,
    9007199254740993.0,
    0.30000000000000004,
];
#[rustfmt::skip]
const FIELDS: [&str; 42] = [
    "title", "avatar", "subtitle", "pagination", "joined", "id", "dateTitle", "date", "body", "photo", "bucket",
    "initials", "idAttribute", "html", "tag", "linkClass", "type", "hrefAttribute", "image", "description", "status",
    "header", "bodyClass", "sidebar", "initialPage", "wrap", "href", "kind", "source", "size", "round", "imageClass",
    "thumbnail", "play", "duration", "question", "details", "answers", "total", "attributes", "links", "accent",
];
#[rustfmt::skip]
const MORE_FIELDS: [&str; 17] = [
    "sections", "chats", "counter", "label", "rows", "photos", "value", "name", "active", "class", "background",
    "text", "secondaryText", "link", "surface", "border", "unknown",
];

pub struct Source(u64);

impl Source {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    fn below(&mut self, limit: usize) -> usize {
        (self.next() >> 33) as usize % limit
    }

    fn one_of(&mut self, limit: usize) -> bool {
        self.below(limit) == 0
    }

    fn pick<T: Copy>(&mut self, items: &[T]) -> T {
        items[self.below(items.len())]
    }

    fn text(&mut self) -> String {
        let count = match self.below(12) {
            0 => 0,
            1 => 40 + self.below(200),
            _ => 1 + self.below(9),
        };
        let mut text: String = (0..count).map(|_| self.pick(&PIECES)).collect();
        if self.one_of(4) {
            text.insert_str(0, &"plain words ".repeat(self.below(9)));
        }
        if self.one_of(5) { self.damaged(text) } else { text }
    }

    fn damaged(&mut self, text: String) -> String {
        let mut bytes = text.into_bytes();
        for _ in 0..=self.below(3) {
            let place = self.below(bytes.len() + 1);
            let end = bytes.len().min(place + 1 + self.below(8));
            match self.below(3) {
                0 => bytes.insert(place, self.below(256) as u8),
                1 => drop(bytes.drain(place..end)),
                _ => bytes.extend_from_within(place..end),
            }
        }
        String::from_utf8_lossy(&bytes).into_owned()
    }

    fn name(&mut self) -> String {
        let name = match self.below(7) {
            0 => self.pick(&NAMES).into(),
            1 => self.text(),
            2 => [self.pick(&NAMES), self.pick(&PIECES), self.pick(&NAMES)].concat(),
            3 => {
                let length = if self.one_of(3) { 29 + self.below(8) } else { 236 + self.below(20) };
                [&self.pick(&REPEATED).repeat(1 + self.below(8)), ".", &"x".repeat(length)].concat()
            }
            _ => {
                let repeated = self.pick(&REPEATED);
                let count = (190 + self.below(80)) / if self.one_of(3) { repeated.len() } else { 1 };
                let ending = if self.one_of(2) { ".pdf".into() } else { self.text() };
                [repeated.repeat(count).as_str(), self.pick(&PIECES), self.pick(&REPEATED), &ending].concat()
            }
        };
        if self.one_of(6) { self.damaged(name) } else { name }
    }
}

impl Case {
    fn new(kind: i64) -> Self {
        Self(kind.to_le_bytes().into())
    }

    fn number(&mut self, number: i64) {
        self.0.extend(number.to_le_bytes());
    }

    fn text(&mut self, text: &str) {
        self.number(text.len() as i64);
        self.0.extend(text.bytes());
    }

    fn texts(&mut self, source: &mut Source, count: usize) {
        (0..count).for_each(|_| self.text(&source.text()));
    }

    fn maybe(&mut self, source: &mut Source) {
        if source.one_of(3) { self.number(-1) } else { self.text(&source.text()) }
    }

    fn color(&mut self, source: &mut Source) {
        let color = match source.below(4) {
            0 => source.next() as i64,
            1 => source.pick(&[i64::MIN, i64::MAX, -8, -1, 0, 7]),
            _ => source.below(8) as i64,
        };
        self.number(color);
    }

    fn many(&mut self, source: &mut Source, most: usize, mut write: impl FnMut(&mut Self, &mut Source)) {
        let count = source.below(most + 1);
        self.number(count as i64);
        (0..count).for_each(|_| write(self, source));
    }

    fn entries(&mut self, source: &mut Source) {
        self.many(source, 4, |case, source| {
            case.color(source);
            case.texts(source, 2);
            (0..3).for_each(|_| case.maybe(source));
            case.many(source, 3, |case, source| case.texts(source, 1));
        });
    }

    fn nodes(&mut self, source: &mut Source, is_message: bool) {
        let (mut nodes, mut count) = (Self(Vec::new()), 0);
        if !is_message && source.one_of(20) {
            let depth = 509 + source.below(6);
            count = depth as i64 + 1;
            for level in 0..depth {
                nodes.number(5);
                nodes.number((level + 1 < depth).into());
            }
            if source.one_of(2) {
                nodes.0.truncate(nodes.0.len() - 8);
                nodes.number(1);
                nodes.number(0);
            } else {
                count -= 1;
            }
        } else {
            let is_object = is_message || !source.one_of(4);
            nodes.container(source, is_object, 0, &mut count);
        }
        self.number(count);
        self.0.extend(nodes.0);
    }

    fn container(&mut self, source: &mut Source, is_object: bool, depth: usize, count: &mut i64) {
        let mut keys: Vec<String> = (0..source.below(9)).map(|_| source.key()).collect();
        keys.sort();
        keys.dedup();
        for index in (1..keys.len()).rev() {
            keys.swap(index, source.below(index + 1));
        }
        *count += 1;
        self.number(if is_object { 6 } else { 5 });
        self.number(keys.len() as i64);
        for key in keys {
            if is_object {
                *count += 1;
                self.number(4);
                self.text(&key);
            }
            let kind = source.below(if depth > 4 { 8 } else { 10 }) as i64;
            if kind > 7 {
                self.container(source, kind == 9, depth + 1, count);
                continue;
            }
            *count += 1;
            self.number(kind.min(4));
            match kind {
                0 => {}
                1 => self.number(source.below(2) as i64),
                2 => self.color(source),
                3 => {
                    let number = match source.below(12) {
                        0 => source.pick(&[f64::NAN, f64::INFINITY]),
                        1..5 => source.pick(&NUMBERS),
                        5..9 => source.below(360_000_000) as f64 / 1e6 - 180.0,
                        _ => f64::from_bits(source.next()),
                    };
                    self.number(number.to_bits() as i64);
                }
                _ => self.texts(source, 1),
            }
        }
    }
}

impl Source {
    fn key(&mut self) -> String {
        if self.one_of(4) {
            return (0..self.below(6)).map(|_| self.pick(&["a", "b", "y", "z", "_"])).collect();
        }
        self.pick(&KEYS).into()
    }
}

pub fn every_letter() -> Vec<Case> {
    let ranges = (0..0x34).map(|plane| (plane * 0x1000, (plane + 1) * 0x1000)).chain([(0xE0000, 0xE1000)]);
    let mut cases = Vec::new();
    for (start, end) in ranges {
        let mut names = Case::new(11);
        names.number(start);
        names.number(end);
        let lines: String =
            (start..end).filter_map(|value| char::from_u32(value as u32)).flat_map(|letter| ['\n', letter]).collect();
        let mut profile = Case::new(5);
        profile.text("");
        profile.number(0);
        profile.text("");
        profile.number(0);
        profile.number(1);
        profile.text("");
        profile.text(&lines);
        let mut json = Case::new(9);
        json.text(&lines);
        json.number(0);
        let mut escaping = Case::new(0);
        escaping.text(&lines);
        cases.extend([names, profile, json, escaping]);
    }
    cases
}

pub fn make(source: &mut Source, number: usize) -> Case {
    let kind = [0, 1, 3, 4, 5, 6, 7, 8, 9, 9, 10, 10, 10][number % 13];
    let mut case = Case::new(if number % 130 == 1 { 2 } else { kind });
    match case.0[0] {
        0 => case.texts(source, 1),
        1 => {
            case.color(source);
            case.texts(source, 1);
            case.maybe(source);
            case.number(source.pick(&[42, 44, 48, 96]));
        }
        2 => {
            case.number((number > 1).into());
            case.texts(source, 7);
        }
        3 => {
            case.number(source.below(23) as i64);
            let left_out = source.pick(&[&FIELDS[..], &MORE_FIELDS, &["unknown"], &["unknown"], &["unknown"]]);
            let left_out = source.pick(left_out);
            let fields = FIELDS.iter().chain(&MORE_FIELDS).filter(|&&name| name != left_out);
            case.number(fields.clone().count() as i64);
            for name in fields {
                case.text(name);
                case.texts(source, 1);
            }
        }
        4 => {
            case.texts(source, 1);
            if source.one_of(3) {
                case.number(-1);
            } else {
                case.texts(source, 1);
                case.maybe(source);
                case.color(source);
                case.texts(source, 1);
            }
            case.many(source, 4, |case, source| {
                case.texts(source, 1);
                case.maybe(source);
                case.texts(source, 1);
            });
            case.maybe(source);
            case.entries(source);
        }
        5 => {
            case.texts(source, 1);
            case.color(source);
            case.texts(source, 1);
            case.many(source, 3, |case, source| case.texts(source, 1));
            case.many(source, 4, |case, source| case.texts(source, 2));
        }
        6 => {
            case.texts(source, 1);
            case.maybe(source);
            case.entries(source);
        }
        7 => {
            case.texts(source, 1);
            case.maybe(source);
            case.many(source, 4, |case, source| {
                case.maybe(source);
                case.maybe(source);
                case.number(source.below(2) as i64);
                case.texts(source, 2);
                case.color(source);
            });
        }
        8 => {
            case.texts(source, 1);
            case.many(source, 4, |case, source| {
                case.color(source);
                case.texts(source, 2);
                case.maybe(source);
                case.texts(source, 1);
                case.maybe(source);
            });
        }
        9 => {
            case.texts(source, 1);
            case.many(source, 9, |case, source| {
                let kind = source.pick(&[0, 1, 2, 3, 3, 3, 3, 4, 5]);
                case.number(kind);
                match kind {
                    0 => {
                        case.texts(source, 1);
                        case.nodes(source, false);
                    }
                    1 => case.texts(source, 1),
                    2 => {
                        case.texts(source, 2);
                        case.color(source);
                    }
                    3 => case.nodes(source, true),
                    _ => {}
                }
            });
        }
        _ => {
            case.text(&source.name());
            let prefix = source.pick(&PREFIXES);
            case.text(&if source.one_of(20) { source.text() } else { prefix.into() });
            let extension = source.pick(&EXTENSIONS);
            case.text(&extension.repeat(if source.one_of(9) { 5 } else { 1 }));
        }
    }
    case
}
