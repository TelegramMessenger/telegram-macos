use std::collections::BTreeMap;
use std::fmt::Write;
use telegram_instant_page_source::*;

const WORDS: [&str; 11] =
    ["", "é", "e\u{301}", "سطر", "👩‍💻", "a\r\nb", "א", "a\u{200d}", "☕️", "www.site.org", "other.org"];
const SIZE: Size = (32., 18.);
const TOKENS: &[Token] = &[Token { offset: 0, length: 1, kind: "word" }];

fn rich(n: usize) -> Text<'static> {
    use Style::*;
    let styles = [Bold, Italic, Underline, Strike, Fixed, Marked, Spoiler, Script, Script];
    let s = WORDS[n % 11];
    let part = || {
        let t = vec![Part::Text(s)];
        match n / 11 % 13 {
            2 => {
                let labels: &[Option<&str>] = match s {
                    "www.site.org" => &[Some("site.org")],
                    "other.org" => &[Some("other.org")],
                    _ => &[],
                };
                Part::Link(
                    Link::Url { target: "https://site.org", webpage: Some("9:1"), site: Some("site.org"), labels },
                    t,
                )
            }
            3 => Part::Link(Link::Contact("mailto:mail"), t),
            4 => Part::Link(Link::Ton("ton"), t),
            5 => Part::Styled(Card, t),
            6 => Part::Anchor { name: s, empty: n.is_multiple_of(2), parts: t },
            7 => Part::Emoji(7, "🙂"),
            8 => Part::Formula(s),
            9 => Part::Button(t),
            10 => Part::Image(Some("x")),
            11 => Part::Link(Link::Target("target"), t),
            _ => Part::Styled(Script, t),
        }
    };
    let styled = || Part::Styled(styles[n / 143 % 9], vec![part()]);
    match n / 11 % 13 {
        0 => Text::Empty,
        1 => Text::Plain(s),
        _ => Text::Rich { plain: s, parts: vec![styled(), styled(), Part::Text(s)] },
    }
}

pub fn make(seed: usize) -> Block<'static> {
    use Block::*;
    let n = seed / 32;
    let flag = n & 1 != 0;
    let alt = n & 2 != 0;
    let t = || rich(n);
    let u = || rich(n / 7 + 31);
    let c = || Caption { text: t(), credit: u() };
    let p = || Text(Paragraph::Body, t());
    let photo = if flag { "1:1" } else { "missing" };
    let file = if alt { "2:2" } else { "missing" };
    let img = || Image { id: photo, caption: c(), url: Some("url"), webpage: Some("9:1") };
    let video = || Video { id: file, caption: c(), autoplay: flag };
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
        9 => Code { text: t(), language: ["", "RS", "other"][n % 3], tokens: (n % 3 == 1).then_some(TOKENS) },
        10 => Divider,
        11 => Anchor(WORDS[n % 11]),
        12 => List {
            items: vec![
                item(Some("1."), Some(flag), ItemBody::Text(t())),
                item(Some(""), None, ItemBody::Blocks(if alt { vec![p(), Divider] } else { vec![Anchor("n")] })),
                item(None, None, ItemBody::Unknown),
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
                photo: Some(photo),
                title: Some("title"),
                description: None,
                author: flag.then_some("a"),
                date: alt.then_some(1),
                url: "url",
                webpage_id: "9:1",
            }],
        ),
        17 => Post {
            avatar: Some(photo),
            author: if alt { "user" } else { "" },
            date: 1,
            children: vec![p()],
            caption: c(),
        },
        18 => img(),
        19 => video(),
        20 => Collage(vec![img(), video(), Divider], c()),
        21 => Slideshow(vec![img(), video()], c()),
        22 => Audio(file, c()),
        23 => Map {
            latitude: [0., -0., f64::INFINITY, f64::NEG_INFINITY, f64::NAN][n % 5],
            longitude: (n % 87) as f64,
            zoom: 4,
            size: SIZE,
            caption: c(),
        },
        24 => Embed {
            url: flag.then_some("url"),
            html: Some("html"),
            size: alt.then_some(SIZE),
            caption: c(),
            stretch: flag,
            scrolling: alt,
            cover: Some(photo),
        },
        25 => Table { title: t(), cells: vec![vec![Some(u()), None]], bordered: flag, striped: alt },
        26 => Cover(Box::new(if alt { p() } else { img() })),
        27 => List { items: vec![], ordered: flag },
        28 => Quote { children: vec![p(), Text(Paragraph::Body, u())], caption: t(), collapsed: flag },
        29 => List {
            items: vec![item(
                None,
                None,
                ItemBody::Blocks(vec![List { items: vec![item(None, None, ItemBody::Text(u()))], ordered: false }]),
            )],
            ordered: true,
        },
        30 => Details { title: t(), children: vec![Anchor("é"), Anchor("e\u{301}"), Author(u(), 1)], expanded: true },
        _ => Unsupported,
    }
}

pub fn media(seed: usize) -> BTreeMap<&'static str, Media<'static>> {
    BTreeMap::from([
        ("1:1", Media::Photo(Some(SIZE))),
        (
            "2:2",
            Media::File {
                namespace: if seed & 32 == 0 { 2 } else { -1 },
                id: 2,
                dimensions: (seed & 8 != 0).then_some(SIZE),
                music: (seed & 16 != 0).then_some(("song", "artist")),
            },
        ),
    ])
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
        Value::Record(r) => record(r.iter().map(|(key, v)| (*key, v)), out),
    }
}
fn record<'a>(fields: impl Iterator<Item = (&'a str, &'a Value)>, out: &mut String) {
    out.push('{');
    for (i, (key, v)) in fields.enumerate() {
        if i > 0 {
            out.push(',')
        }
        out.push_str(key);
        out.push('=');
        wire(v, out)
    }
    out.push('}');
}
fn fields(pairs: impl Iterator<Item = (String, Value)>) -> String {
    let pairs: BTreeMap<_, _> = pairs.collect();
    let mut out = String::new();
    record(pairs.iter().map(|(k, v)| (k.as_str(), v)), &mut out);
    out
}
fn serialized(v: Value) -> String {
    let mut out = String::new();
    wire(&v, &mut out);
    out
}
fn s(value: &str) -> Value {
    Value::String(value.to_owned())
}

pub fn answer(seed: usize) -> String {
    let mut blocks = match seed {
        0 => vec![],
        1 => (0..1000).map(|i| make(i * 129)).collect(),
        _ => vec![make(seed), make(seed / 17 + 6), make(seed / 347 + 8)],
    };
    if seed == 2 {
        for _ in 0..40 {
            blocks = vec![Block::Details { title: Text::Empty, children: blocks, expanded: true }];
        }
    }
    let media = media(seed);
    let page = document(&blocks, &media, seed & 4 != 0).unwrap();
    let anchors = fields(page.anchors.into_iter().map(|(key, (id, empty))| {
        (key, Value::Record(Fields::from([("block", s(&format!("block_{id}"))), ("empty", Value::Bool(empty))])))
    }));
    let audio = fields(page.audio.into_iter().map(|(k, i)| (k, Value::Int(i as i64))));
    let drawn = fields(page.drawn.into_iter().map(|(k, d)| {
        (
            k,
            s(match d {
                Drawing::Photo(_) => "photo",
                Drawing::Thumbnail(_) => "thumbnail",
                Drawing::Video(..) => "video",
                Drawing::Map(_) => "map",
                Drawing::Cover(_) => "cover",
            }),
        )
    }));
    let links = fields(page.links.into_iter().map(|(k, v)| (k, s(&v))));
    let list = |values| serialized(Value::List(values));
    let blocks = list(page.blocks);
    let embeds = list(page.embeds.into_keys().map(Value::String).collect());
    let gallery = list(
        page.gallery
            .iter()
            .map(|b| {
                let file = if seed & 32 == 0 { "2:2" } else { "-1:2" };
                match b {
                    Block::Image { id, url, webpage, caption } => Value::List(vec![
                        s(id),
                        s(url.unwrap_or_default()),
                        s(webpage.unwrap_or_default()),
                        s(caption.text.plain()),
                        s(caption.credit.plain()),
                    ]),
                    Block::Video { caption, .. } => {
                        Value::List(vec![s(file), s(""), s(""), s(caption.text.plain()), s(caption.credit.plain())])
                    }
                    Block::Audio(..) => Value::List(vec![s(file), s(""), s(""), Value::Null, Value::Null]),
                    _ => unreachable!(),
                }
            })
            .collect(),
    );
    let highlights =
        list(page.highlights.into_iter().map(|(code, language)| Value::List(vec![s(code), s(language)])).collect());
    let lists = list(page.lists);
    let misnamed = list(page.misnamed_links.into_iter().map(Value::String).collect());
    let partial = serialized(Value::Bool(page.partial));
    let mut keys: Vec<_> = page.tables.keys().map(|id| format!("block_{id}")).collect();
    keys.sort();
    let tables = list(keys.into_iter().map(Value::String).collect());
    format!("{{anchors={anchors},audio={audio},blocks={blocks},drawn={drawn},embeds={embeds},gallery={gallery},highlights={highlights},links={links},lists={lists},misnamed={misnamed},partial={partial},tables={tables}}}").replace('\r',"\\r").replace('\n',"\\n")
}
