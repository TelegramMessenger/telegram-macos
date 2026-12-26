#![forbid(unsafe_code)]

use telegram_qr_reader::{Correction, QrCode, QrMessage, QrVersion, codes_in_rgba};

struct Rng {
    state: u64,
}

impl Rng {
    fn next(&mut self) -> u64 {
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        self.state
    }
    fn bound(&mut self, limit: usize) -> usize {
        ((self.next() >> 33) as usize) % limit
    }
    fn u8(&mut self) -> u8 {
        (self.next() >> 16) as u8
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn f64_hex(v: f64) -> String {
    format!("{:016x}", v.to_bits())
}

fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn format_codes(codes: &[QrCode]) -> String {
    if codes.is_empty() {
        return "none".into();
    }
    codes
        .iter()
        .map(|c| {
            format!(
                "{}:{}:{},{},{},{},{},{},{},{}",
                hex(c.text.as_bytes()),
                hex(&c.bytes),
                f64_hex(c.top_left.x),
                f64_hex(c.top_left.y),
                f64_hex(c.top_right.x),
                f64_hex(c.top_right.y),
                f64_hex(c.bottom_left.x),
                f64_hex(c.bottom_left.y),
                f64_hex(c.bottom_right.x),
                f64_hex(c.bottom_right.y),
            )
        })
        .collect::<Vec<_>>()
        .join("|")
}

fn format_message_compact(m: Option<QrMessage>) -> String {
    match m {
        None => "nil".into(),
        Some(m) => format!("ok:{}:{:016x}:{:016x}", m.bytes.len(), fnv(m.text.as_bytes()), fnv(&m.bytes)),
    }
}

enum Part<'a> {
    Digits(&'a str),
    Letters(&'a str),
    Bytes(&'a [u8]),
    Characters(&'a [u32]),
    Bits(u32, usize),
}

const LETTERS: &[u8; 45] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

fn checked_bch(value: usize, generator: usize, length: usize) -> usize {
    let mut rest = value;
    for _ in 0..length {
        rest = (rest << 1) ^ ((rest >> (length - 1)) * generator);
    }
    (value << length) | rest
}

fn encode_content(parts: &[Part<'_>], version: usize) -> Vec<bool> {
    let lengths = if version < 10 {
        [10, 9, 8, 8]
    } else if version < 27 {
        [12, 11, 16, 10]
    } else {
        [14, 13, 16, 12]
    };
    let mut bits = Vec::new();
    let put = |bits: &mut Vec<bool>, value: u32, count: usize| {
        for shift in (0..count).rev() {
            bits.push(((value >> shift) & 1) == 1);
        }
    };
    let put_group = |bits: &mut Vec<bool>, values: &[u32], kind: usize, base: u32, widths: &[usize]| {
        put(bits, 1 << kind, 4);
        put(bits, values.len() as u32, lengths[kind]);
        for chunk in values.chunks(widths.len()) {
            let v = chunk.iter().fold(0u32, |acc, &x| acc * base + x);
            put(bits, v, widths[chunk.len() - 1]);
        }
    };
    for part in parts {
        match *part {
            Part::Digits(s) => {
                let vals: Vec<u32> = s.bytes().map(|b| u32::from(b - b'0')).collect();
                put_group(&mut bits, &vals, 0, 10, &[4, 7, 10]);
            }
            Part::Letters(s) => {
                let vals: Vec<u32> =
                    s.bytes().filter_map(|b| LETTERS.iter().position(|&c| c == b).map(|i| i as u32)).collect();
                put_group(&mut bits, &vals, 1, 45, &[6, 11]);
            }
            Part::Bytes(bs) => {
                let vals: Vec<u32> = bs.iter().map(|&b| u32::from(b)).collect();
                put_group(&mut bits, &vals, 2, 0, &[8]);
            }
            Part::Characters(cs) => {
                put_group(&mut bits, cs, 3, 0, &[13]);
            }
            Part::Bits(v, c) => put(&mut bits, v, c),
        }
    }
    bits
}

fn codewords_plain(content: &[bool], count: usize) -> Vec<u8> {
    let mut bits = content.to_vec();
    let term = (count * 8 - content.len()).min(4);
    bits.resize(bits.len() + term, false);
    let pad = (8 - bits.len() % 8) % 8;
    bits.resize(bits.len() + pad, false);
    let mut data: Vec<u8> = bits.chunks_exact(8).map(|c| c.iter().fold(0u8, |a, &b| (a << 1) | u8::from(b))).collect();
    let rem = count - data.len();
    for i in 0..rem {
        data.push(if i % 2 == 0 { 0xEC } else { 0x11 });
    }
    data
}

fn codewords_interleaved(content: &[bool], count: usize, blocks: (usize, usize)) -> Vec<u8> {
    let plain = codewords_plain(content, count - blocks.0 * blocks.1);
    let mut rest = &plain[..];
    let mut data_blocks = Vec::with_capacity(blocks.0);
    for index in 0..blocks.0 {
        let take = (count + index) / blocks.0 - blocks.1;
        data_blocks.push(rest[..take].to_vec());
        rest = &rest[take..];
    }
    let div = Correction::divisor(blocks.1).unwrap();
    let check_blocks: Vec<Vec<u8>> = data_blocks.iter().map(|b| Correction::remainder(b, &div)).collect();
    let mut result = Vec::with_capacity(count);
    for parts in [&data_blocks, &check_blocks] {
        let max_len = parts.iter().map(|p| p.len()).max().unwrap_or(0);
        for index in 0..max_len {
            for p in parts {
                if index < p.len() {
                    result.push(p[index]);
                }
            }
        }
    }
    result
}

fn draw_qr(parts: &[Part<'_>], version: &QrVersion, level: usize, mask: usize) -> Vec<bool> {
    let size = version.size();
    let last = version.centers().last().copied().unwrap_or(0);
    let mut modules = vec![false; size * size];
    let mut is_fixed = vec![false; size * size];
    let mut put = |x: isize, y: isize, is_dark: bool| {
        if x >= 0 && y >= 0 && (x as usize) < size && (y as usize) < size {
            modules[y as usize * size + x as usize] = is_dark;
            is_fixed[y as usize * size + x as usize] = true;
        }
    };
    for place in 0..size as isize {
        put(6, place, place % 2 == 0);
        put(place, 6, place % 2 == 0);
    }
    {
        let mut square = |x: isize, y: isize, rings: &[bool]| {
            let r = rings.len() as isize;
            for row in 1 - r..r {
                for col in 1 - r..r {
                    put(x + col, y + row, rings[row.abs().max(col.abs()) as usize]);
                }
            }
        };
        for (x, y) in [(3, 3), (size as isize - 4, 3), (3, size as isize - 4)] {
            square(x, y, &[true, true, false, true, false]);
        }
        for &y in version.centers() {
            for &x in version.centers() {
                if ![(6, 6), (6, last), (last, 6)].contains(&(x, y)) {
                    square(x as isize, y as isize, &[true, false, true]);
                }
            }
        }
    }
    let format = checked_bch((level << 3) | mask, 0x537, 10) ^ 0x5412;
    let number = checked_bch(version.number(), 0x1F25, 12);
    for place in 0..15 {
        let bit = ((format >> place) & 1) == 1;
        if place < 8 {
            put(8, if place < 6 { place } else { place + 1 } as isize, bit);
            put((size - 1 - place) as isize, 8, bit);
        } else {
            put(if place == 8 { 7 } else { 14 - place } as isize, 8, bit);
            put(8, (size - 15 + place) as isize, bit);
        }
    }
    put(8, (size - 8) as isize, true);
    if version.number() >= 7 {
        for place in 0..18 {
            let bit = ((number >> place) & 1) == 1;
            put((place / 3) as isize, (size - 11 + place % 3) as isize, bit);
            put((size - 11 + place % 3) as isize, (place / 3) as isize, bit);
        }
    }
    let free_bytes = is_fixed.iter().filter(|&&f| !f).count() / 8;
    let codewords =
        codewords_interleaved(&encode_content(parts, version.number()), free_bytes, version.blocks(level).unwrap());
    let mut place = 0usize;
    let mut pair = size - 1;
    while pair > 0 {
        let right = if pair > 6 { pair } else { pair - 1 };
        for step in 0..size {
            let y = if (right + 1) % 4 < 2 { size - 1 - step } else { step };
            for x in [right, right - 1] {
                if !is_fixed[y * size + x] {
                    let is_set = place / 8 < codewords.len() && ((codewords[place / 8] >> (7 - place % 8)) & 1) == 1;
                    modules[y * size + x] = is_set != QrVersion::is_masked(x, y, mask);
                    place += 1;
                }
            }
        }
        if pair < 2 {
            break;
        }
        pair -= 2;
    }
    modules
}

fn make_random_or_damaged(seed: usize, base_codes: &[Vec<bool>], base_sizes: &[usize]) -> (usize, usize, Vec<u8>) {
    let mut rng = Rng { state: (seed as u64).wrapping_add(1).wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1 };
    let kind = seed % 10;
    if kind == 0 {
        let dims = [(1, 1), (20, 40), (40, 20), (21, 21), (25, 25), (32, 32), (48, 36)];
        let (w, h) = dims[rng.bound(dims.len())];
        let fill = rng.u8();
        return (w, h, vec![fill; w * h * 4]);
    }
    if kind == 1 || kind == 2 {
        let w = 21 + rng.bound(44);
        let h = 21 + rng.bound(44);
        let mut rgba = vec![255u8; w * h * 4];
        for i in 0..w * h {
            let v = rng.u8();
            rgba[i * 4] = v;
            rgba[i * 4 + 1] = v;
            rgba[i * 4 + 2] = v;
        }
        return (w, h, rgba);
    }
    if kind == 3 || kind == 4 {
        let w = 28 + rng.bound(48);
        let h = 28 + rng.bound(48);
        let block = 1 + rng.bound(6);
        let invert = rng.bound(2) == 0;
        let mut rgba = vec![255u8; w * h * 4];
        for y in 0..h {
            for x in 0..w {
                let dark = ((x / block) + (y / block)) % 2 == 0;
                let v = if dark != invert { 20 } else { 235 };
                let at = (y * w + x) * 4;
                rgba[at] = v;
                rgba[at + 1] = v;
                rgba[at + 2] = v;
            }
        }
        return (w, h, rgba);
    }
    let idx = rng.bound(base_codes.len());
    let size = base_sizes[idx];
    let mut mods = base_codes[idx].clone();
    let damage_mode = rng.bound(6);
    if damage_mode == 1 {
        let flips = 1 + rng.bound(size * 2);
        for _ in 0..flips {
            let p = rng.bound(mods.len());
            mods[p] = !mods[p];
        }
    } else if damage_mode == 2 {
        let box_s = 1 + rng.bound((size / 2).max(1));
        let sx = rng.bound((size + 1 - box_s).max(1));
        let sy = rng.bound((size + 1 - box_s).max(1));
        let fill = rng.bound(2) == 0;
        for dy in 0..box_s {
            for dx in 0..box_s {
                mods[(sy + dy) * size + sx + dx] = fill;
            }
        }
    } else if damage_mode == 3 {
        let flips = 1 + rng.bound(6);
        for _ in 0..flips {
            let p = rng.bound(15);
            let x = if p < 8 {
                8
            } else if p == 8 {
                7
            } else {
                14 - p
            };
            let y = if p < 8 { if p < 6 { p } else { p + 1 } } else { 8 };
            mods[y * size + x] = !mods[y * size + x];
        }
    } else if damage_mode == 4 {
        let box_s = 2 + rng.bound(5);
        for dy in 0..box_s {
            for dx in 0..box_s {
                mods[dy * size + dx] = false;
            }
        }
    }
    let rot = rng.bound(4);
    let mirror = rng.bound(2) == 0;
    let scale = 1 + rng.bound(3);
    let margin = rng.bound(5);
    let w = size * scale + margin * 2;
    let h = w;
    let inverted = rng.bound(4) == 0;
    let dark = if inverted { (180 + rng.bound(76)) as i32 } else { rng.bound(80) as i32 };
    let light = if inverted { rng.bound(80) as i32 } else { (180 + rng.bound(76)) as i32 };
    let noise = if rng.bound(3) == 0 { rng.bound(90) as i32 } else { 0 };
    let transparent = rng.bound(8) == 0;
    let mut rgba = vec![255u8; w * h * 4];
    for y in 0..h {
        for x in 0..w {
            let mut is_dark = false;
            if x >= margin && x < margin + size * scale && y >= margin && y < margin + size * scale {
                let mut mx = (x - margin) / scale;
                let mut my = (y - margin) / scale;
                if mirror {
                    mx = size - 1 - mx;
                }
                match rot {
                    1 => {
                        let t = mx;
                        mx = my;
                        my = size - 1 - t;
                    }
                    2 => {
                        mx = size - 1 - mx;
                        my = size - 1 - my;
                    }
                    3 => {
                        let t = mx;
                        mx = size - 1 - my;
                        my = t;
                    }
                    _ => {}
                }
                is_dark = mods[my * size + mx];
            }
            let mut v = if is_dark { dark } else { light };
            if noise > 0 {
                let d = rng.bound((2 * noise + 1) as usize) as i32 - noise;
                v = (v + d).clamp(0, 255);
            }
            let at = (y * w + x) * 4;
            if transparent {
                rgba[at] = 0;
                rgba[at + 1] = 0;
                rgba[at + 2] = 0;
                rgba[at + 3] = (255 - v) as u8;
            } else {
                let u = v as u8;
                rgba[at] = u;
                rgba[at + 1] = u;
                rgba[at + 2] = u;
                rgba[at + 3] = 255;
            }
        }
    }
    (w, h, rgba)
}

#[test]
fn every_qr_case_matches_the_recorded_answers_of_swift() {
    let expected: Vec<&str> = include_str!("swift.txt").lines().collect();
    let mut actual: Vec<String> = Vec::with_capacity(expected.len());

    for number in 1..=40 {
        let version = QrVersion::new(number).unwrap();
        for level in 0..4 {
            let blocks = version.blocks(level).unwrap();
            let across = version.centers().len();
            let free = (16 * number + 128) * number + 64
                - if number == 1 { 0 } else { (25 * across - 10) * across - 55 }
                - if number < 7 { 0 } else { 36 };
            let count = ((free / 8 - blocks.0 * blocks.1 - if number < 10 { 2 } else { 3 }) / 4).max(1);
            let payload: Vec<u8> = (0..count).map(|i| (i * 7 + number + level * 13) as u8).collect();
            for mask in 0..8 {
                let modules = draw_qr(&[Part::Bytes(&payload)], &version, level, mask);
                actual
                    .push(format!("vlm_{number}_{level}_{mask} {}", format_message_compact(version.message(&modules))));
            }
        }
    }

    let utf8_mixed = "Hello Щ€😀 café".as_bytes();
    let utf8_short = "Щ€😀".as_bytes();
    let mode_cases: [(&str, &[Part<'_>], usize); 22] = [
        ("digits", &[Part::Digits("01234567890123456789")], 1),
        ("letters", &[Part::Letters("HELLO WORLD $%*+-./:123")], 2),
        ("bytes_utf8", &[Part::Bytes(utf8_mixed)], 3),
        ("kanji", &[Part::Characters(&[0x0D9F, 0x1AAA, 0x0000, 0x0100])], 2),
        (
            "mixed_v9",
            &[
                Part::Digits("31415926535"),
                Part::Letters("LOOM: $%*+-./9"),
                Part::Characters(&[0x0D9F, 0x1AAA]),
                Part::Bits(0x71A, 12),
                Part::Bytes(utf8_short),
            ],
            9,
        ),
        (
            "mixed_v10",
            &[
                Part::Digits("31415926535"),
                Part::Letters("LOOM: $%*+-./9"),
                Part::Characters(&[0x0D9F, 0x1AAA]),
                Part::Bits(0x71A, 12),
                Part::Bytes(utf8_short),
            ],
            10,
        ),
        (
            "mixed_v27",
            &[
                Part::Digits("31415926535"),
                Part::Letters("LOOM: $%*+-./9"),
                Part::Characters(&[0x0D9F, 0x1AAA]),
                Part::Bits(0x71A, 12),
                Part::Bytes(utf8_short),
            ],
            27,
        ),
        ("bom_only", &[Part::Bytes(&[0xEF, 0xBB, 0xBF])], 1),
        ("bom_text", &[Part::Bytes(&[0xEF, 0xBB, 0xBF, 0x41, 0x42])], 1),
        ("bom_double", &[Part::Bytes(&[0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF])], 1),
        ("eci_latin1", &[Part::Bits(0x703, 12), Part::Bytes(&[0x63, 0x61, 0x66, 0xE9])], 2),
        ("eci_latin2", &[Part::Bits(0x704, 12), Part::Bytes(&[0xA1, 0xB1, 0xC6, 0xE6])], 2),
        ("eci_sjis", &[Part::Bits(0x714, 12), Part::Bytes(&[0x81, 0x7F, 0x93, 0x5F, 0xB1, 0x5C, 0x7E])], 2),
        ("eci_cp1250_ok", &[Part::Bits(0x715, 12), Part::Bytes(&[0x80, 0xB9, 0x9C])], 2),
        ("eci_cp1250_bad", &[Part::Bits(0x715, 12), Part::Bytes(&[0x81])], 2),
        ("eci_cp1251_ok", &[Part::Bits(0x716, 12), Part::Bytes(&[0xCF, 0xF0, 0xA8])], 2),
        ("eci_cp1251_bad", &[Part::Bits(0x716, 12), Part::Bytes(&[0x98])], 2),
        ("eci_cp1252_ok", &[Part::Bits(0x717, 12), Part::Bytes(&[0x80, 0x99, 0xE9])], 2),
        ("eci_cp1252_bad", &[Part::Bits(0x717, 12), Part::Bytes(&[0x8D])], 2),
        ("eci_ascii_bad", &[Part::Bits(0x71B, 12), Part::Bytes(&[0x80])], 2),
        ("fnc1", &[Part::Bits(5, 4), Part::Letters("10%%5%"), Part::Bytes(&[0x25])], 2),
        ("bad_mode", &[Part::Bits(13, 4)], 1),
    ];
    for (name, parts, v) in mode_cases {
        let data = codewords_plain(&encode_content(parts, v), 40);
        actual.push(format!("msg_{name} {}", format_message_compact(QrMessage::decode(&data, v))));
    }

    let mut msg_rng = Rng { state: 0xABCD_EF01_2345_6789 };
    let vs = [1usize, 9, 10, 26, 27, 40];
    for i in 0..2000 {
        let len = msg_rng.bound(40);
        let v = vs[msg_rng.bound(6)];
        let bytes: Vec<u8> = (0..len).map(|_| msg_rng.u8()).collect();
        actual.push(format!("rmsg_{i} {}", format_message_compact(QrMessage::decode(&bytes, v))));
    }

    let rs_data: [u8; 16] =
        [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11];
    for check_len in [7usize, 10, 13, 17, 22, 30] {
        let max_err = check_len / 2 - usize::from(check_len <= 10);
        let mut damaged = rs_data.to_vec();
        damaged.extend_from_slice(&Correction::remainder(&rs_data, &Correction::divisor(check_len).unwrap()));
        for err in 0..=max_err + 3 {
            let res = Correction::corrected(&damaged, check_len, max_err);
            actual.push(format!("rs_{check_len}_{err} {}", res.map(|v| hex(&v)).unwrap_or_else(|| "nil".into())));
            if err < damaged.len() {
                let p = (err * 7 + 3) % damaged.len();
                damaged[p] ^= (0x31 + err * 17) as u8;
            }
        }
    }

    let mut base_codes: Vec<Vec<bool>> = Vec::new();
    let mut base_sizes: Vec<usize> = Vec::new();
    for v in [1usize, 2, 3, 4, 5, 7, 10] {
        let ver = QrVersion::new(v).unwrap();
        for lvl in 0..4 {
            let text = format!("v{v}-{lvl}");
            let mods = draw_qr(&[Part::Bytes(text.as_bytes())], &ver, lvl, (v + lvl) % 8);
            base_codes.push(mods);
            base_sizes.push(ver.size());
        }
    }
    let threads = 4usize;
    let total = 1500usize;
    let chunk_size = total.div_ceil(threads);
    let mut chunks: Vec<Vec<String>> = vec![Vec::new(); threads];
    std::thread::scope(|scope| {
        for (ti, slot) in chunks.iter_mut().enumerate() {
            let start = ti * chunk_size;
            let end = total.min(start + chunk_size);
            let bc = &base_codes;
            let bs = &base_sizes;
            scope.spawn(move || {
                slot.reserve(end.saturating_sub(start));
                for seed in start..end {
                    let (w, h, rgba) = make_random_or_damaged(seed, bc, bs);
                    let codes = codes_in_rgba(&rgba, w, h);
                    slot.push(format!("rand_{seed} {w}x{h} {:016x} {}", fnv(&rgba), format_codes(&codes)));
                }
            });
        }
    });
    for chunk in chunks {
        actual.extend(chunk);
    }

    assert_eq!(actual.len(), expected.len());
    for (idx, (got, want)) in actual.iter().zip(expected.iter()).enumerate() {
        assert_eq!(got, want, "line {}", idx + 1);
    }
}
