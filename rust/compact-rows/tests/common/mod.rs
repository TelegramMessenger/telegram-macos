use telegram_compact_rows::*;

fn bits(v: f64) -> String {
    if v.is_nan() { "nan".into() } else { format!("{:x}", v.to_bits()) }
}

fn rect(r: Rect) -> String {
    [r.x, r.y, r.size.width, r.size.height].map(bits).join(",")
}

fn show(r: Option<Reveal>) -> String {
    r.map_or_else(|| "-".into(), |r| format!("{},{},{},{}", r.from, r.to, bits(r.duration), r.restart))
}

pub fn answer(line: &str) -> String {
    let mut words = line.split_whitespace();
    let n: usize = words.next().unwrap().parse().unwrap();
    let on = |bit: usize| n & (1 << bit) != 0;
    let a: [f64; 10] = std::array::from_fn(|_| f64::from_bits(u64::from_str_radix(words.next().unwrap(), 16).unwrap()));
    let size = Size { width: a[0], height: a[1] };
    let r = Rect { x: a[2], y: a[3], size };
    let body = Body::measured(size, n % 3, a[0], on(1), on(0));
    let topic = monoforum_inset(on(2), on(3), on(4), a[4], a[5]);
    let frames = RightFrames { date: Some(r), width: a[4], ..Default::default() }.offset(a[5], a[6]);
    let mut out = vec![
        body.last_line.map_or_else(|| "-".into(), |l| format!("{}{}", bits(l.width), l.single)),
        body.forces_line.to_string(),
        bits(topic),
        bits(inner_inset(a[3])),
        bits(list_left_inset(a[2], on(5))),
        bits(frames.size().height),
        rect(frames.date.unwrap()),
    ];
    let kind = match n % 5 {
        0 => CardKind::Contact { phone_width: on(7).then_some(a[7]) },
        1 => CardKind::Call { text_x: a[6], subtitle_width: a[7] },
        2 => CardKind::Todo { force_right_line: on(8) },
        3 => CardKind::Giveaway,
        _ => CardKind::Invoice { photo: on(7), bubble_inset: a[3] },
    };
    let block = if a[5].is_finite() { a[5] } else { 0.0 };
    let stamp = if a[4].is_finite() { a[4] } else { 0.0 };
    let m = kind.measure(size, stamp, block, a[2], a[3], on(9));
    let plan = Plan {
        height: Some(a[7]),
        bubble: Some(r),
        content: Some(r),
        stamp: (!(on(12) && on(13))).then_some(r),
        ..Default::default()
    };
    let card = plan.card(400.0, Some(block), Some(block), on(6), m.size);
    out.extend([
        bits(m.reply_fill),
        m.reactions_width.map_or_else(|| "-".into(), bits),
        m.below.to_string(),
        card.drawable.to_string(),
        bits(card.content_size.width),
        bits(card.row.height),
    ]);
    out.push(card.moved(500.0, Some(on(10)), a[6]).map_or_else(|| "-".into(), |c| rect(c.row.bubble)));
    let long = "abc".repeat(40);
    let texts = ["", "Hi😀!", "Hi😄!\r\n", "e\u{301}", "é", "👩‍💻", "مرحبا", &long];
    let mut tracks = Tracks::default();
    let equal = |a: &str, b: &str| a == b || matches!((a, b), ("é", "e\u{301}") | ("e\u{301}", "é"));
    tracks.begin(0, 1e6);
    tracks.update(0, texts[(n >> 3) % 8], -2.0, equal);
    if let Some(window) = tracks.update(0, texts[n % 8], a[8], equal) {
        let ranges =
            [Range { location: (n % 23) as i64 - 3, length: (n % 30) as i64 }, Range { location: 7, length: 100 }];
        out.push(show(window.reveal(a[9]).unwrap()));
        out.extend(window.blocks(&ranges, a[9]).unwrap().into_iter().map(show));
    } else {
        out.push("nil".into())
    }
    out.join(" ")
}
