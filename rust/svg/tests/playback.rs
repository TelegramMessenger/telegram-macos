use telegram_svg::{
    Command, DEFAULT_MOST_WORK, Error, MOST_PREPARED_BYTES, MonochromeOptions, Playback, PreparedOptions, prepare,
    prepared_size, render_monochrome, render_prepared,
};

const HEADER: [u8; 8] = [1, 2, 0, 0, 3, 0, 0, 0];

fn part(start: &[u8], values: &[f32], end: &[u8]) -> Vec<u8> {
    let values = values.iter().flat_map(|value| value.to_le_bytes());
    start.iter().copied().chain(values).chain(end.iter().copied()).collect()
}

fn with_header(part: &[u8]) -> Vec<u8> {
    [&HEADER, part].concat()
}

#[test]
fn a_picture_has_a_size() {
    for count in 0..8 {
        assert!(Playback::new(&HEADER[..count]).is_none());
    }
    for index in [0, 4] {
        for sign in [0, 128] {
            let mut header = HEADER;
            header[index..index + 4].copy_from_slice(&[0, 0, 0, sign]);
            assert!(Playback::new(&header).is_none());
        }
    }
    let playback = Playback::new(&HEADER).expect("a header");
    assert_eq!((playback.width, playback.height, playback.is_at_end()), (513, 3, true));
    assert_eq!(prepared_size(&HEADER), Some((513, 3)));
}

#[test]
fn commands_are_read_whole_or_not_at_all() {
    let stroke = Command::StrokeStyle { opacity: 220, miter_limit: 4.0, width: 1.5, cap: 2, join: 1 };
    let commands = [
        (part(&[1, 128], &[], &[]), Command::FillStyle(128)),
        (part(&[2, 220], &[4.0, 1.5], &[2, 1]), stroke),
        (part(&[3], &[], &[]), Command::BeginPath),
        (part(&[4], &[-1.0, 2.0], &[]), Command::Move([-1.0, 2.0])),
        (part(&[5], &[3.0, -4.0], &[]), Command::Line([3.0, -4.0])),
        (part(&[6], &[1.0, 2.0, 3.0, 4.0, 5.0, 6.0], &[]), Command::Curve([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])),
        (part(&[7], &[], &[]), Command::Close),
        (part(&[8], &[], &[]), Command::EvenOddFill),
        (part(&[9], &[], &[]), Command::Fill),
        (part(&[10], &[], &[]), Command::Stroke),
    ];
    let all: Vec<u8> = commands.iter().flat_map(|(part, _)| part.clone()).collect();
    let all = with_header(&all);
    let mut playback = Playback::new(&all).expect("a header");
    for (part, expected) in &commands {
        for count in 0..part.len() {
            let cut = with_header(&part[..count]);
            let mut playback = Playback::new(&cut).expect("a header");
            assert_eq!(playback.next(), None);
            assert_eq!(playback.is_at_end(), count == 0);
        }
        assert_eq!(playback.next().as_ref(), Some(expected));
    }
    assert!(playback.is_at_end());
    assert_eq!(playback.next(), None);
    assert_eq!(prepared_size(&all), Some((513, 3)));
}

#[test]
fn damaged_commands_are_refused() {
    let mut parts = vec![vec![0], vec![11], vec![255]];
    parts.extend([[3, 0], [0, 3]].map(|ends| part(&[2, 0], &[1.0, 2.0], &ends)));
    for value in [f32::INFINITY, f32::NEG_INFINITY, f32::NAN] {
        parts.push(part(&[6], &[1.0, 2.0, 3.0, 4.0, 5.0, value], &[]));
        parts.push(part(&[2, 1], &[value, 2.0], &[0, 1]));
    }
    for part in parts {
        let data = with_header(&part);
        let mut playback = Playback::new(&data).expect("a header");
        assert_eq!(playback.next(), None);
        assert!(!playback.is_at_end());
        assert_eq!(playback.next(), None);
        assert_eq!(prepared_size(&data), None);
        assert_eq!(render_prepared(&data, &PreparedOptions { size: [4.0, 4.0], ..PreparedOptions::default() }), Err(Error::Refused));
    }
}

#[test]
fn far_places_can_be_played_but_are_not_accepted_from_a_helper() {
    let edge = part(&[4], &[-1_000_000.0, 1_000_000.0], &[]);
    assert!(prepared_size(&with_header(&edge)).is_some());
    for value in [1_000_000f32.next_up(), (-1_000_000f32).next_down(), f32::MAX] {
        let data = with_header(&[edge.clone(), part(&[5], &[value, 0.0], &[])].concat());
        let playback = Playback::new(&data).expect("a header");
        assert_eq!(playback.last(), Some(Command::Line([value, 0.0])));
        assert_eq!(prepared_size(&data), None);
        assert!(render_prepared(&data, &PreparedOptions { size: [4.0, 4.0], ..PreparedOptions::default() }).is_ok());
    }
}

#[test]
fn prepared_render_matches_monochrome_caps_joins_and_colors() {
    let mut seen = std::collections::HashSet::new();
    for cap in ["butt", "round", "square"] {
        for join in ["miter", "round", "bevel"] {
            let svg = format!(
                "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><path d=\"M30 80V30H80\" fill=\"none\" stroke=\"#000\" stroke-width=\"20\" stroke-linecap=\"{cap}\" stroke-linejoin=\"{join}\"/></svg>"
            );
            let mono = render_monochrome(
                svg.as_bytes(),
                &MonochromeOptions { size: [100.0, 100.0], ..MonochromeOptions::default() },
                &[],
            )
            .unwrap();
            let prepared = prepare(svg.as_bytes(), None).unwrap();
            let rendered = render_prepared(
                &prepared,
                &PreparedOptions { size: [100.0, 100.0], ..PreparedOptions::default() },
            )
            .unwrap();
            let mono_alpha: Vec<u8> = mono.pixels.chunks_exact(4).map(|p| p[3]).collect();
            let prep_alpha: Vec<u8> = rendered.pixels.chunks_exact(4).map(|p| p[3]).collect();
            assert_eq!(prep_alpha, mono_alpha, "{cap} {join}");
            assert!(seen.insert(prep_alpha), "{cap} {join}");
        }
    }

    let svg = b"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><rect width=\"50\" height=\"100\" opacity=\"0.5\"/></svg>";
    let prepared = prepare(svg, None).unwrap();
    let plain = render_prepared(&prepared, &PreparedOptions { size: [4.0, 4.0], ..PreparedOptions::default() }).unwrap();
    assert_eq!(&plain.pixels[0..4], &[127, 127, 127, 127]);
    assert_eq!(&plain.pixels[12..16], &[0, 0, 0, 0]);

    let blue = render_prepared(
        &prepared,
        &PreparedOptions { size: [4.0, 4.0], background: Some([0.0, 0.0, 1.0, 1.0]), ..PreparedOptions::default() },
    )
    .unwrap();
    assert_eq!(&blue.pixels[0..4], &[255, 127, 127, 255]);
    assert_eq!(&blue.pixels[12..16], &[255, 0, 0, 255]);

    let bar = prepare(
        b"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><rect width=\"100\" height=\"25\"/></svg>",
        None,
    )
    .unwrap();
    let drawn_bounds = |image: &telegram_svg::MonochromeImage| {
        let mut left = usize::MAX;
        let mut right = 0;
        let mut top = usize::MAX;
        let mut bottom = 0;
        for y in 0..image.height {
            for x in 0..image.width {
                if image.pixels[(y * image.width + x) * 4 + 3] > 127 {
                    left = left.min(x);
                    right = right.max(x);
                    top = top.min(y);
                    bottom = bottom.max(y);
                }
            }
        }
        (left != usize::MAX).then(|| [left, top, right - left + 1, bottom - top + 1])
    };
    let flipped = render_prepared(&bar, &PreparedOptions { size: [100.0, 100.0], ..PreparedOptions::default() }).unwrap();
    assert_eq!(drawn_bounds(&flipped), Some([0, 75, 100, 25]));
    let doubled = render_prepared(&bar, &PreparedOptions { size: [0.0, 0.0], scale: 2.0, ..PreparedOptions::default() }).unwrap();
    assert_eq!((doubled.width, doubled.height), (200, 200));
    assert_eq!(drawn_bounds(&doubled), Some([0, 150, 200, 50]));
}

#[test]
fn prepared_render_enforces_exact_dimension_work_and_size_limits() {
    let tiny_header = [1u8, 0, 0, 0, 1, 0, 0, 0];
    assert!(render_prepared(&tiny_header, &PreparedOptions { size: [16384.0, 1.0], ..PreparedOptions::default() }).is_ok());
    assert_eq!(
        render_prepared(&tiny_header, &PreparedOptions { size: [16385.0, 1.0], ..PreparedOptions::default() }),
        Err(Error::Refused)
    );
    assert!(render_prepared(&tiny_header, &PreparedOptions { size: [1.0, 16384.0], ..PreparedOptions::default() }).is_ok());
    assert_eq!(
        render_prepared(&tiny_header, &PreparedOptions { size: [1.0, 16385.0], ..PreparedOptions::default() }),
        Err(Error::Refused)
    );
    assert!(render_prepared(&tiny_header, &PreparedOptions { size: [4096.0, 4096.0], ..PreparedOptions::default() }).is_ok());
    assert_eq!(
        render_prepared(&tiny_header, &PreparedOptions { size: [4096.0, 4097.0], ..PreparedOptions::default() }),
        Err(Error::Refused)
    );
    for scale in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert_eq!(
            render_prepared(&tiny_header, &PreparedOptions { size: [4.0, 4.0], scale, ..PreparedOptions::default() }),
            Err(Error::Refused)
        );
    }

    let mut noop_flood = tiny_header.to_vec();
    noop_flood.resize(8 + 200, 3);
    let ok = render_prepared(&noop_flood, &PreparedOptions { size: [4.0, 4.0], most_work: 200, ..PreparedOptions::default() }).unwrap();
    assert_eq!(ok.work, 200);
    assert_eq!(
        render_prepared(&noop_flood, &PreparedOptions { size: [4.0, 4.0], most_work: 199, ..PreparedOptions::default() }),
        Err(Error::Refused)
    );

    let mut huge_input = vec![3u8; MOST_PREPARED_BYTES + 1];
    huge_input[..8].copy_from_slice(&tiny_header);
    assert_eq!(
        render_prepared(&huge_input, &PreparedOptions { size: [4.0, 4.0], most_work: DEFAULT_MOST_WORK, ..PreparedOptions::default() }),
        Err(Error::Refused)
    );
}
