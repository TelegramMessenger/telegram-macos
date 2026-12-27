use std::fmt::Write;
use telegram_zip_archive::crc32;

pub type Case = (u8, Vec<u8>);

const DIGEST: &str = "0123456789ABCDEFabcdef0123456789ABCDEFabcdef0123456789ABCDEFabcd";
const SIGNATURE: &str = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8wMTIzNDU2Nzg5Ojs8PT4/QA==";
const NUMBERS: [&str; 69] = [
    "0",
    "1",
    "7",
    "-0",
    "-0.0",
    "0.0",
    "0e5",
    "1.0",
    "1e0",
    "10e-1",
    "7.000",
    "1.5",
    "-1",
    "1e3",
    "1E+3",
    "0.1e1",
    "2147483647",
    "2147483648",
    "2147483647.0",
    "16777216",
    "16777217",
    "2097152",
    "2097153",
    "5000000000",
    "9007199254740993",
    "9007199254740993.0",
    "9223372036854774784",
    "9223372036854775295",
    "9223372036854775296",
    "9223372036854775807",
    "9223372036854775808",
    "-9223372036854775808",
    "-9223372036854775809",
    "18446744073709551615",
    "18446744073709551616",
    "123456789012345678901234567890",
    "1e18",
    "1e19",
    "1e308",
    "1e309",
    "-1e309",
    "1.7976931348623157e308",
    "1.7976931348623159e308",
    "5e-324",
    "2e-324",
    "1e-999",
    "1e-1000",
    "1e0005",
    "1e00005",
    "1e-005",
    "1e-0005",
    "0.99999999999999994",
    "0.99999999999999999",
    "0.99999999999999999999",
    "1.0000000000000000000000000000000000000001",
    "4096.000000000000000000000000000001",
    "409600000000000000000000e-20",
    "340282366920938463463374607431768211455",
    "340282366920938463463374607431768211456",
    "3402823669209384634633746074317682114591",
    "15785845847712396170",
    "17996671688901678790",
    "00",
    "01",
    "1.",
    ".5",
    "+1",
    "1e",
    "-",
];
const TEXTS: [&str; 46] = [
    "a",
    "settings.privacy",
    "x-1_Y",
    " ",
    "é",
    "e\u{301}",
    "Å",
    "я",
    "Σ",
    "İ",
    "ß",
    "가",
    "👩\u{200D}👧",
    "🇷🇺",
    "\u{FEFF}",
    "\u{FFFE}",
    "\u{7F}",
    "\u{80}",
    "\u{A0}",
    "\u{2028}",
    "\\n",
    "\\r\\n",
    "\\u0000",
    "\\u001f",
    "\\u00e9",
    "\\u00E9",
    "\\uFEFF",
    "\\ud83d\\ude00",
    "\\ud83d",
    "\\ude00",
    "\\ud83d\\u0041",
    "\\ud83dx",
    "\\u12",
    "\\u12G4",
    "\\x41",
    "\\/",
    "\\\\",
    "\\\"",
    "\\b\\f\\t",
    "\t",
    "\\'",
    "\u{1}",
    "\u{1F}",
    "\u{0}",
    "'",
    "/",
];
const NAMES: [&str; 48] = [
    "manifest.json",
    "Manifest.json",
    "a.loomb",
    "settings.privacy.loomb",
    "a..b.loomb",
    ".a.loomb",
    "a..loomb",
    "components.loomb",
    "a.default.loomb",
    "a.default..loomb",
    "a/b.loomb",
    "../a.loomb",
    "a b.loomb",
    "é.loomb",
    "a.loomb\u{301}",
    "K.loomb",
    "\u{212A}.loomb",
    ".loomb",
    "a.loom",
    "skins/a.tgskin",
    "skins/a.tgskin.sig",
    "skins/a.tgskin.tgskin",
    "skins/a.sig",
    "skins/.tgskin",
    "skins/../a.tgskin",
    "skins/a/b.tgskin",
    "skins/\u{301}a.tgskin",
    "skins/components.tgskin",
    "sources/a.loom",
    "sources/packages/A+B/a.b.loom",
    "sources/../a.loom",
    "sources/a/../b",
    "sources/a/./b",
    "sources/a//b",
    "sources//a",
    "sources/a/",
    "sources/.hidden/a",
    "sources/a\\b.loom",
    "sources/a b.loom",
    "sources/a.",
    "sources/é",
    "sources/\u{301}a",
    "sources/",
    "sources/a\0b",
    "auth.",
    "auth.\u{301}x",
    "passcode.x",
    "settings.appupdate",
];

pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn below(&mut self, count: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 16) % count as u64) as usize
    }

    fn one_in(&mut self, count: usize) -> bool {
        self.below(count) == 0
    }

    fn pick<'a>(&mut self, values: &[&'a str]) -> &'a str {
        values[self.below(values.len())]
    }

    fn digits(&mut self, count: usize) -> String {
        let letters = self.pick(&["0123456789", "0001", "9", "0"]).as_bytes();
        (0..count).map(|_| char::from(letters[self.below(letters.len())])).collect()
    }

    fn number(&mut self) -> String {
        if self.one_in(2) {
            return self.pick(&NUMBERS).to_owned();
        }
        let longest = [3, 20, 45, 180][self.below(4)];
        let count = 1 + self.below(longest);
        let mut number = self.pick(&["", "", "-"]).to_owned();
        number += &if self.one_in(3) { "0".to_owned() } else { format!("{}{}", 1 + self.below(9), self.digits(count)) };
        if self.one_in(2) {
            let count = 1 + self.below(longest);
            write!(number, ".{}", self.digits(count)).unwrap();
        }
        if self.one_in(2) {
            let exponent = [9, 40, 170, 400, 99999][self.below(5)];
            write!(number, "{}{}{}", self.pick(&["e", "E"]), self.pick(&["", "+", "-"]), self.below(exponent)).unwrap();
        }
        number
    }

    fn string(&mut self) -> String {
        let count = self.below(4);
        let strange = if self.one_in(8) { TEXTS.len() } else { 28 };
        let text: String = (0..count).map(|_| TEXTS[self.below(strange)]).collect();
        format!("\"{text}\"")
    }

    fn space(&mut self) -> &'static str {
        if self.one_in(6) { self.pick(&[" ", "\n", "\t", "\r\n", "  "]) } else { "" }
    }

    fn value(&mut self, depth: usize) -> String {
        match self.below(if depth == 0 { 6 } else { 9 }) {
            0 => self.pick(&["true", "false", "null"]).to_owned(),
            1 | 2 => self.number(),
            3..6 => self.string(),
            6 => {
                let count = self.below(4);
                let items: Vec<_> = (0..count).map(|_| self.value(depth - 1)).collect();
                self.container('[', items, ']')
            }
            _ => {
                let keys = ["\"a\"", "\"b\"", "\"\\u0061\"", "\"\"", "\"я\"", "\"\u{FEFF}a\"", "\"\\n\""];
                let count = self.below(4);
                let members: Vec<_> = (0..count)
                    .map(|_| format!("{}{}:{}", self.pick(&keys), self.space(), self.value(depth - 1)))
                    .collect();
                self.container('{', members, '}')
            }
        }
    }

    fn container(&mut self, open: char, items: Vec<String>, close: char) -> String {
        let mut text = String::from(open);
        for (index, item) in items.iter().enumerate() {
            let is_last = index + 1 == items.len();
            let comma = if is_last && !self.one_in(20) { "" } else { "," };
            write!(text, "{}{item}{}{comma}", self.space(), self.space()).unwrap();
        }
        text.push(close);
        text
    }

    fn encoded(&mut self, text: &str) -> Vec<u8> {
        let marked = format!("\u{FEFF}{text}");
        let text = if self.one_in(2) { &marked } else { text };
        let units = text.encode_utf16();
        let scalars = text.chars().map(u32::from);
        match self.below(5) {
            0 => units.flat_map(u16::to_le_bytes).collect(),
            1 => units.flat_map(u16::to_be_bytes).collect(),
            2 => scalars.flat_map(u32::to_le_bytes).collect(),
            3 => scalars.flat_map(u32::to_be_bytes).collect(),
            _ => text.into(),
        }
    }

    fn damaged(&mut self, mut bytes: Vec<u8>) -> Vec<u8> {
        for _ in 0..1 + self.below(3) {
            let place = self.below(bytes.len() + 1);
            let letters = b"\"\\{}[],:0e-.\0\xFF\xC0\xED\xA0\xA9 tn\n";
            let letter = letters[self.below(letters.len())];
            match self.below(6) {
                0 => bytes.truncate(place),
                1 => bytes.insert(place, letter),
                2 if place < bytes.len() => bytes[place] = letter,
                3 if place < bytes.len() => bytes[place] ^= 1 << self.below(8),
                4 if place < bytes.len() => drop(bytes.remove(place)),
                _ => {
                    let end = (place + self.below(20)).min(bytes.len());
                    bytes.extend_from_within(place..end);
                }
            }
        }
        bytes
    }

    fn field(&mut self, key: &str, usual: &str) -> String {
        let mut value = usual.to_owned();
        if self.one_in(25) {
            value = match self.below(4) {
                0 => self.number(),
                1 => self.string(),
                2 => ["é", "a"][self.below(2)].repeat(126 + self.below(132)),
                _ => self.value(2),
            };
            if value.starts_with(['a', 'é']) {
                value = format!("\"{value}\"");
            }
        }
        match self.below(150) {
            0 => format!("\"{key}\":{value},\"{key}\":{}", self.value(1)),
            1 => format!("\"{key}\":{},\"{key}\":{value}", self.value(1)),
            2 => format!("\"x\":{value}"),
            _ => format!("\"{key}\":{value}"),
        }
    }

    fn object(&mut self, fields: &[(&str, &str)]) -> String {
        let mut fields: Vec<_> = fields.iter().map(|(key, usual)| self.field(key, usual)).collect();
        let shift = self.below(fields.len());
        fields.rotate_left(shift);
        self.container('{', fields, '}')
    }

    fn digest(&mut self) -> String {
        match self.below(40) {
            0 => format!("\"{}\"", self.pick(&["İ", "e\u{301}", "\\r\\n", "Σ", "я", "ẞ"]).repeat(63 + self.below(3))),
            1 => format!("\"{}\"", &DIGEST[1..]),
            _ => format!("\"{DIGEST}\""),
        }
    }

    fn signed_file(&mut self, more: &[(&str, &str)]) -> String {
        let digest = self.digest();
        let signature = match self.below(40) {
            0 => format!("\"{SIGNATURE}==\""),
            1 => format!(
                "\"{}\"",
                SIGNATURE.replace("QA==", self.pick(&["QB==", "QA=", "QAA=", "Q===", "QA==A", "Q-=="]))
            ),
            _ => format!("\"{SIGNATURE}\""),
        };
        let size = 1 + self.below(16 << 20);
        let fields = [("message", "77"), ("size", &size.to_string()), ("sha256", &digest), ("signature", &signature)];
        self.object(&[&fields, more].concat())
    }

    fn build(&mut self) -> String {
        let sources = self.signed_file(&[("revision", "5")]);
        let revert = self.pick(&["false", "true", "0", "1", "1.0", "null", "2"]);
        let update = self.signed_file(&[("revision", "5"), ("revert", revert), ("sources", &sources)]);
        let baseline = self.signed_file(&[]);
        let update = if self.one_in(8) { "null" } else { &update };
        let build = format!("\"{}\"", self.below(3));
        self.object(&[
            ("flavour", "\"beta\""),
            ("appBuild", &build),
            ("abi", "\"abi\""),
            ("update", update),
            ("baseline", &baseline),
        ])
    }

    fn index(&mut self) -> Vec<u8> {
        let count = self.below(4);
        let builds: Vec<_> = (0..count).map(|_| self.build()).collect();
        let builds = self.container('[', builds, ']');
        let index = self.object(&[
            ("format", "\"telegram-loom-index-v1\""),
            ("flavour", "\"beta\""),
            ("sequence", "12"),
            ("builds", &builds),
        ]);
        let content = if self.one_in(20) { self.encoded(&index) } else { index.into_bytes() };
        let content = if self.one_in(20) { self.damaged(content) } else { content };
        let document = signed(&content);
        if self.one_in(6) { self.damaged(document) } else { document }
    }

    fn files(&mut self, longest: usize) -> String {
        let count = self.below(longest);
        let mut files = Vec::new();
        for index in 0..count {
            let id = if self.one_in(60) { self.pick(&NAMES).replace('\0', "") } else { format!("a.b{index}") };
            let id = format!("\"{}\"", id.replace('\\', "\\\\"));
            let digest = self.digest();
            let size = (1 + self.below(2 << 20)).to_string();
            let added = self.pick(&["true", "false", "1", "0", "null", "\"\""]);
            files.push(self.object(&[("id", &id), ("sha256", &digest), ("size", &size), ("added", added)]));
        }
        self.container('[', files, ']')
    }

    fn strings(&mut self) -> String {
        let mut members = Vec::new();
        for index in 0..self.below(4) {
            let key = if self.one_in(20) { self.pick(&TEXTS[..28]) } else { "key" };
            let text = if self.one_in(30) { self.value(1) } else { "\"Текст\"".to_owned() };
            members.push(format!("\"{index}{key}\":{text}"));
        }
        self.container('{', members, '}')
    }

    fn manifest(&mut self, kind: u8) -> Vec<u8> {
        let files = self.files(5);
        let (strings, skins) = (self.strings(), self.files(3));
        let format = if kind == b'U' { "\"telegram-loom-update-v1\"" } else { "\"telegram-loom-sources-v1\"" };
        let sources = self.pick(&["\"baseline\"", "\"revision\"", "\"revision\"", "\"Baseline\""]);
        let commit = if self.one_in(4) {
            "\"e\u{301}🇷🇺\\r\\n0123456789012345678901234567890123456789\""
        } else {
            "\"abc\""
        };
        let manifest = self.object(&[
            ("format", format),
            ("kind", sources),
            ("flavour", "\"béta\""),
            ("appBuild", "\"2836\""),
            ("abi", "\"abi\""),
            ("revision", "31"),
            ("commit", commit),
            ("files", &files),
            ("strings", &strings),
            ("skins", &skins),
        ]);
        let manifest = if self.one_in(20) { self.encoded(&manifest) } else { manifest.into_bytes() };
        if self.one_in(12) { self.damaged(manifest) } else { manifest }
    }

    fn archive(&mut self, kind: u8) -> Vec<u8> {
        let count = self.below(6);
        let mut members = Vec::new();
        for index in 0..count {
            let usual =
                [["b.loomb", "skins/b.tgskin"], ["sources/b", "sources/x/b+.loom"]][usize::from(kind & 0x20 != 0)];
            let name = match self.below(12) {
                0 => self.pick(&NAMES).to_owned(),
                1 => format!("{}{}", self.pick(&["skins/", "sources/", ""]), "x".repeat(85 + self.below(170))),
                _ if index == 0 => "manifest.json".to_owned(),
                _ => usual[self.below(2)].replace('b', &format!("b{}", self.below(9))),
            };
            let size = self.below(50);
            let content = self.digits(size).into_bytes();
            members.push(Member { is_packed: self.one_in(3), ..Member::new(&name, content) });
        }
        let archive = zip(&members, if self.one_in(5) { b"comment" } else { b"" });
        if self.one_in(2) { self.damaged_archive(archive) } else { archive }
    }

    fn damaged_archive(&mut self, mut archive: Vec<u8>) -> Vec<u8> {
        for _ in 0..1 + self.below(2) {
            let headers: Vec<_> =
                (0..archive.len().saturating_sub(4)).filter(|place| archive[*place..].starts_with(b"PK")).collect();
            let start = if headers.is_empty() { 0 } else { headers[self.below(headers.len())] };
            let place = start + self.below(48);
            let value = [0, 1, 2, 8, 9, 0x20, 0x7F, 0xFF][self.below(8)];
            if let Some(byte) = archive.get_mut(place) {
                *byte = if self.one_in(2) { value } else { *byte ^ 1 << self.below(8) };
            }
        }
        if self.one_in(6) { self.damaged(archive) } else { archive }
    }

    pub fn case(&mut self) -> Case {
        let kind = b"JJJJIIISUUUOOONnFfMP"[self.below(20)];
        let input = match kind {
            b'J' => {
                let value = self.value(4);
                let value = if self.one_in(2) { format!("[{value}]") } else { value };
                let bytes = if self.one_in(4) { self.encoded(&value) } else { value.into_bytes() };
                if self.one_in(3) { self.damaged(bytes) } else { bytes }
            }
            b'I' => {
                let flavour = self.pick(&["", "beta", "beta", "béta", "stable"]);
                [&[flavour.len() as u8], flavour.as_bytes(), &self.index()].concat()
            }
            b'S' => {
                let document = signed(b"{}");
                self.damaged(document)
            }
            b'U' | b'O' => self.manifest(kind),
            b'P' => {
                let count = 1 + self.below(3);
                let mut name: String = (0..count).map(|_| self.pick(&NAMES)).collect();
                if self.one_in(2) {
                    let bytes = self.damaged(name.into_bytes());
                    name = String::from_utf8_lossy(&bytes).into_owned();
                }
                name.into_bytes()
            }
            _ => self.archive(kind),
        };
        (kind, input)
    }
}

pub fn signed(content: &[u8]) -> Vec<u8> {
    let trailer = format!("<!-- telegram-loom-signature:\nedSignature: {SIGNATURE}\nlength: {}\n-->\n", content.len());
    [content, trailer.as_bytes()].concat()
}

struct Member {
    name: String,
    content: Vec<u8>,
    is_packed: bool,
    extra: usize,
    size: Option<usize>,
}

impl Member {
    fn new(name: &str, content: Vec<u8>) -> Self {
        Self { name: name.to_owned(), content, is_packed: false, extra: 0, size: None }
    }
}

fn zip(members: &[Member], comment: &[u8]) -> Vec<u8> {
    let (mut archive, mut directory) = (Vec::new(), Vec::new());
    for member in members {
        let start = archive.len() as u32;
        let mut payload = Vec::new();
        if member.is_packed {
            let size = member.content.len() as u16;
            payload.extend([1]);
            payload.extend(size.to_le_bytes());
            payload.extend((!size).to_le_bytes());
        }
        payload.extend_from_slice(&member.content);
        let size = member.size.unwrap_or(member.content.len());
        let packed = if member.is_packed { payload.len() } else { size };
        let shorts = |values: &[u16]| values.iter().flat_map(|value| value.to_le_bytes()).collect::<Vec<_>>();
        let words = |values: &[u32]| values.iter().flat_map(|value| value.to_le_bytes()).collect::<Vec<_>>();
        let method = if member.is_packed { 8 } else { 0 };
        let header = [
            shorts(&[20, 0x800, method, 0, 33]),
            words(&[crc32(0, &member.content), packed as u32, size as u32]),
            shorts(&[member.name.len() as u16]),
        ]
        .concat();
        archive.extend(b"PK\x03\x04");
        archive.extend(&header);
        archive.extend(shorts(&[member.extra as u16]));
        archive.extend(member.name.as_bytes());
        archive.resize(archive.len() + member.extra, 0);
        archive.extend(payload);
        directory.extend(b"PK\x01\x02\x14\x03");
        directory.extend(header);
        directory.extend(shorts(&[0, 0, 0, 0]));
        directory.extend(words(&[0o100_644 << 16, start]));
        directory.extend(member.name.as_bytes());
    }
    let start = archive.len() as u32;
    let count = (members.len() as u16).to_le_bytes();
    archive.extend(&directory);
    archive.extend(b"PK\x05\x06\0\0\0\0");
    archive.extend([count, count].concat());
    archive.extend((directory.len() as u32).to_le_bytes());
    archive.extend(start.to_le_bytes());
    archive.extend((comment.len() as u16).to_le_bytes());
    archive.extend(comment);
    archive
}

pub struct Limit {
    pub name: &'static str,
    pub kind: u8,
    pub largest: Vec<u8>,
    pub beyond: Vec<u8>,
    pub refusal: &'static str,
}

fn quoted(letters: &str, count: usize) -> String {
    format!("\"{}\"", letters.repeat(count))
}

fn file(id: &str, size: usize) -> String {
    format!("{{\"id\":\"{id}\",\"sha256\":\"{DIGEST}\",\"size\":{size}}}")
}

fn files(count: usize) -> String {
    format!("[{}]", (0..count).map(|index| file(&format!("s{index}"), 1)).collect::<Vec<_>>().join(","))
}

fn manifest_with(format: &str, key: &str, value: &str) -> Vec<u8> {
    let mut text = format!("{{\"format\":\"telegram-loom-{format}-v1\",\"kind\":\"revision\"");
    let usual = [("flavour", "\"beta\""), ("appBuild", "\"1\""), ("abi", "\"a\""), ("revision", "1"), ("files", "[]")];
    for (name, value) in usual.into_iter().filter(|(name, _)| *name != key).chain([(key, value)]) {
        write!(text, ",\"{name}\":{value}").unwrap();
    }
    text.push('}');
    text.into_bytes()
}

fn index_with(key: &str, value: &str) -> Vec<u8> {
    let mut entry = String::from("{\"revision\":1");
    let signature = format!("\"{SIGNATURE}\"");
    let usual = [("message", "1"), ("size", "1"), ("sha256", &format!("\"{DIGEST}\"")), ("signature", &signature)];
    for (name, value) in usual.into_iter().filter(|(name, _)| *name != key).chain([(key, value)]) {
        write!(entry, ",\"{name}\":{value}").unwrap();
    }
    builds(&format!("{{\"flavour\":\"beta\",\"appBuild\":\"1\",\"abi\":\"a\",\"update\":{entry}}}}}"), 1)
}

fn builds(build: &str, count: usize) -> Vec<u8> {
    let builds = vec![build; count].join(",");
    signed(format!("{{\"format\":\"telegram-loom-index-v1\",\"builds\":[{builds}]}}").as_bytes())
}

fn padded(mut content: Vec<u8>, size: usize) -> Vec<u8> {
    content.resize(size, b' ');
    content
}

fn table(count: usize, key: &str, text: &str) -> String {
    let members: Vec<_> = (0..count).map(|index| format!("\"{key}{index:04}\":\"{text}\"")).collect();
    format!("{{{}}}", members.join(","))
}

fn members(count: usize, name: impl Fn(usize) -> String) -> Vec<Member> {
    (0..count).map(|index| Member::new(&name(index), Vec::new())).collect()
}

fn overlapping(size: usize) -> Vec<u8> {
    let count = size.div_ceil(2 << 20);
    let mut members = members(count, |index| format!("s{index}.loomb"));
    for member in &mut members {
        member.size = Some(2 << 20);
    }
    let end = members.last_mut().unwrap();
    (end.size, end.content) = (Some(size - (count - 1) * (2 << 20)), vec![0; 2 << 20]);
    zip(&members, b"")
}

fn signatures() -> Vec<Case> {
    let mut cases = Vec::new();
    let lines = ["edSignature: ", SIGNATURE, "\nlength: ", "2", "\n-->\n"];
    let others = [
        &["", "\u{FEFF}edSignature: ", "\u{FEFF}\u{FEFF}edSignature: ", "edSignature:", "edSignature: \u{301}", "x"][..],
        &["", " ", "Q", "AAAA", "===="],
        &["", "\r\nlength: ", "\nlength:", "\n\u{301}length: ", "\nlength: \u{301}", "\n\nlength: ", "length: "],
        &[
            "",
            "+2",
            "-2",
            "02",
            " 2",
            "2 ",
            "2.0",
            "0x2",
            "3",
            "00000000000000000000000002",
            "99999999999999999999",
            "\u{FF12}",
        ],
        &[
            "",
            "\n-->",
            "\n-->\n\n",
            "\r\n-->\r\n",
            "\n-->\r\n",
            "\n--> \n",
            "\n-->\n\u{301}",
            "\n--\u{226F}\n",
            "\n-->\n\u{FEFF}",
        ],
    ];
    for (place, others) in others.into_iter().enumerate() {
        for other in others {
            let mut lines = lines;
            lines[place] = other;
            cases.push(lines.concat());
        }
    }
    for tail in [
        "QA", "QA=", "QA===", "QA=====", "QB==", "QP==", "Q===", "QA=A", "QA==A", "QA== ", "-A==", "_A==", "+A==",
        "/A==", "QAA=",
    ] {
        cases.push(lines.concat().replace("QA==", tail));
    }
    let prefix = "<!-- telegram-loom-signature:\n";
    let mut documents: Vec<_> = cases.iter().map(|trailer| format!("{{}}{prefix}{trailer}")).collect();
    let content = format!("{prefix}{}", lines.concat());
    documents.push(format!(
        "{content}{prefix}{}",
        lines.concat().replace("length: 2", &format!("length: {}", content.len()))
    ));
    documents.push(format!("{prefix}{prefix}{}", lines.concat().replace("length: 2", "length: 30")));
    documents.push(format!("{prefix}{}", lines.concat().replace("length: 2", "length: -0")));
    documents.push(prefix.trim_end().to_owned());
    documents.into_iter().map(|document| (b'S', document.into_bytes())).collect()
}

fn flavours() -> Vec<Case> {
    let flavours = ["é", "e\u{301}", "e"];
    let mut cases = Vec::new();
    for expected in flavours {
        for flavour in flavours {
            for listed in flavours {
                let build = |build| format!("{{\"flavour\":\"{listed}\",\"appBuild\":\"{build}\",\"abi\":\"a\"}}");
                let content = format!(
                    "{{\"format\":\"telegram-loom-index-v1\",\"flavour\":\"{flavour}\",\"sequence\":1,\"builds\":[{},{}]}}",
                    build("é"),
                    build("e\u{301}").replace("\"a\"", "\"b\"")
                );
                cases
                    .push((b'I', [&[expected.len() as u8], expected.as_bytes(), &signed(content.as_bytes())].concat()));
            }
        }
    }
    cases
}

pub fn limits() -> Vec<Limit> {
    let mut limits = Vec::new();
    let mut add = |name, kind, refusal, make: &dyn Fn(usize) -> Vec<u8>, largest| {
        let kind_byte = if kind == 'I' { vec![0] } else { Vec::new() };
        let input = |count| [&kind_byte[..], &make(count)].concat();
        limits.push(Limit { name, kind: kind as u8, largest: input(largest), beyond: input(largest + 1), refusal });
    };
    let update = |key, value: &str| manifest_with("update", key, value);
    let source = |key, value: &str| manifest_with("sources", key, value);
    let build = "{\"flavour\":\"beta\",\"appBuild\":\"1\",\"abi\":\"a\"}";
    let trailer = signed(b"").len();

    add("depth of JSON", 'J', "no", &|depth| ["[".repeat(depth), "]".repeat(depth)].concat().into_bytes(), 513);
    add(
        "bytes of the index",
        'I',
        "the index is over 1048576 bytes",
        &|size| {
            let content = b"{\"format\":\"telegram-loom-index-v1\",\"builds\":[]}";
            let content_size = size - trailer - 6;
            signed(&padded(content.to_vec(), content_size))
        },
        1 << 20,
    );
    add("builds", 'I', "not a Loom update index", &|count| builds(build, count), 256);
    let malformed = "an update entry is malformed";
    add("message", 'I', malformed, &|message| index_with("message", &message.to_string()), 2_147_483_647);
    add("size of an update", 'I', malformed, &|size| index_with("size", &size.to_string()), 16 << 20);
    add("letters of the digest", 'I', malformed, &|count| index_with("sha256", &quoted("я", count)), 64);
    let signature = |count| format!("\"{SIGNATURE}{}\"", "=".repeat(count - SIGNATURE.len()));
    add("text of the signature", 'I', "signature is missing", &|count| index_with("signature", &signature(count)), 256);

    let too_large = "not a JSON object of at most 1048576 bytes";
    add("bytes of the manifest", 'U', too_large, &|size| padded(update("files", "[]"), size), 1 << 20);
    add("screens", 'U', "not a Loom update manifest", &|count| update("files", &files(count)), 1024);
    let screen = "the manifest lists an invalid screen";
    add("size of a screen", 'U', screen, &|size| update("files", &format!("[{}]", file("a", size))), 2 << 20);
    add("name of a screen", 'U', screen, &|size| update("files", &format!("[{}]", file(&"a".repeat(size), 1))), 96);
    add("flavour", 'U', "flavour is missing", &|size| update("flavour", &quoted("f", size)), 256);
    add("build", 'U', "appBuild is missing", &|size| update("appBuild", &quoted("f", size)), 256);
    add("abi", 'U', "abi is missing", &|size| update("abi", &quoted("f", size)), 256);
    let no_table = "the manifest's strings are not a table of at most 4096 texts";
    add("texts", 'U', no_table, &|count| update("strings", &table(count, "k", "t")), 4096);
    let invalid = "the manifest's strings hold an invalid entry";
    add("key of a text", 'U', invalid, &|size| update("strings", &table(1, &"k".repeat(size - 4), "t")), 256);
    add("text", 'U', invalid, &|size| update("strings", &table(1, "k", &"t".repeat(size))), 8192);
    let no_skins = "the manifest's skins are not a list of at most 32";
    add("skins", 'U', no_skins, &|count| update("skins", &files(count)), 32);
    let skin = "the manifest lists an invalid skin";
    add("size of a skin", 'U', skin, &|size| update("skins", &format!("[{}]", file("a", size))), 2 << 20);

    add("bytes of the sources manifest", 'O', too_large, &|size| padded(source("files", "[]"), size), 1 << 20);
    add("sources", 'O', "not a Loom sources manifest", &|count| source("files", &files(count)), 4096);
    let sources = "the sources manifest lists an invalid screen";
    add("size of a source", 'O', sources, &|size| source("files", &format!("[{}]", file("a", size))), 2 << 20);

    let (malformed, too_large) = ("the archive is malformed", "the archive exceeds its size limit");
    let screens = |index| format!("s{index}.loomb");
    let paths = |index| format!("sources/s{index}");
    add("members", 'N', malformed, &|count| zip(&members(count, screens), b""), 1025);
    add("members with sources", 'n', malformed, &|count| zip(&members(count, paths), b""), 4097);
    let path = |size| zip(&members(1, |_| format!("sources/{}", "p".repeat(size))), b"");
    add("path of a source", 'n', malformed, &path, 240);
    let member = |size| zip(&[Member { size: Some(size), ..Member::new("a.loomb", Vec::new()) }], b"");
    add("bytes of a member", 'N', too_large, &member, 2 << 20);
    let archive = |size: usize| {
        let content = vec![7; size - zip(&[Member::new("a.loomb", Vec::new())], b"").len()];
        zip(&[Member { size: Some(1), ..Member::new("a.loomb", content) }], b"")
    };
    add("bytes of the archive", 'N', too_large, &archive, 16 << 20);
    add("unpacked bytes", 'F', too_large, &overlapping, 32 << 20);
    limits
}

fn cuts_and_changes(kind: u8, input: &[u8]) -> Vec<Case> {
    let mut cases: Vec<Case> = (0..=input.len()).map(|size| (kind, input[..size].to_vec())).collect();
    for place in 0..input.len() {
        for value in [0, b'"', b'\\', b'9', 0xFF, 0xA9, input[place] ^ 1, input[place] ^ 0x20] {
            let mut changed = input.to_vec();
            changed[place] = value;
            cases.push((kind, changed));
        }
    }
    cases
}

fn fields() -> Vec<Case> {
    let mut cases = Vec::new();
    let largest =
        ["9223372036854775807", "9223372036854775808", "9223372036854774784", "2147483648", "9007199254740993"];
    for value in ["0", "-0", "0.0", "1", "1.0", "1e0", "-1", "0.5", "true", "false", "null", "\"1\"", "[]"]
        .iter()
        .chain(&largest)
    {
        for key in ["message", "size", "revision", "revert"] {
            cases.push((b'I', [&[0], &index_with(key, value)[..]].concat()));
        }
        cases.push((b'U', manifest_with("update", "revision", value)));
        cases.push((b'O', manifest_with("sources", "revision", value)));
        for (kind, format, key) in [(b'U', "update", "files"), (b'U', "update", "skins"), (b'O', "sources", "files")] {
            let entry = file("a", 1);
            let sized = entry.replace("\"size\":1", &format!("\"size\":{value}"));
            let added = entry.replace("\"size\"", &format!("\"added\":{value},\"size\""));
            cases.extend([sized, added].map(|entry| (kind, manifest_with(format, key, &format!("[{entry}]")))));
        }
    }
    cases
}

fn manifest_digests() -> Vec<Case> {
    let mut cases = Vec::new();
    for part in ["af09", "Ab09", "Zx09", "\\u0041Bcd", "A\\r\\nB9", "ÄİAz", "E\\u0301af9"] {
        let entry = file("chat.row", 1).replace(DIGEST, &part.repeat(16));
        let list = format!("[{entry}]");
        cases.push((b'U', manifest_with("update", "files", &list)));
        cases.push((b'U', manifest_with("update", "skins", &list)));
        cases.push((b'O', manifest_with("sources", "files", &list)));
    }
    cases
}

pub fn groups() -> Vec<(&'static str, Vec<Case>)> {
    let json = |text: String| (b'J', text.into_bytes());
    let mut numbers: Vec<_> = NUMBERS.iter().map(|number| json(format!("[{number}]"))).collect();
    for count in (1..45).chain(126..132).chain(164..169) {
        let zeros = "0".repeat(count);
        for number in [
            format!("1{zeros}"),
            format!("-{}", "7".repeat(count)),
            format!("0.{zeros}"),
            format!("0.{zeros}1"),
            format!("0.{zeros}1e1"),
            format!("0.{zeros}1e-1"),
            format!("0.{}", "3".repeat(count)),
            format!("{}.5", "9".repeat(count)),
            format!("{}e1", "1".repeat(count)),
            format!("{}e-1", "1".repeat(count)),
            format!("12{zeros}e-{count}"),
            format!("1.{zeros}"),
            format!("{}90{zeros}", u128::MAX / 10),
        ] {
            numbers.push(json(format!("[{number}]")));
            numbers.push((b'U', manifest_with("update", "revision", &number)));
        }
    }
    let mut texts = Vec::new();
    for text in TEXTS {
        texts.extend([json(format!("[\"{text}\"]")), json(format!("{{\"{text}\":\"{text}{text}\"}}"))]);
        texts.push((b'U', manifest_with("update", "strings", &format!("{{\"{text}\":\"{text}\"}}"))));
        texts.push((b'O', manifest_with("sources", "commit", &format!("\"{}\"", text.repeat(41)))));
        for count in [63, 64, 65] {
            let digest = format!("[{{\"id\":\"a\",\"size\":1,\"sha256\":\"{}\"}}]", text.repeat(count));
            texts.push((b'U', manifest_with("update", "files", &digest)));
        }
    }
    let mut structure = Vec::new();
    for text in [
        "",
        " ",
        "[]",
        "{}",
        " [ ] ",
        "[1,]",
        "[1,,]",
        "[,]",
        "[1 2]",
        "{\"a\":1,}",
        "{,}",
        "{\"a\"}",
        "{\"a\":}",
        "{a:1}",
        "[] x",
        "[][]",
        "[]]",
        "[",
        "{",
        "[tru]",
        "[nullx]",
        "[NaN]",
        "1",
        "\"a\"",
        "null",
        "/**/[]",
        "[]//",
        "\u{B}[]",
        "[\u{A0}]",
        "\u{FEFF}[]",
        "\u{FEFF}\u{FEFF}[]",
        "[]\u{FEFF}",
        "{\"a\":1,\"a\":2}",
        "{\"a\":1,\"\\u0061\":2}",
        "{\"\u{FEFF}a\":1,\"a\":2}",
        "[{\"a\":[{\"b\":{}}]},[[],[{}]]]",
    ] {
        structure.push(json(text.to_owned()));
        for text in [text.to_owned(), format!("\u{FEFF}{text}"), format!("{text}  ")] {
            let wide = text.encode_utf16();
            structure.push((b'J', wide.clone().flat_map(u16::to_le_bytes).chain([0]).collect()));
            structure.push((b'J', wide.flat_map(u16::to_be_bytes).collect()));
            structure
                .push((b'J', text.chars().flat_map(|letter| u32::from(letter).to_le_bytes()).chain([9; 3]).collect()));
            structure.push((b'J', text.chars().flat_map(|letter| u32::from(letter).to_be_bytes()).collect()));
        }
    }
    let mut names: Vec<_> = NAMES.iter().map(|name| (b'P', name.as_bytes().to_vec())).collect();
    for size in [95, 96, 97, 240, 241] {
        names.push((b'P', "x".repeat(size).into_bytes()));
        names.push((b'P', format!("{}.loomb", "x".repeat(size)).into_bytes()));
        names.push((b'P', format!("sources/{}", "x".repeat(size)).into_bytes()));
    }
    let limits =
        limits().into_iter().flat_map(|limit| [(limit.kind, limit.largest), (limit.kind, limit.beyond)]).collect();
    let small = format!("[{}]", file("a.b", 9));
    let archive = zip(
        &[
            Member::new("manifest.json", b"{}".to_vec()),
            Member { is_packed: true, ..Member::new("a.loomb", b"abc".to_vec()) },
        ],
        b"note",
    );
    let index = [&[0], &index_with("size", "9")[..]].concat();
    let mut random = Random::new(4711);
    vec![
        ("numbers", numbers),
        ("texts", texts),
        ("structure", structure),
        ("names", names),
        ("limits", limits),
        ("fields", fields()),
        ("manifest digests", manifest_digests()),
        ("signatures", signatures()),
        ("flavours", flavours()),
        ("changed index", cuts_and_changes(b'I', &index)[1..].to_vec()),
        ("changed manifest", cuts_and_changes(b'U', &manifest_with("update", "files", &small))),
        ("changed sources manifest", cuts_and_changes(b'O', &manifest_with("sources", "files", &small))),
        ("changed archive", cuts_and_changes(b'F', &archive)),
        ("random", (0..4000).map(|_| random.case()).collect()),
    ]
}
