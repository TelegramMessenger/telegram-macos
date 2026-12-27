use super::bytes::Bytes;
use super::random::Random;
use super::{json, links, text};

const FILE_NAMES: [&str; 12] =
    ["picture.png", "отчёт.pdf", "a", "", ".", "..", "a/b", "a\\b", "a:b", "a/\u{301}b", "a\0b", "/\u{200D}"];
const FONTS: [&str; 4] = ["Helvetica Neue", "", ".SFNS-Regular", "ヒラギノ"];
const IDENTIFIERS: [&str; 8] = ["job_company", "job_title", "birthday", "", "é", "e\u{301}", "phone-0", "\u{212B}"];

fn places(text: &str) -> Vec<(usize, char)> {
    let mut at = 0;
    let mut places = Vec::new();
    for character in text.chars() {
        places.push((at, character));
        at += character.len_utf16();
    }
    places
}

fn preview(bytes: &mut Bytes) {
    let [width, height] = [1, 1].map(|least| least + bytes.random.below(5));
    bytes.word(width);
    bytes.word(height);
    for side in [width, height] {
        bytes.number(side as f64 / 2.0);
    }
    let extra = usize::from(bytes.random.one_in(50));
    let pixels: Vec<_> = (0..width * height * 4 + extra).map(|_| bytes.random.below(256) as u8).collect();
    bytes.content(&pixels);
}

fn whole_preview(random: &mut Random) -> Vec<u8> {
    let mut bytes = Bytes::new(random, b"DOCIMG\0\x01");
    preview(&mut bytes);
    bytes.bytes
}

fn color(bytes: &mut Bytes) {
    for _ in 0..4 {
        let part = bytes.random.pick(&[0.0, 0.25, 0.5, 1.0]);
        bytes.number(part);
    }
}

fn run(bytes: &mut Bytes, stands_for_a_file: bool) {
    let mut flags = bytes.random.below(1 << 10) | bytes.random.below(2) << 12;
    let is_simple = bytes.random.one_in(2);
    flags &= if is_simple { 0x100E } else { 0x1FFF };
    if stands_for_a_file || bytes.random.one_in(80) {
        flags |= bytes.random.pick(&[0, 1024, 1024, 3072, 3072]);
    }
    if bytes.random.one_in(200) {
        flags |= bytes.random.pick(&[2048, 8192, 1 << 31]);
    }
    bytes.exact_word(flags);
    let has = |flag| flags & flag != 0;
    if has(1) {
        let font = if bytes.random.one_in(40) {
            "f".repeat(255 + bytes.random.below(3))
        } else {
            bytes.random.pick(&FONTS).into()
        };
        bytes.string(&font);
    }
    if has(2) {
        let size = bytes.random.pick(&[1.0, 12.0, 13.5, 512.0, 0.99, 512.5, 12.0, 14.0, 16.0]);
        bytes.number(size);
    }
    for _ in [16, 32].into_iter().filter(|&flag| has(flag)) {
        let line = bytes.random.pick(&[0, 1, 2, 9, 0xFFFF]);
        bytes.word(line);
    }
    for _ in [64, 128].into_iter().filter(|&flag| has(flag)) {
        color(bytes);
    }
    if has(256) {
        let link = links::link(bytes.random);
        bytes.string(&link);
    }
    if has(512) {
        let alignment = bytes.random.pick(&[0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 5]);
        bytes.word(alignment);
    }
    if has(1024) {
        let is_plain = !bytes.random.one_in(4);
        let name = if is_plain { FILE_NAMES[0] } else { bytes.random.pick(&FILE_NAMES) };
        bytes.string(name);
        let data = "data".repeat(bytes.random.below(4));
        bytes.content(data.as_bytes());
        if has(2048) {
            preview(bytes);
        }
    }
}

fn spans(random: &mut Random, places: &[(usize, char)], total: usize, are_joined: bool) -> Vec<(usize, usize, bool)> {
    let (mut spans, mut index) = (Vec::new(), 0);
    let most_gap = if are_joined || random.one_in(2) { 1 } else { 4 };
    while spans.len() < 24 && index < places.len() {
        index += random.below(most_gap);
        let is_a_file = places.get(index).is_some_and(|place| place.1 == '\u{FFFC}');
        let next = if is_a_file { index + 1 } else { index + 1 + random.below(6) };
        let place = |index: usize| places.get(index).map_or(total, |place| place.0);
        let (start, mut end) = (place(index), place(next));
        if random.one_in(150) {
            end = (end + random.below(3)).saturating_sub(1);
        }
        if start < total || random.one_in(100) {
            spans.push((start, end.saturating_sub(start), is_a_file));
        }
        index = next;
    }
    spans
}

pub fn attributed(random: &mut Random) -> Vec<u8> {
    let text = text(random, 12);
    let spans = spans(random, &places(&text), text.encode_utf16().count(), false);
    let mut bytes = Bytes::new(random, b"DOCTEXT\x03");
    bytes.string(&text);
    bytes.word(spans.len());
    for (start, length, is_a_file) in spans {
        bytes.word(start);
        bytes.word(length);
        run(&mut bytes, is_a_file);
    }
    bytes.bytes
}

pub fn inline(random: &mut Random) -> Vec<u8> {
    let text = if random.one_in(20) { text(random, 9) } else { text(random, 9).replace('\u{FFFC}', "") };
    let mut spans = spans(random, &places(&text), text.encode_utf16().count(), false);
    if random.one_in(4) {
        spans = spans.iter().flat_map(|&span| vec![span; 1 + random.below(3)]).collect();
    }
    let mut bytes = Bytes::new(random, b"DOCINLN\x01");
    let wants_page = bytes.random.below(2);
    bytes.word(wants_page);
    bytes.string(&text);
    bytes.word(spans.len());
    for (start, length, _) in spans {
        bytes.word(start);
        bytes.word(length);
        let kind = bytes.random.below(10);
        let is_unknown = bytes.random.one_in(200);
        bytes.exact_word(if is_unknown { kind + 10 } else { kind });
        match kind {
            7 => {
                let link =
                    if bytes.random.one_in(3) { links::link(bytes.random) } else { "https://example.org/".into() };
                bytes.string(&link);
            }
            9 => {
                let language =
                    bytes.random.pick(&["swift", "", "c++", "русский"]).repeat(bytes.random.pick(&[1, 1, 1, 60]));
                bytes.string(&language);
            }
            _ => {}
        }
    }
    bytes.bytes
}

pub fn markdown(random: &mut Random) -> Vec<u8> {
    let text = text(random, 9);
    let spans = spans(random, &places(&text), text.encode_utf16().count(), true);
    let mut bytes = Bytes::new(random, b"");
    bytes.string(&text);
    bytes.exact_word(spans.len());
    let seed = bytes.random.below(1 << 20) as u64;
    for (start, length, _) in spans {
        bytes.word(start);
        bytes.word(length);
        let inline = bytes.random.below(0x200);
        bytes.word(inline);
        let depth = bytes.random.pick(&[0, 1, 1, 2, 2, 3, 4]);
        bytes.exact_word(depth);
        for level in 0..depth {
            let identity = 1 + (depth - level) * 2 - bytes.random.below(2);
            let mut own = Random::new(seed + identity as u64 * 977);
            let kind = own.below(12);
            bytes.word(identity);
            bytes.word(kind);
            let value = if own.one_in(30) { 32 } else { 1 + own.below(6) };
            bytes.word(value);
            let hint = own.pick(&[None, None, Some("swift"), Some("é"), Some("")]);
            let is_written_apart = hint == Some("é") && bytes.random.one_in(2);
            bytes.optional(if is_written_apart { Some("e\u{301}") } else { hint });
            let columns: Vec<_> = (0..own.below(5)).map(|_| own.below(3) as u8).collect();
            bytes.content(&columns);
        }
        for _ in 0..3 {
            let link = if bytes.random.one_in(4) { Some(links::link(bytes.random)) } else { None };
            bytes.optional(link.as_deref());
        }
    }
    bytes.bytes
}

pub fn contact(random: &mut Random) -> Vec<u8> {
    let mut bytes = Bytes::new(random, b"DOCCARD\x01");
    for _ in 0..7 {
        let name =
            if bytes.random.one_in(80) { "ы".repeat(1022 + bytes.random.below(4)) } else { text(bytes.random, 3) };
        bytes.string(&name);
    }
    let has_birthday = bytes.random.one_in(2);
    bytes.word(has_birthday.into());
    if has_birthday {
        for most in [3, 10_002, 14, 33] {
            let part = if bytes.random.one_in(3) { 0 } else { 1 + bytes.random.below(most) };
            bytes.word(part);
        }
    }
    let count = if bytes.random.one_in(20) { 60 + bytes.random.below(6) } else { bytes.random.below(12) };
    bytes.word(count);
    for index in 0..count {
        let kind = if bytes.random.one_in(300) { 6 } else { bytes.random.below(6) };
        bytes.word(kind);
        let label = text(bytes.random, 2);
        let long_label = "l".repeat(127 + bytes.random.below(3));
        let has_label = bytes.random.one_in(2);
        let is_long = bytes.random.one_in(200);
        bytes.optional(has_label.then_some(if is_long { &long_label } else { &label }));
        let value =
            if bytes.random.one_in(200) { "я".repeat(2047 + bytes.random.below(3)) } else { text(bytes.random, 5) };
        bytes.string(&value);
        let odd = bytes.random.pick(&IDENTIFIERS);
        let identifier = if bytes.random.one_in(60) { odd.into() } else { format!("field-{index}") };
        bytes.string(&identifier);
    }
    bytes.bytes
}

fn page_with(random: &mut Random, width: usize, height: usize) -> Vec<u8> {
    let text = text(random, 6);
    let mut bytes = Bytes::new(random, b"DOCPDF\0\x02");
    let count = 1 + bytes.random.below(9);
    bytes.word(count);
    let fraction = if bytes.random.one_in(30) { 0.5 } else { 0.0 };
    for size in [595.0, 842.0, width as f64 + fraction, height as f64, 100.5, 0.25] {
        bytes.number(size);
    }
    bytes.string(&text);
    bytes.bytes
}

pub fn page(random: &mut Random) -> Vec<u8> {
    page_with(random, 1190, 1684)
}

pub fn raster(random: &mut Random) -> Vec<u8> {
    let width = random.pick(&[1, 640, 4096, 8192]);
    let height = random.pick(&[1, 480, 4096, 8192, 8191]);
    let page = page_with(random, width, height);
    let mut bytes = Bytes::new(random, b"DOCRAST\x01");
    bytes.word(page.len());
    let is_deep = bytes.random.one_in(3);
    let info = if is_deep { 0x1101 } else { bytes.random.pick(&[0x2002, 0x4001, 1]) };
    let bits = if is_deep { [16, 64] } else { [8, 32] };
    for value in [bits[0], bits[1], info] {
        bytes.word(value);
    }
    let color = if bytes.random.one_in(3) { u32::MAX as usize } else { bytes.random.below(8) };
    bytes.word(color);
    if color > 8 {
        bytes.raw(&[7; 32]);
    }
    bytes.raw(&page);
    bytes.bytes
}

pub fn natural(random: &mut Random) -> Vec<u8> {
    let [width, height] = [1, 1].map(|least| least + random.below(6));
    let page = page_with(random, width, height);
    let mut bytes = Bytes::new(random, b"");
    bytes.content(&page);
    bytes.raw(&vec![9; width * height * 4]);
    bytes.bytes
}

pub fn favicon(random: &mut Random) -> Vec<u8> {
    let mut bytes = Bytes::new(random, b"DOCINP\0\x01");
    for _ in 0..2 {
        let side = bytes.random.pick(&[0.0, 16.0, 32.0, 2048.0, 4096.0, 8192.0]);
        bytes.number(side);
    }
    let scale = bytes.random.pick(&[1.0, 1.0, 2.0, 2.0, 4.0]);
    bytes.number(scale);
    let allows_svg = bytes.random.below(2);
    bytes.word(allows_svg);
    let count = bytes.random.below(20);
    bytes.content(&vec![b'<'; count]);
    bytes.bytes
}

pub fn picture(random: &mut Random) -> Vec<u8> {
    whole_preview(random)
}

pub fn wallpaper(random: &mut Random) -> Vec<u8> {
    let pattern = if random.one_in(2) { whole_preview(random) } else { Vec::new() };
    let mut bytes = Bytes::new(random, b"DOCWALI\x02");
    for _ in 0..2 {
        let side = bytes.random.pick(&[1.0, 320.0, 640.5, 1366.0, 2048.0]);
        bytes.number(side);
    }
    let scale = bytes.random.pick(&[1.0, 1.0, 2.0, 2.0, 3.0]);
    bytes.number(scale);
    let render = bytes.random.below(2);
    bytes.word(render);
    let count = bytes.random.below(20);
    bytes.content(&vec![b'{'; count]);
    bytes.content(&pattern);
    bytes.bytes
}

fn metadata(random: &mut Random) -> Vec<u8> {
    let count = 1 + random.below(5);
    let values: [f64; 8] = std::array::from_fn(|_| random.share() * 100.0 + 1.0);
    let slots = (0..count).map(|index| {
        let members = ["x", "y", "w", "h"].map(|name| {
            let value = if random.one_in(2) { random.share() * 1000.0 } else { random.below(100) as f64 };
            let is_negative = random.one_in(if name < "w" { 50 } else { 3 });
            (name, json::number(random, if is_negative { -value } else { value }))
        });
        let pixel = json::object(random, &members);
        let index = json::number(random, index as f64);
        json::object(random, &[("i", index), ("pixel", pixel)])
    });
    let slots = slots.collect();
    let slots = json::array(random, slots);
    let neat_spot = random.below(count);
    let mut pair = |names: [&'static str; 2], values: &[f64]| {
        let members = [0, 1].map(|index| (names[index], json::number(random, values[index])));
        json::object(random, &members)
    };
    let (image_size, offset) = (pair(["w", "h"], &values), pair(["x", "y"], &values[2..]));
    let members = [
        ("version", json::number(random, 1.0)),
        ("imageSize", image_size),
        ("scale", json::number(random, values[4])),
        ("offset", offset),
        ("slots", slots),
        ("neatSpot", json::number(random, neat_spot as f64)),
    ];
    let text = json::object(random, &members);
    json::encoded(random, &text)
}

pub fn wallpaper_result(random: &mut Random) -> Vec<u8> {
    let picture = if random.one_in(3) { whole_preview(random) } else { Vec::new() };
    let metadata = if random.one_in(12) { Vec::new() } else { metadata(random) };
    let mut bytes = Bytes::new(random, b"DOCWALO\x01");
    bytes.content(&picture);
    bytes.content(&metadata);
    bytes.bytes
}

fn part(random: &mut Random) -> f64 {
    if random.one_in(6) { random.pick(&[0.0, 0.25, 0.5, 1.0, -0.0, 1.000_001, 0.999_999]) } else { random.share() }
}

fn rect(random: &mut Random) -> String {
    let (x, y) = (part(random), part(random));
    let (width, height) = (part(random) * (1.0 - x).abs(), part(random) * (1.0 - y).abs());
    let pairs = [[x, y], [width, height]].map(|pair| json::numbers(random, &pair));
    json::array(random, pairs.to_vec())
}

pub fn marks(random: &mut Random) -> Vec<u8> {
    let marks = (0..random.below(5)).map(|_| {
        let kind = random.pick(&["text", "text", "text", "face", "barcode", "qr", "faces", ""]);
        let mark = text(random, 4);
        let mut members = vec![("kind", json::string(random, kind)), ("text", json::string(random, &mark))];
        for name in ["topLeft", "topRight", "bottomLeft", "bottomRight"] {
            let point = [part(random), part(random)];
            members.push((name, json::numbers(random, &point)));
        }
        members.push(("boundingBox", rect(random)));
        json::object(random, &members)
    });
    let marks = marks.collect();
    let text = json::array(random, marks);
    json::encoded(random, &text)
}

pub fn subject(random: &mut Random) -> Vec<u8> {
    let sides = [0, 1].map(|_| random.pick(&[0.0, 1.0, 640.0, 640.0, 1024.0, 1024.0, 4096.0, 4097.0]));
    let sides = sides.map(|side| json::number(random, side));
    let rect = rect(random);
    let [width, height] = sides;
    let text = json::object(random, &[("width", width), ("height", height), ("rect", rect)]);
    json::encoded(random, &text)
}

pub fn request(random: &mut Random) -> Vec<u8> {
    let format = random.below(13);
    let mut bytes = Bytes::new(random, b"DOCIMPQ\x01");
    bytes.word(format);
    if format > 0 {
        let has_labels = if (9..=10).contains(&format) { bytes.random.one_in(2) } else { bytes.random.one_in(20) };
        bytes.word(has_labels.into());
        for _ in 0..if has_labels { 2 } else { 0 } {
            let is_long = bytes.random.one_in(60);
            let label = if is_long { "l".repeat(4095 + bytes.random.below(3)) } else { text(bytes.random, 2) };
            bytes.string(&label);
        }
    }
    let data = text(bytes.random, 4);
    bytes.string(&data);
    bytes.bytes
}

pub fn reply(random: &mut Random) -> Vec<u8> {
    match random.below(8) {
        0 => b"DOCIMPN\x01".to_vec(),
        1 | 2 => contact(random),
        3 | 4 => inline(random),
        _ => attributed(random),
    }
}

pub fn picture_to_crop(random: &mut Random) -> Vec<u8> {
    let [width, height] = [0, 0].map(|least| least + random.below(9) + usize::from(!random.one_in(40)));
    let row = width * 4 + random.pick(&[0, 0, 0, 1, 16]);
    let count = (row * height).saturating_sub(usize::from(random.one_in(30))) + random.pick(&[0, 0, 5]);
    let share = random.pick(&[2, 5, 20, 1000]);
    let mut bytes = Bytes::new(random, b"");
    for value in [width, height, row] {
        bytes.exact_word(value);
    }
    for index in 0..count {
        let is_seen = bytes.random.one_in(share);
        let alpha = if is_seen { 9 + bytes.random.below(247) } else { bytes.random.below(9) };
        let is_an_alpha = width > 0 && index % row % 4 == 3;
        let value = if is_an_alpha { alpha } else { bytes.random.below(256) };
        bytes.raw(&[value as u8]);
    }
    bytes.bytes
}

pub fn start_of_a_file(random: &mut Random) -> Vec<u8> {
    let blank = random.pick(&["", "\0", "\t", "\n", "\u{C}", "\r", " ", "\u{B}", "%", "a", "aaaa"]);
    let count = random.pick(&[0, 1, 2, 3, 4, 1020, 1021, 1024]);
    let mut bytes = blank.repeat(count).into_bytes();
    bytes.extend_from_slice(random.pick(&["%PDF-1.7", "%PDF", "%PD", "%pdf", "PK"]).as_bytes());
    bytes
}

pub fn layout(random: &mut Random) -> Vec<u8> {
    let width = random.pick(&[0, 1, 640, 4096, 8192, 8193]);
    let height = random.pick(&[0, 1, 480, 4096, 8192, 8193]);
    let pixel_bytes = random.pick(&[4, 4, 4, 8, 3]);
    let row = width * pixel_bytes + random.pick(&[0, 0, 64]);
    let allocation = (row * height + random.pick(&[0, 0, 4096])).min(i32::MAX as usize);
    let planes = usize::from(random.one_in(20));
    let mut values =
        vec![width, height, pixel_bytes, row, allocation, planes, 0x4247_5241, width, height, pixel_bytes, 0x4247_5241];
    if random.one_in(3) {
        let index = random.below(values.len());
        values[index] = random.pick(&[0, 1, 4, 8, 640, 8192, 1 << 28, i32::MAX as usize]);
    }
    let mut bytes = Bytes::new(random, b"");
    values.into_iter().for_each(|value| bytes.exact_word(value));
    bytes.bytes
}
