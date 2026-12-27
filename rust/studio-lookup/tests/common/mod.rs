use telegram_studio_lookup::*;

pub fn entries(names: &[String]) -> Vec<Entry<'_>> {
    names
        .iter()
        .enumerate()
        .map(|(i, id)| {
            let bucket = match i % 24 {
                0..=2 => Bucket::Unavailable,
                3..=10 => Bucket::Data,
                11 => Bucket::Image,
                12..=16 => Bucket::Point,
                17..=18 => Bucket::Starter,
                _ => Bucket::Other,
            };
            let ids = Ids { peer: i % 2 == 0, message: i % 3 == 0 };
            Entry {
                id,
                kind: "read",
                bucket,
                normal: "",
                strong: "",
                choices: &[],
                weak: &[],
                card: &[("name", Field::Text("demo"))],
                live: false,
                needs: ids,
                provides: ids,
                covers: match i % 3 {
                    0 => &[&["chat"]],
                    1 => &[&["chat", "post"]],
                    _ => &[&[], &["post"]],
                },
                sample: (i % 4 == 0).then_some(Sample::Record(&[("peer", Sample::String("peer:42"))])),
            }
        })
        .collect()
}

pub fn lookup<'a>(entries: &'a [Entry<'a>]) -> Lookup<'a> {
    Lookup::new(Catalog { entries, known: &[("Peer", &["peer"])], topics: &["api"], images: "image", read: "read" })
        .unwrap()
}

pub fn terms(n: usize) -> [Term<'static>; 3] {
    [
        Term { text: "chat", phrase: n.is_multiple_of(2) },
        Term { text: "post", phrase: n.is_multiple_of(3) },
        Term { text: "recent", phrase: false },
    ]
}

pub fn hits<'a>(names: &'a [String], parts: &'a [[f64; 3]], n: usize) -> Vec<Hit<'a>> {
    parts
        .iter()
        .enumerate()
        .map(|(i, p)| {
            let key = (i * 7 + n) % names.len();
            Hit {
                id: &names[key],
                parts: p,
                score: ((n * 17 + i * 31 + i * i) % 103) as f64,
                title: "doc",
                text: "e\u{301}👩‍💻",
                excerpt: "RTL שלום",
            }
        })
        .collect()
}

pub fn parts(n: usize, len: usize) -> Vec<[f64; 3]> {
    (0..len).map(|i| [((i + n) % 19) as f64, ((i * 5 + n) % 23) as f64, ((i * n) % 29) as f64]).collect()
}

pub fn answer(names: &[String], index: &Lookup<'_>, n: usize) -> String {
    let p = parts(n, n % 32);
    let list = hits(names, &p, n);
    let long;
    let query = if n == 1 {
        long = "👩‍💻".repeat(65536);
        &long
    } else {
        "שלום e\u{301}\r\n"
    };
    let r = index.reply(query, &terms(n), &list, |_| 5770 + n % 33).unwrap();
    let ids = r.matches.iter().map(|m| m.entry.id).collect::<Vec<_>>().join(",");
    let docs = r.docs.iter().map(|d| d.id).collect::<Vec<_>>().join(",");
    format!(
        "{}|{}|{}|{}|{}|{}",
        ids,
        docs,
        r.docs.first().and_then(|d| d.text).is_some(),
        r.images.is_some(),
        r.records.first().map_or("", |p| p.1.as_str()),
        r.none.as_ref().map_or(0, String::len)
    )
}
