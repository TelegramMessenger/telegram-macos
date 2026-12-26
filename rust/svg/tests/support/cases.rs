use super::documents::{self, DOCUMENTS, HEADERS, TOKENS};
use super::random::Random;

pub enum Kind {
    Text,
    Prepared,
}

pub struct Case {
    pub kind: Kind,
    pub limit: u64,
    pub size: [f64; 2],
    pub data: Vec<u8>,
}

impl Case {
    fn text(data: impl Into<Vec<u8>>) -> Self {
        Self { kind: Kind::Text, limit: 0, size: [100.0, 80.0], data: data.into() }
    }

    fn prepared(data: Vec<u8>) -> Self {
        Self { kind: Kind::Prepared, ..Self::text(data) }
    }

    pub fn frame(&self) -> Vec<u8> {
        let mut result = vec![matches!(self.kind, Kind::Prepared) as u8];
        result.extend(self.limit.to_le_bytes());
        result.extend(self.size.iter().flat_map(|side| side.to_le_bytes()));
        result.extend((self.data.len() as u32).to_le_bytes());
        result.extend(&self.data);
        result
    }
}

pub type Group = (&'static str, Vec<Case>);

pub fn recorded() -> Vec<Group> {
    let mut random = Random::new(4497);
    let mut group = |name, count, make: fn(&mut Random) -> Case| -> Group {
        (name, (0..count).map(|_| make(&mut random)).collect())
    };
    vec![
        ("documents", DOCUMENTS.iter().map(|text| Case::text(*text)).collect()),
        ("truncated", truncated()),
        ("extreme", extreme()),
        ("limits", limits()),
        group("ordinary", 700, ordinary),
        group("strange", 1000, strange),
        group("damaged", 1500, damaged),
        group("headers", 500, header),
        group("prepared", 700, prepared),
    ]
}

pub fn random(seed: u64, count: usize) -> Vec<Case> {
    let mut random = Random::new(seed);
    let makers = [ordinary, strange, strange, damaged, damaged, damaged, header, prepared];
    (0..count).map(|index| makers[index % makers.len()](&mut random)).collect()
}

fn size(random: &mut Random) -> [f64; 2] {
    let sides = [0.0, 1.0, 64.0, 100.0, 512.5, 1440.0, -3.0, 1e30];
    [0; 2].map(|_| if random.one_in(8) { sides[random.below(8)] } else { random.below(4000) as f64 / 4.0 })
}

fn ordinary(random: &mut Random) -> Case {
    Case { size: size(random), ..Case::text(documents::document(random, false)) }
}

fn strange(random: &mut Random) -> Case {
    let data = without_astral(documents::document(random, true).into_bytes());
    let limit = if random.one_in(4) { 1000 + random.below(300_000) as u64 } else { 0 };
    Case { limit, size: size(random), ..Case::text(data) }
}

fn damaged(random: &mut Random) -> Case {
    let mut data = if random.one_in(2) {
        random.pick(DOCUMENTS).as_bytes().to_vec()
    } else {
        documents::document(random, false).into_bytes()
    };
    for _ in 0..=random.below(5) {
        if data.is_empty() {
            break;
        }
        let place = random.below(data.len());
        let end = data.len().min(place + 1 + random.below(24));
        match random.below(6) {
            0 => data[place] = random.below(256) as u8,
            1 => data[place] = b" \"'<>&;/=-.eE%,#0"[random.below(17)],
            2 => drop(data.drain(place..end)),
            3 => drop(data.splice(place..place, random.pick(TOKENS).bytes())),
            4 => {
                let part = data[place..end].to_vec();
                let target = random.below(data.len());
                data.splice(target..target, part);
            }
            _ if random.one_in(4) => data.truncate(place),
            _ => drop(data.splice(place..place, random.pick(TOKENS).bytes())),
        }
    }
    Case { size: size(random), ..Case::text(without_astral(data)) }
}

fn header(random: &mut Random) -> Case {
    let mut data = Vec::new();
    for _ in 0..1 + random.below(9) {
        data.extend(random.pick(HEADERS).bytes());
    }
    if random.one_in(2) {
        data.extend(b"<svg viewBox='0 0 9 9'><path d='M0 0h9v9'/></svg>");
    }
    Case::text(data)
}

fn prepared(random: &mut Random) -> Case {
    let numbers = [0.0, -1.0, 1e6, -1e6, 1_000_000.06, f32::MAX, f32::INFINITY, f32::NAN, 0.1];
    let mut data = Vec::new();
    for _ in 0..2 {
        let side = if random.one_in(12) { random.next() as i32 } else { 1 + random.below(3000) as i32 };
        data.extend(side.to_le_bytes());
    }
    for _ in 0..random.below(30) {
        let command = if random.one_in(60) { random.below(256) as u8 } else { 1 + random.below(10) as u8 };
        data.push(command);
        let floats = [0, 0, 2, 0, 2, 2, 6][usize::from(command) % 7];
        let is_line = command == 2;
        if is_line || command == 1 {
            data.push(random.below(256) as u8);
        }
        for _ in 0..if command > 6 { 0 } else { floats } {
            let value = if random.one_in(60) { numbers[random.below(9)] } else { random.below(100_000) as f32 / 64.0 };
            data.extend(value.to_le_bytes());
        }
        if is_line {
            data.extend([0; 2].map(|_| if random.one_in(40) { 3 } else { random.below(3) as u8 }));
        }
    }
    if random.one_in(4) {
        data.truncate(random.below(data.len() + 1));
    }
    Case::prepared(data)
}

fn truncated() -> Vec<Case> {
    let text = "\u{FEFF}<?xml version='1.0' encoding=\"utf-8\"?><!DOCTYPE svg PUBLIC \"a\" 'b' [<!ENTITY c \"d\">]><!-- é -->\
        <svg viewBox='0 0 20 9.5'><style>.a{fill:none;stroke:#123}</style><g id=\"GiftPatterns\" class=\"a\">\
        <rect x='1.5' y='-2e1' width='9' height='8' fill='#F0f'/></g><path d='M1 2a3 4 5 0 1 6 7z' b='&c;&lt;'/></svg>\n";
    (0..=text.len()).map(|end| Case::text(&text.as_bytes()[..end])).collect()
}

fn framed(body: &str) -> Vec<u8> {
    format!("<svg viewBox=\"0 0 9 9\">{body}</svg>").into_bytes()
}

fn extreme() -> Vec<Case> {
    let slots = |count: usize| {
        let slot = "<rect width=\"100\" height=\"100\" FILL=\"#Ff00fF\" fill=\"#F0f\"/>";
        format!("<g id=\"GiftPatterns\">{}</g>", slot.repeat(count))
    };
    let nested = |count: usize| {
        let (open, close) = ("<g opacity='.5' transform='scale(1.01)'>".repeat(count), "</g>".repeat(count));
        format!("{open}<path d='M0 0h9v9'/>{close}<path d='M0 0h9v9'/>")
    };
    let gradients = |count: usize| -> String {
        let link = |index| format!("<linearGradient id='g{index}' xlink:href='#g{}'/>", index + 1);
        let links: String = (0..count).map(link).collect();
        format!(
            "{links}<linearGradient id='g{count}'><stop offset='1'/></linearGradient><path fill='url(#g0)' d='M0 0h9v9'/>"
        )
    };
    let attributes = |count: usize| {
        let names: String = (0..count).map(|index| format!(" a{index}='1'")).collect();
        format!("<rect{names} width='5' height='6'/>")
    };
    let mut bodies: Vec<String> = [1, 126, 127, 128, 254, 255, 256, 257, 5000].map(nested).into();
    bodies.extend([1, 2, 62, 63, 64, 65, 200].map(gradients));
    bodies.extend([8, 9, 40, 125, 126, 127, 128, 400].map(attributes));
    bodies.extend([64, 4096, 4097].map(slots));
    bodies.extend([
        "<linearGradient id='a' xlink:href='#a'/><path fill='url(#a)' stroke='#000' d='M0 0h9v9'/>".into(),
        "<linearGradient id='a' xlink:href='#b'/><linearGradient id='b' xlink:href='#a'/><path fill='url(#a)' d='M0 0h9v9'/>".into(),
        format!("<path style=\"{}\" d=\"M0 0h9v9\"/>", "style:".repeat(2000)),
        format!("<path style=\"{}fill:none\" d=\"M0 0h9v9\"/>", "style:".repeat(80)),
        format!("<path d=\"M0 0{}\"/>", "l1 1".repeat(20_000)),
        format!("<path d=\"M0 0{}\"/>", "z".repeat(5000)),
        format!("<path d=\"{}\"/>", "M1 2h3".repeat(5000)),
        format!("<path d=\"M0 0h9v9\" transform=\"{}\"/>", "translate(1 2) ".repeat(5000)),
        format!("<polygon points=\"{}\"/>", "1.5,2 ".repeat(5000)),
        format!("<!--{}-->", "- ".repeat(5000)),
        format!("<style>{}</style><rect class='b' class2=\"b\" width='4' height='4'/>", ".a,.b{fill:none}".repeat(500)),
        format!("<style>.a{{{}}}</style>{}", "fill:none;".repeat(300), "<rect class=\"a\" width=\"9\" height=\"9\"/>".repeat(300)),
    ]);
    for count in [125, 126, 127, 128, 129, 200] {
        let (open, close) = ("<g transform='scale(1.01)'>".repeat(count), "</g><path d='M0 0h9v9'/>".repeat(count));
        bodies.push(open + &close);
    }
    for count in 509..=513 {
        bodies.push(format!("<path style=\"transform:scale(2{})\" d=\"M0 0h9v9\"/>", " ".repeat(count - 8)));
        let spaces = " ".repeat(count - 17);
        bodies.push(format!(
            "<path style=\"stroke-width:1; {spaces}stroke-width:2{spaces}\" stroke=\"red\" d=\"M0 0h9v9\"/>"
        ));
    }
    for count in 60..=66 {
        let id = "i".repeat(count);
        let gradient = format!("<linearGradient id='{id}'><stop offset='1'/></linearGradient>");
        let link = format!("<linearGradient id='b' xlink:href='#{id}'/><path fill='url(#b)' d='M0 0h9v9'/>");
        bodies.push(format!("{gradient}{link}<path fill='url(#{id}i)' d='M0 0h9v9'/>"));
    }
    for (rx, ry) in [("5e-6", "1"), ("5e-5", "1"), ("1", "5e-6"), ("1", "5e-5"), ("1", "5e-4"), ("-1", "2"), ("-1", "")]
    {
        bodies.push(format!("<rect width='9' height='9' rx='{rx}' ry='{ry}'/>"));
    }
    for digits in [16, 17, 18, 19, 61, 62, 63, 64, 65] {
        let (nines, threes) = ("9".repeat(digits), "3".repeat(digits));
        bodies.push(format!("<path d='M{nines} 1L.{threes} 1.{nines}l1e{} 1{threes}'/>", "0".repeat(digits - 2) + "1"));
    }
    for name in [62, 63, 64, 65] {
        bodies.push(format!("<a b='&#{}65;'/><path d='M0 0h9v9'/>", "0".repeat(name - 3)));
    }
    let numbers = [
        "0",
        "-1",
        "0.001",
        "1e-30",
        "1e9",
        "1e30",
        "3e38",
        "1e300",
        "0e999",
        "-0e999",
        "nan",
        "inf",
        "",
        "2147483647",
        "2147483648",
    ];
    let frames = numbers.iter().flat_map(|width| numbers.iter().map(move |height| (width, height)));
    let body = "<g id=\"GiftPatterns\"><rect width=\"10\" height=\"10\" fill=\"#f0f\"/></g>\
        <path d=\"M0 0L1e30 1e39 40 80\" stroke=\"#000\" stroke-width=\"1e30\"/>";
    let views = frames.clone().map(|(width, height)| format!("<svg viewBox=\"0 0 {width} {height}\">{body}</svg>"));
    let sizes = frames.map(|(width, height)| format!("<svg width='{width}' height='{height}'>{body}</svg>"));
    let mut cases: Vec<Case> = bodies.iter().map(|body| Case::text(framed(body))).collect();
    cases.extend(views.chain(sizes).map(Case::text));
    for bad in [
        &[0x80][..],
        &[0xC0, 0xAF],
        &[0xC2],
        &[0xE0, 0x9F, 0x80],
        &[0xED, 0xA0, 0x80],
        &[0xF4, 0x90, 0x80, 0x80],
        &[0xFF],
    ] {
        for (open, close) in [("<path d=\"M0 0h5v5\" id=\"", "\"/>"), ("<!-- ", " -->"), ("<title>", "</title>")] {
            let parts = [b"<svg viewBox='0 0 9 9'>", open.as_bytes(), bad, close.as_bytes(), b"</svg>"];
            cases.push(Case::text(parts.concat()));
        }
    }
    cases
}

fn limits() -> Vec<Case> {
    let sheet = format!("<style>.a{{{}}}</style>", "fill:none;".repeat(30));
    let gradient = "<linearGradient id='a'><stop offset='0'/><stop offset='1'/></linearGradient>";
    let small = framed(&format!("{gradient}<path fill='url(#a)' stroke='red' d='M0 0h9v9'/>"));
    let long = framed(&format!("<path d=\"M0 0{}\"/>", "h1".repeat(300)));
    let styled = framed(&(sheet + &"<rect class=\"a\" width=\"40\" height=\"80\"/>".repeat(20)));
    let slot = "<g id=\"GiftPatterns\"><rect x='1' width='9' height='9' fill='#f0f'/></g>";
    let wide = framed(&format!("{slot}<!-- {} -->", "é\u{1F600} ".repeat(5000)));
    let limited = |picture: &Vec<u8>, limit: usize| Case { limit: limit as u64, ..Case::text(picture.clone()) };
    let mut cases: Vec<Case> = (0..150).map(|step| limited(&small, 80_100 + step * 10)).collect();
    cases.extend((0..80).map(|step| limited(&long, 80_000 + step * 1000)));
    cases.extend((0..80).map(|step| limited(&styled, 60_000 + step * 1000)));
    let units = wide.len() - 5000 - 5000 * 2;
    for edge in [units, wide.len()] {
        cases.extend((0..12).map(|step| limited(&wide, edge * 8 - 24 + step * 4)));
    }
    let styled_wide = framed(&format!("<style>.a{{{}}}</style><rect class=\"a\"/>", "fill:none;".repeat(2000)));
    let units = styled_wide.len() + 20_000 - 1;
    cases.extend((0..12).map(|step| limited(&styled_wide, units * 8 - 24 + step * 4)));
    cases
}

fn without_astral(data: Vec<u8>) -> Vec<u8> {
    if !data.windows(10).any(|word| word == b"iftPattern") {
        return data;
    }
    data.utf8_chunks()
        .flat_map(|chunk| [text_without_astral(chunk.valid()).as_bytes(), chunk.invalid()].concat())
        .collect()
}

fn text_without_astral(mut rest: &str) -> String {
    let mut result = String::new();
    while let Some(scalar) = rest.chars().next() {
        let number = rest.strip_prefix("&#").and_then(|rest| rest.split_once(';'));
        let code = number.and_then(|(digits, _)| match digits.strip_prefix('x') {
            Some(digits) => u64::from_str_radix(digits, 16).ok(),
            None => digits.parse().ok(),
        });
        match (number, code) {
            (Some((_, after)), Some(0x1_0000..)) => rest = after,
            _ => {
                result.push(if scalar > '\u{FFFF}' { 'é' } else { scalar });
                rest = &rest[scalar.len_utf8()..];
            }
        }
    }
    result
}
