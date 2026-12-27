use super::random::Random;

const SPACES: [&str; 8] = ["", "", "", "", " ", "\n", "\t", "\r\n "];
const JUNK: [&str; 24] = [
    "null",
    "true",
    "false",
    "{}",
    "[]",
    "[1,[2,{\"a\":null}]]",
    "{\"text\":\"x\",\"a\":[]}",
    "\"\"",
    "\"\\u0000\"",
    "\"\\uD83D\\uDE00\"",
    "\"\\uD83D\"",
    "\"\\q\"",
    "01",
    "1.",
    ".5",
    "-",
    "1e",
    "1e400",
    "1e-400",
    "NaN",
    "nul",
    "[1,]",
    "{\"a\":1,}",
    "",
];
const NUMBERS: [&str; 20] = [
    "0",
    "-0",
    "0.0",
    "0e5",
    "1",
    "1.0",
    "1e0",
    "10E-1",
    "0.1e+1",
    "1e2",
    "4096",
    "8192",
    "8192.5",
    "1000001",
    "-1",
    "4294967295",
    "4294967296",
    "-5",
    "0.30000000000000004",
    "123456789012345678901234567890",
];

pub fn number(random: &mut Random, value: f64) -> String {
    match random.below(40) {
        0 => random.pick(&JUNK).into(),
        1 | 2 => random.pick(&NUMBERS).into(),
        3 => format!("{value:e}"),
        4 => format!("{value:E}"),
        5 => format!("{value:.3}"),
        _ => value.to_string(),
    }
}

pub fn string(random: &mut Random, text: &str) -> String {
    let mut result = String::from("\"");
    let escapes_more = random.one_in(6);
    for character in text.chars() {
        match character {
            '"' | '\\' => result.extend(['\\', character]),
            '\0'..'\x20' if !random.one_in(30) => result.push_str(&format!("\\u{:04x}", u32::from(character))),
            '/' if random.one_in(2) => result.push_str("\\/"),
            _ if escapes_more && random.one_in(2) => {
                character.encode_utf16(&mut [0; 2]).iter().for_each(|unit| result.push_str(&format!("\\u{unit:04X}")));
            }
            _ => result.push(character),
        }
    }
    result + "\""
}

pub fn list(random: &mut Random, start: char, items: &[String], end: char) -> String {
    let mut result = String::from(start);
    for (index, item) in items.iter().enumerate() {
        result.push_str(random.pick(&SPACES));
        result.push_str(item);
        result.push_str(random.pick(&SPACES));
        if index + 1 < items.len() || random.one_in(100) {
            result.push(',');
        }
    }
    result.push(end);
    result
}

pub fn array(random: &mut Random, mut items: Vec<String>) -> String {
    match random.below(80) {
        0 => drop(items.pop()),
        1 => items.push(random.pick(&JUNK).into()),
        _ => {}
    }
    list(random, '[', &items, ']')
}

pub fn numbers(random: &mut Random, values: &[f64]) -> String {
    let items = values.iter().map(|&value| number(random, value)).collect();
    array(random, items)
}

pub fn object(random: &mut Random, members: &[(&str, String)]) -> String {
    let mut items: Vec<_> = members.iter().map(|(name, value)| (string(random, name), value.clone())).collect();
    for index in (1..items.len()).rev().filter(|_| random.one_in(2)).collect::<Vec<_>>() {
        items.swap(index, random.below(index + 1));
    }
    let at = random.below(items.len() + 1);
    match random.below(40) {
        0 => drop(items.pop()),
        1 => items.insert(at, ("\"other\"".into(), random.pick(&JUNK).into())),
        2 => items.insert(at, (string(random, members[at.min(members.len() - 1)].0), random.pick(&JUNK).into())),
        3 => items[at.min(members.len() - 1)].1 = random.pick(&JUNK).into(),
        _ => {}
    }
    let items: Vec<_> = items
        .into_iter()
        .map(|(name, value)| [name, random.pick(&SPACES).into(), ":".into(), value].concat())
        .collect();
    list(random, '{', &items, '}')
}

pub fn encoded(random: &mut Random, text: &str) -> Vec<u8> {
    let mark = if random.one_in(2) { "\u{FEFF}" } else { "" };
    let text = match random.below(12) {
        0 => [text, " x"].concat(),
        1 => ["\n\t ", text, " \r\n"].concat(),
        _ => text.into(),
    };
    let marked = [mark, &text].concat();
    match random.below(30) {
        0 => marked.encode_utf16().flat_map(u16::to_le_bytes).collect(),
        1 => marked.encode_utf16().flat_map(u16::to_be_bytes).collect(),
        2 => marked.chars().flat_map(|character| u32::from(character).to_le_bytes()).collect(),
        3 => marked.chars().flat_map(|character| u32::from(character).to_be_bytes()).collect(),
        4 => marked.into_bytes(),
        _ => text.into_bytes(),
    }
}
