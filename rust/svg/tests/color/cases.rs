use super::documents::{DOCUMENTS, TOKENS, document, one};
use super::random::Random;

pub struct Case {
    pub limit: u64,
    pub size: [f64; 2],
    pub data: Vec<u8>,
}

impl Case {
    fn new(data: impl Into<Vec<u8>>) -> Self {
        Self { limit: 0, size: [100.0, 80.0], data: data.into() }
    }

    pub fn frame(&self) -> Vec<u8> {
        let mut result = self.limit.to_le_bytes().to_vec();
        result.extend(self.size.iter().flat_map(|side| side.to_le_bytes()));
        result.extend((self.data.len() as u32).to_le_bytes());
        result.extend(&self.data);
        result
    }
}

pub type Group = (&'static str, Vec<Case>);

pub fn recorded() -> Vec<Group> {
    let mut random = Random::new(4573);
    let mut group = |name, count, make: fn(&mut Random) -> Case| -> Group {
        (name, (0..count).map(|_| make(&mut random)).collect())
    };
    vec![
        ("documents", DOCUMENTS.iter().map(|text| Case::new(*text)).collect()),
        ("truncated", truncated()),
        ("extreme", extreme()),
        ("budgets", budgets()),
        group("ordinary", 1600, ordinary),
        group("damaged", 1600, damaged),
    ]
}

pub fn random(seed: u64, count: usize) -> Vec<Case> {
    let mut random = Random::new(seed);
    (0..count).map(|index| if index % 2 == 0 { ordinary(&mut random) } else { damaged(&mut random) }).collect()
}

fn size(random: &mut Random) -> [f64; 2] {
    let sides = [0.0, 1.0, 64.0, 100.0, 512.5, 1440.0, -3.0, 1e30];
    [0; 2].map(|_| if random.one_in(8) { sides[random.below(8)] } else { random.below(4000) as f64 / 4.0 })
}

fn ordinary(random: &mut Random) -> Case {
    let limit = if random.one_in(5) { 1 + random.below(6000) as u64 } else { 0 };
    Case { limit, size: size(random), ..Case::new(document(random)) }
}

fn damaged(random: &mut Random) -> Case {
    let mut data =
        if random.one_in(3) { random.pick(DOCUMENTS).as_bytes().to_vec() } else { document(random).into_bytes() };
    for _ in 0..=random.below(3) {
        if data.is_empty() {
            break;
        }
        let place = random.below(data.len());
        let end = data.len().min(place + 1 + random.below(24));
        match random.below(6) {
            0 => data[place] = random.below(256) as u8,
            1 => data[place] = b" \"'<>&;/=-.eE%,#0"[random.below(17)],
            2 => drop(data.drain(place..end)),
            3 => {
                let part = data[place..end].to_vec();
                let target = random.below(data.len());
                data.splice(target..target, part);
            }
            _ => drop(data.splice(place..place, one(random, TOKENS).bytes())),
        }
    }
    Case { size: size(random), ..Case::new(data) }
}

fn truncated() -> Vec<Case> {
    let text = DOCUMENTS[2];
    let whole = (0..=text.len()).map(|end| Case::new(&text.as_bytes()[..end]));
    let sheet =
        "/* a */@import 'x';.a , rect.b#c{fill:red;stroke : blue ! x;;:;a}@media y{.a{fill:tan}}*{fill:url( '#c' )}";
    let sheets =
        (0..=sheet.len()).map(|end| framed(&format!("<style>{}</style><rect class='a b' id='c'/>", &sheet[..end])));
    whole.chain(sheets).collect()
}

fn framed(body: &str) -> Case {
    Case::new(format!("<svg viewBox=\"0 0 9 9\">{body}</svg>"))
}

fn extreme() -> Vec<Case> {
    let nested = |count: usize| {
        let (open, close) = ("<g opacity='.5' font-size='1.01em'>".repeat(count), "</g>".repeat(count));
        format!("{open}<path stroke-dasharray='1 2 3'/>{close}<path/>")
    };
    let dashes = |count: usize, end: &str| format!("<path stroke-dasharray='{}{end}'/>", vec!["1"; count].join(","));
    let styled = |sheet: String| format!("<style>{sheet}</style><rect class='a b' id='c'/><g class='b'/>");
    let spaces = |count: usize| " ".repeat(count);
    let mut bodies: Vec<String> = [1, 100, 254, 255, 256, 257].map(nested).into();
    for count in [1022, 1023, 1024, 1025, 1026] {
        bodies.extend(["", ",", ",,", ", ,2"].map(|end| dashes(count, end)));
    }
    bodies.extend([32_767, 32_768, 32_769].map(|count| styled(".a,".repeat(count - 1) + "g{fill:red}")));
    bodies.extend([
        styled(".a{fill:red}.b{fill:blue}".repeat(500)),
        styled(format!("{}{{fill:red}}", ".a.b".repeat(500))),
        styled("{".repeat(5000)),
        styled("a{".repeat(300) + &"}".repeat(299) + ".a{fill:red}"),
        styled(format!("/*{}*/.a{{fill:red}}/*", "/*{".repeat(500))),
        format!("<rect style=\"{}\"/>", "fill:red;".repeat(3000)),
        format!("<rect style=\"{}\"/>", "fill:red!;stroke:tan;".repeat(300)),
        format!("<rect style=\"{}\"/>", "/*".repeat(3000)),
        format!("<rect style=\"{}\"/>", "/**/fill:red;".repeat(300)),
        format!("<text>{}</text>", "a<a/>".repeat(3000)),
        format!("<rect class=\"{}\"/><style>.a{{}}</style>", "a ".repeat(3000)),
        format!("<use href=\"#{0}\"/><g id=\"{0}\"/>", "i".repeat(5000)),
    ]);
    for count in 61..=66 {
        bodies.push(format!("<g paint-order='fill{}stroke'/>", spaces(count - 9)));
        bodies.push(format!("<g fill='rgb(1,2,3{}'/>", spaces(count - 10) + ")"));
    }
    for count in 250..=258 {
        bodies.push(format!("<g style='font:{}12px mono;fill:red'/>", spaces(count).replace("  ", "x ")));
        bodies.push(format!("<g font-family='{}mono'/>", "x".repeat(count)));
    }
    for count in [17, 18, 19, 20, 62, 63, 64, 65, 400] {
        let digits = "9".repeat(count);
        bodies.push(format!(
            "<g opacity='.{digits}' stroke-width='{digits}' font-size='1.{digits}em' fill='rgb({digits},.{digits},1)'/>"
        ));
    }
    let mut cases: Vec<Case> = bodies.iter().map(|body| framed(body)).collect();
    let numbers = ["0", "-1", "0.001", "1e-30", "1e30", "3e38", "1e300", "0e999", "nan", "", "5%", "2em", "2cm"];
    for width in numbers {
        for height in numbers {
            cases.push(Case::new(format!("<svg width='{width}' height='{height}'/>")));
            cases.push(Case::new(format!("<svg width='{width}' height='{height}' viewBox='1 2 30 40'/>")));
            cases.push(Case::new(format!("<svg viewBox='0 -5 {width} {height}' preserveAspectRatio='xMinYMid'/>")));
        }
    }
    for bad in [&[0x80][..], &[0xC0, 0xAF], &[0xE2, 0x84], &[0xE2, 0x84, 0xAA], &[0xFF]] {
        for (open, close) in
            [("<g fill='blac", "'/>"), ("<g id='", "'/>"), ("<", "/>"), ("<style>.", "{fill:red}</style>")]
        {
            cases.push(Case::new([b"<svg>", open.as_bytes(), bad, close.as_bytes(), b"</svg>"].concat()));
        }
    }
    cases.push(Case::new("<:svg width='1' height='1'><:g/></:svg>"));
    cases.extend([131_071, 131_072].map(|count| framed(&"<a/>".repeat(count))));
    cases.extend([131_072, 131_073].map(|count| framed(&format!("<text>{}</text>", "a<?b?>".repeat(count)))));
    cases.extend([0, 1].map(|more| framed(&" ".repeat((1 << 23) + more - framed("").data.len()))));
    cases
}

fn budgets() -> Vec<Case> {
    let text = "<style>.a{fill:red}.b.a{fill:blue;stroke:tan}#c{x:y}*{fill:none}</style><g class='a b' id='c'><rect class='a'/></g>";
    (1..260).map(|limit| Case { limit, ..framed(text) }).collect()
}
