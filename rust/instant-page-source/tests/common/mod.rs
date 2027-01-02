use std::collections::BTreeMap;
use std::fmt::Write;
use telegram_instant_page_source::*;

const WORDS: [&str; 11] =
    ["", "é", "e\u{301}", "سطر", "👩‍💻", "a\r\nb", "א", "a\u{200d}", "☕️", "www.site.org", "other.org"];
const SIZE: Size = (32, 18);
const ROLES: [&str; 5] = ["photo", "video", "map", "cover", "thumbnail"];

fn rich(n: usize) -> Text<'static> {
    use Style::*;
    let styles = [Bold, Italic, Underline, Strike, Fixed, Marked, Spoiler, Subscript, Superscript];
    let s = WORDS[n % 11];
    let link = Link { target: "target", webpage_id: "", misnamed: false, contact: false, partial: false };
    let part = || {
        let t = Box::new(Text::Plain(s));
        match n / 11 % 13 {
            2 => {
                let misnamed = s == "other.org";
                Text::Link(Link { target: "https://site.org", webpage_id: "9:1", misnamed, ..link }, t)
            }
            3 => Text::Link(Link { target: "mailto:mail", contact: true, ..link }, t),
            4 => Text::Link(Link { target: "ton", partial: true, ..link }, t),
            5 => Text::Styled(Card, t),
            6 => Text::Anchor(s, if n.is_multiple_of(2) { Box::default() } else { t }),
            7 => Text::Emoji(7, "🙂"),
            8 => Text::Formula(s),
            9 => Text::Button(t),
            10 => Text::Image("x"),
            11 => Text::Link(link, t),
            _ => Text::Styled(Superscript, t),
        }
    };
    let styled = || Text::Styled(styles[n / 143 % 9], Box::new(part()));
    match n / 11 % 13 {
        0 => Text::Empty,
        1 => Text::Plain(s),
        _ => Text::Parts(vec![styled(), styled(), Text::Plain(s)]),
    }
}

fn caption(n: usize) -> Caption<'static> {
    Caption { text: rich(n), credit: rich(n / 7 + 31) }
}

pub fn make(seed: usize, page: usize) -> Block<'static> {
    use Block::*;
    let n = seed / 32;
    let flag = n & 1 != 0;
    let alt = n & 2 != 0;
    let t = || rich(n);
    let u = || rich(n / 7 + 31);
    let c = || caption(n);
    let p = || Text(Paragraph::Body, t());
    let picture = (n * 3) as u32;
    let photo = |drawing| match flag {
        true => Image { drawing, picture, size: SIZE, url: Some("url"), webpage_id: "9:1", caption: c(), spoiler: false },
        false => Unsupported,
    };
    let size = (page & 8 != 0).then_some(SIZE);
    let video = || match alt {
        true => Video { drawing: 1, picture: picture + 1, size, file: 2, autoplay: flag, caption: c(), spoiler: false },
        false => Unsupported,
    };
    let item = |number, checked, body| Item { number, checked, body };
    match seed % 32 {
        0 => Text(Paragraph::Title, t()),
        1 => Text(Paragraph::Subtitle, t()),
        2 => Text(Paragraph::Kicker, t()),
        3 => Text(Paragraph::Header, t()),
        4 => Text(Paragraph::Subheader, t()),
        5 => Text(Paragraph::Heading((n % 6) as i32), t()),
        6 => p(),
        7 => Text(Paragraph::Footer, t()),
        8 => Author(t(), (n % 11) as i32),
        9 => Code {
            text: t(),
            language: ["", "RS", "other"][n % 3],
            tokens: (n % 3 == 1).then(|| vec![Token { offset: 0, length: 1, kind: "word" }]),
        },
        10 => Divider,
        11 => Anchor(WORDS[n % 11]),
        12 => List {
            items: vec![
                item("1.", Some(flag), ItemBody::Text(t())),
                item("", None, ItemBody::Blocks(if alt { vec![p(), Divider] } else { vec![Anchor("n")] })),
                item("", None, ItemBody::Unknown),
            ],
            ordered: flag,
        },
        13 => Quote {
            children: vec![p(), if flag { Divider } else { Text(Paragraph::Title, u()) }],
            caption: u(),
            collapsed: alt,
        },
        14 => PullQuote(t(), u()),
        15 => Details {
            title: t(),
            children: vec![Details { title: u(), children: vec![p()], expanded: alt }, Divider],
            expanded: flag,
        },
        16 => Related(
            t(),
            vec![Article {
                photo: flag.then_some(4),
                title: "title",
                description: "",
                author: flag.then_some("a"),
                date: alt.then_some(1),
                url: "url",
                webpage_id: "9:1",
            }],
        ),
        17 => Post {
            avatar: flag.then_some(4),
            author: if alt { "user" } else { "" },
            date: 1,
            children: vec![p()],
            caption: c(),
        },
        18 => photo(0),
        19 => video(),
        20 => Collage(vec![photo(0), video(), Divider], c()),
        21 => Slideshow(vec![photo(4), video()], c()),
        22 if alt => Audio {
            picture: picture + 2,
            file: file(page),
            music: page & 16 != 0,
            title: if page & 16 != 0 { "song" } else { "" },
            performer: if page & 16 != 0 { "artist" } else { "" },
            caption: c(),
            document: false,
        },
        23 => Map {
            drawing: 2,
            latitude: [0., -0., f64::INFINITY, f64::NEG_INFINITY, f64::NAN][n % 5],
            longitude: (n % 87) as f64,
            size: SIZE,
            caption: c(),
        },
        24 => Embed {
            embed: 0,
            cover: flag.then_some(3),
            url: flag.then_some("url"),
            size: alt.then_some(SIZE),
            stretch: flag,
            blocked: page & 128 != 0,
            caption: c(),
        },
        25 => Table { table: 0, title: t(), cells: vec![u(), Default::default()] },
        26 => Cover(Box::new(if alt { p() } else { photo(0) })),
        27 => List { items: vec![], ordered: flag },
        28 => Quote { children: vec![p(), Text(Paragraph::Body, u())], caption: t(), collapsed: flag },
        29 => List {
            items: vec![item(
                "",
                None,
                ItemBody::Blocks(vec![List { items: vec![item("", None, ItemBody::Text(u()))], ordered: false }]),
            )],
            ordered: true,
        },
        30 => Details { title: t(), children: vec![Anchor("é"), Anchor("e\u{301}"), Author(u(), 1)], expanded: true },
        _ => Unsupported,
    }
}

fn file(page: usize) -> &'static str {
    if page & 32 == 0 { "2:2" } else { "-1:2" }
}

fn wire(v: &Value, out: &mut String) {
    match v {
        Value::Null => out.push('-'),
        Value::Bool(b) => out.push(if *b { 'T' } else { 'F' }),
        Value::Int(n) => write!(out, "{n}").unwrap(),
        Value::Double(d) => write!(out, "d{:x}", d.to_bits()).unwrap(),
        Value::String(s) => write!(out, "{}:{s}", s.len()).unwrap(),
        Value::List(items) => {
            out.push('[');
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push(',')
                }
                wire(item, out)
            }
            out.push(']');
        }
        Value::Record(r) => {
            let fields: BTreeMap<_, _> = r.0.iter().map(|(key, v)| (*key, v)).collect();
            assert_eq!(fields.len(), r.0.len());
            record(fields.into_iter().filter(|(key, _)| *key != "disclosure"), out)
        }
    }
}
fn record<'a>(fields: impl Iterator<Item = (&'a str, &'a Value<'a>)>, out: &mut String) {
    out.push('{');
    let swift_fields = fields.filter(|(key, _)| !matches!(*key, "listRTL" | "partStyles" | "inlineComplete"));
    for (i, (key, v)) in swift_fields.enumerate() {
        if i > 0 {
            out.push(',')
        }
        out.push_str(key);
        out.push('=');
        wire(v, out)
    }
    out.push('}');
}

fn s<'a>(value: impl Into<std::borrow::Cow<'a, str>>) -> Value<'a> {
    Value::String(value.into())
}

fn picture(value: Value<'static>, page: usize) -> Value<'static> {
    let Value::Int(number) = value else { panic!() };
    let caption = caption(number as usize / 3);
    let (text, credit) = (s(caption.text.plain()), s(caption.credit.plain()));
    Value::List(match number % 3 {
        0 => vec![s("1:1"), s("url"), s("9:1"), text, credit],
        1 => vec![s(file(page)), s(""), s(""), text, credit],
        _ => vec![s(file(page)), s(""), s(""), Value::Null, Value::Null],
    })
}

pub fn answer(seed: usize) -> String {
    let mut blocks = match seed {
        0 => vec![],
        1 => (0..1000).map(|i| make(i * 129, seed)).collect(),
        _ => vec![make(seed, seed), make(seed / 17 + 6, seed), make(seed / 347 + 8, seed)],
    };
    if seed == 2 {
        for _ in 0..40 {
            blocks = vec![Block::Details { title: Text::Empty, children: blocks, expanded: true }];
        }
    }
    let Value::Record(page) = document(&blocks).unwrap() else { panic!() };
    let mut page: BTreeMap<_, _> = page.0.into_iter().collect();
    let mut list = |key| {
        let Some(Value::List(items)) = page.remove(key) else { panic!() };
        items
    };
    let mut pairs = |key| {
        let pair = |item| match item {
            Value::List(pair) => match <[Value; 2]>::try_from(pair) {
                Ok([Value::String(key), Value::Int(number)]) => (key.into_owned(), number),
                _ => panic!(),
            },
            _ => panic!(),
        };
        list(key).into_iter().map(pair).collect::<BTreeMap<_, _>>()
    };
    let (audio, drawn, embeds) = (pairs("audio"), pairs("drawn"), pairs("embeds"));
    let tables = list("tables").into_iter().map(|item| match item {
        Value::List(table) => match <[Value; 3]>::try_from(table) {
            Ok([Value::String(id), Value::Int(0), Value::List(cells)]) => (id.into_owned(), Value::List(cells)),
            _ => panic!(),
        },
        _ => panic!(),
    });
    let tables: BTreeMap<_, _> = tables.collect();
    let gallery = list("gallery").into_iter().map(|item| match item {
        Value::Int(number) => picture(Value::Int(number), seed),
        _ => panic!(),
    });
    let gallery = Value::List(gallery.collect());
    page.insert("gallery", gallery);
    page.insert(
        "audio",
        Value::Record(Fields(audio.iter().map(|(key, index)| (&**key, Value::Int(*index))).collect())),
    );
    page.insert(
        "drawn",
        Value::Record(Fields(drawn.iter().map(|(key, role)| (&**key, s(ROLES[*role as usize]))).collect())),
    );
    page.insert("embeds", Value::List(embeds.keys().map(|key| s(&**key)).collect()));
    page.insert("tables", Value::Record(Fields(tables.iter().map(|(id, cells)| (&**id, cells.clone())).collect())));
    let mut out = String::new();
    record(page.iter().map(|(key, v)| (*key, v)), &mut out);
    out.replace('\r', "\\r").replace('\n', "\\n")
}
