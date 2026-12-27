use super::random::Random;
use super::{TEXTS, links};

const LINE_ENDS: [&str; 9] = ["\r\n", "\r\n", "\r\n", "\r\n", "\n", "\n", "\r", "\r\n\r\n", " \t\r\n"];
const NAMES: [&str; 38] = [
    "N",
    "N",
    "FN",
    "FN",
    "ORG",
    "TITLE",
    "BDAY",
    "BDAY",
    "TEL",
    "TEL",
    "TEL",
    "EMAIL",
    "EMAIL",
    "URL",
    "URL",
    "ADR",
    "ADR",
    "X-SOCIALPROFILE",
    "SOCIALPROFILE",
    "IMPP",
    "IMPP",
    "X-AIM",
    "X-JABBER",
    "X-ICQ",
    "X-SKYPE",
    "X-SKYPE-USERNAME",
    "X-MSN",
    "X-YAHOO",
    "X-GOOGLE-TALK",
    "X-QQ",
    "X-ABLABEL",
    "X-ABLABEL",
    "X-ABSHOWAS",
    "VERSION",
    "NOTE",
    "PHOTO",
    "X-S\u{212A}YPE",
    "",
];
const GROUPS: [&str; 8] = ["item1", "item1", "item2", "ITEM1", "", "a.b", "é", "e\u{301}"];
const TYPES: [&str; 32] = [
    "HOME",
    "WORK",
    "OTHER",
    "CELL",
    "MOBILE",
    "IPHONE",
    "MAIN",
    "PAGER",
    "FAX",
    "VOICE",
    "PREF",
    "INTERNET",
    "DOM",
    "INTL",
    "POSTAL",
    "PARCEL",
    "HOMEPAGE",
    "home",
    "Cell",
    "pref",
    "fax",
    "custom",
    "дача",
    "",
    " home ",
    "ß",
    "wor\u{212A}",
    "QUOTED-PRINTABLE",
    "twitter",
    "e\u{301}",
    "VALUE",
    "TEXT",
];
const PARAMETERS: [&str; 30] = [
    "PREF=1",
    "PREF=2",
    "PREF=100",
    "PREF=0",
    "PREF=101",
    "PREF=+3",
    "PREF=03",
    "PREF=003",
    "PREF=",
    "VALUE=TEXT",
    "VALUE=uri",
    "value=text",
    "X-APPLE-OMIT-YEAR=1604",
    "LABEL=\"1 Main St; Flat: 2\"",
    "LABEL=",
    "X-SERVICE-TYPE=Skype",
    "X-SERVICE-TYPE=telegram",
    "SERVICE-TYPE=Other",
    "X-SERVICE-TYPE=",
    "x-user=john.doe",
    "=",
    "a=b=c",
    "\"",
    "\"a;b\"",
    " KEY = \"value\" ",
    "KEY=\"",
    "KEY=\"\"",
    "\u{37E}HOME",
    "CHARSET=UTF-8",
    "ENCODING=b",
];
const CHARSETS: [&str; 32] = [
    "UTF-8",
    "utf-8",
    "UTF8",
    "ISO-8859-1",
    "latin1",
    "ISO-8859-2",
    "ISO-8859-5",
    "ISO-8859-7",
    "ISO-8859-9",
    "ISO-8859-15",
    "WINDOWS-1250",
    "windows-1251",
    "CP1252",
    "WINDOWS-1253",
    "WINDOWS-1254",
    "KOI8-R",
    "KOI8-U",
    "SHIFT_JIS",
    "SJIS",
    "EUC-JP",
    "GB18030",
    "GBK",
    "GB2312",
    "BIG5",
    "EUC-KR",
    "MACINTOSH",
    "MACROMAN",
    "unknown",
    "",
    " UTF-8 ",
    "\"KOI8-R\"",
    "ISO8859-5",
];
const DATES: [&str; 40] = [
    "1985-04-12",
    "19850412",
    "1985/04/12",
    "--0412",
    "--04-12",
    "--0229",
    "1604-02-29",
    "1985-04-12T10:00:00Z",
    "0000-01-01",
    "1985-02-30",
    "2000-02-30",
    "1900-02-29",
    "1985-04-31",
    "1985-12-32",
    "1985-13-01",
    "1985-00-10",
    "1985-04-00",
    "-1985-04-12",
    "1985--04-12",
    "+1985-4-12",
    "1985-4-1",
    "85-4-1",
    "99999999999-1-1",
    "9999999999999999999-1-1",
    "20001",
    "99999999",
    "00010101",
    "  1985-04-12  ",
    "1985-04-12-1",
    "1985-04",
    "T1985-04-12",
    "--",
    "--1",
    "--04121",
    "1985-04-120",
    "1985-1-99",
    "1985-+4-+1",
    "April 12",
    "",
    "1985\\-04\\-12",
];
const PHONES: [&str; 14] = [
    "+14155552671",
    "+1 (415) 555-2671",
    "+1\\;ext=2",
    "8 800",
    " 12 ",
    "",
    "0123",
    "\u{200B}1\u{3000}",
    "tel:+1415",
    "1\\,2",
    "\\n1",
    "+7\u{301}",
    "+٧٧٧",
    "1;2",
];
const SOCIAL: [&str; 12] = [
    "https://twitter.com/user",
    "https://www.example.org/u",
    "http://WWW.Example.org/",
    "x-apple:user",
    "x-apple:",
    "user",
    "",
    "skype:name",
    "xmpp:user@example.org",
    "telegram:user",
    "AIM:a:b",
    ":",
];
const FORMATTED: [&str; 20] = [
    "Dr. Alice Jane Example",
    "Alice",
    "Alice Example",
    "Example, Alice",
    "Example\\, Alice",
    "山田太郎",
    "山田 太郎",
    "山",
    "Иван Иванов",
    "Mr. X",
    "Dr.",
    "Dr. ",
    " a  b\tc ",
    "a b c d e",
    "A.\u{301} B C",
    "é e\u{301}",
    "\u{3000}山\u{3000}",
    ",",
    "a,b,c",
    "a\u{A0}b\u{2028}c",
];
const ESCAPES: [&str; 20] = [
    "\\n",
    "\\N",
    "\\,",
    "\\;",
    "\\\\",
    "\\",
    "\\:",
    ";",
    ";",
    ",",
    ":",
    "\"",
    "=",
    "=3D",
    "\\\u{301}",
    ";\u{301}",
    "\u{37E}",
    ".",
    "\\n\u{301}",
    "\u{600};",
];

fn cased(random: &mut Random, text: &str) -> String {
    match random.below(8) {
        0 => text.to_lowercase(),
        1 => text.chars().map(|sign| if random.one_in(2) { sign.to_ascii_lowercase() } else { sign }).collect(),
        _ => text.into(),
    }
}

fn free(random: &mut Random) -> String {
    (0..random.below(6)).map(|_| if random.one_in(3) { random.pick(&ESCAPES) } else { random.pick(&TEXTS) }).collect()
}

fn structured(random: &mut Random, most: usize) -> String {
    let count = random.below(most + 2);
    (0..count).map(|_| if random.one_in(3) { String::new() } else { free(random) }).collect::<Vec<_>>().join(";")
}

fn value(random: &mut Random, name: &str) -> String {
    if random.one_in(12) {
        return free(random);
    }
    match name {
        "N" => structured(random, 5),
        "FN" => random.pick(&FORMATTED).into(),
        "ORG" => structured(random, 2),
        "BDAY" => random.pick(&DATES).into(),
        "TEL" => random.pick(&PHONES).into(),
        "URL" => random.pick(&["https://example.org/", "https://example.org/;a", "a b", "", ";"]).into(),
        "ADR" => structured(random, 8),
        "X-SOCIALPROFILE" | "SOCIALPROFILE" | "IMPP" if random.one_in(4) => links::link(random),
        "X-SOCIALPROFILE" | "SOCIALPROFILE" | "IMPP" => random.pick(&SOCIAL).into(),
        "X-ABSHOWAS" => random.pick(&["COMPANY", "company", "person", ""]).into(),
        "VERSION" => random.pick(&["2.1", "3.0", "4.0", "", " 2.1", "2\u{301}", "21"]).into(),
        "PHOTO" => "QUJD".repeat(random.below(90)),
        _ => free(random),
    }
}

fn quoted(random: &mut Random, value: &str) -> String {
    let mut result = String::new();
    let mut other = (0..random.below(9)).map(|_| random.below(256) as u8).collect::<Vec<_>>();
    if !random.one_in(3) {
        other.clear();
    }
    for &byte in value.as_bytes().iter().chain(&other) {
        match byte {
            b' '..=b'~' if byte != b'=' && !random.one_in(9) => result.push(byte.into()),
            _ if random.one_in(4) => result.push_str(&format!("={byte:02x}")),
            _ => result.push_str(&format!("={byte:02X}")),
        }
        if random.one_in(25) {
            result.push_str(random.pick(&["=\r\n", "=\n", "=\r\n ", "= \r\n", "=", "=4", "=\r\n=41"]));
        }
    }
    result
}

fn folded(random: &mut Random, line: &str) -> Vec<u8> {
    let mut result = Vec::new();
    let splits_letters = random.one_in(8);
    for (index, &byte) in line.as_bytes().iter().enumerate() {
        if index > 0 && random.one_in(40) && (splits_letters || line.is_char_boundary(index)) {
            result.extend_from_slice(random.pick(&["\r\n ", "\n ", "\r\n\t", "\r ", "\r\n  "]).as_bytes());
        }
        result.push(byte);
    }
    result
}

fn line(random: &mut Random) -> Vec<u8> {
    let name = random.pick(&NAMES);
    let mut line = String::new();
    if random.one_in(4) {
        line += random.pick(&GROUPS);
        line += random.pick(&[".", ".", ".", ".\u{301}"]);
    }
    line += &cased(random, name);
    let mut is_quoted = false;
    for _ in 0..random.below(4) {
        line += random.pick(&[";", ";", ";", ";", ";;", " ; ", "\u{37E}"]);
        match random.below(8) {
            0..=2 => line += random.pick(&TYPES),
            3 | 4 => {
                let types: Vec<_> = (0..random.below(4)).map(|_| random.pick(&TYPES)).collect();
                line += random.pick(&["TYPE=", "type=", "Type = "]);
                line += &if random.one_in(5) { format!("\"{}\"", types.join(",")) } else { types.join(",") };
            }
            5 | 6 => line += random.pick(&PARAMETERS),
            _ => {
                is_quoted = true;
                line += random.pick(&["ENCODING=QUOTED-PRINTABLE", "QUOTED-PRINTABLE", "encoding=quoted-printable"]);
                if random.one_in(2) {
                    line += ";CHARSET=";
                    line += random.pick(&CHARSETS);
                }
            }
        }
    }
    line += random.pick(&[":", ":", ":", ":", ":", ":", ":", ":", ":", " : ", ":\u{301}", ""]);
    let value = value(random, name);
    line += &if is_quoted { quoted(random, &value) } else { value };
    folded(random, &line)
}

pub fn card(random: &mut Random) -> Vec<u8> {
    let mut bytes = Vec::new();
    let line_end = random.pick(&["\r\n", "\r\n", "\n", "\r"]).as_bytes();
    for _ in 0..random.pick(&[1, 1, 1, 1, 1, 2, 3, 17]) {
        let mut depth = 0;
        let count = random.below(14);
        for index in 0..=count + 1 {
            match index {
                0 => bytes.extend_from_slice(
                    random.pick(&["BEGIN:VCARD", "BEGIN:VCARD", "BEGIN:VCARD", "begin:vcard"]).as_bytes(),
                ),
                1 if !random.one_in(6) => {
                    bytes.extend_from_slice(b"VERSION:");
                    bytes.extend_from_slice(random.pick(&["2.1", "3.0", "4.0"]).as_bytes());
                }
                _ if index > count => {
                    let end =
                        random.pick(&["END:VCARD", "END:VCARD", "END:VCARD", "END:VCARD", "End:vCard", "END:VCARD \t"]);
                    bytes.extend_from_slice(end.as_bytes());
                }
                _ if random.one_in(120) => {
                    depth += 1;
                    bytes.extend_from_slice(b"BEGIN:VCARD");
                }
                _ if depth > 0 && random.one_in(3) => {
                    depth -= 1;
                    bytes.extend_from_slice(b"END:VCARD");
                }
                _ => bytes.append(&mut line(random)),
            }
            bytes.extend_from_slice(if random.one_in(12) { random.pick(&LINE_ENDS).as_bytes() } else { line_end });
        }
    }
    match (random.below(40), str::from_utf8(&bytes)) {
        (0, Ok(text)) => ["\u{FEFF}", text].concat().encode_utf16().flat_map(u16::to_le_bytes).collect(),
        (1, Ok(text)) => ["\u{FEFF}", text].concat().encode_utf16().flat_map(u16::to_be_bytes).collect(),
        (2, Ok(text)) => text.encode_utf16().flat_map(u16::to_le_bytes).collect(),
        (3, Ok(text)) => text.encode_utf16().flat_map(u16::to_be_bytes).collect(),
        (4, _) => ["\u{FEFF}".as_bytes(), &bytes].concat(),
        (5, _) => ["\r\n \r\n".as_bytes(), &bytes].concat(),
        (6, _) => ["note\r\n".as_bytes(), &bytes].concat(),
        _ => bytes,
    }
}
