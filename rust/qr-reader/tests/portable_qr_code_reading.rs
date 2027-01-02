#![forbid(unsafe_code)]

use std::collections::HashSet;
use telegram_qr_reader::{Correction, QrMessage, QrPicture, QrPixels, QrVersion, codes_in_rgba, codes_in_rgba_strided};

const LINK: &str = "https://t.me/telegram";
const LETTERS: &[u8; 45] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

enum Part<'a> {
    Digits(&'a str),
    Letters(&'a str),
    Bytes(&'a [u8]),
    Characters(&'a [u32]),
    Bits(u32, usize),
}

struct Drawing {
    size: usize,
    modules: Vec<bool>,
}

impl Drawing {
    fn checked(value: usize, generator: usize, length: usize) -> usize {
        let mut rest = value;
        for _ in 0..length {
            rest = (rest << 1) ^ ((rest >> (length - 1)) * generator);
        }
        (value << length) | rest
    }

    fn content(parts: &[Part<'_>], version: usize) -> Vec<bool> {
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
                Part::Digits(text) => {
                    let vals: Vec<u32> = text.bytes().map(|b| u32::from(b - b'0')).collect();
                    put_group(&mut bits, &vals, 0, 10, &[4, 7, 10]);
                }
                Part::Letters(text) => {
                    let vals: Vec<u32> =
                        text.bytes().filter_map(|b| LETTERS.iter().position(|&c| c == b).map(|i| i as u32)).collect();
                    put_group(&mut bits, &vals, 1, 45, &[6, 11]);
                }
                Part::Bytes(bytes) => {
                    let vals: Vec<u32> = bytes.iter().map(|&b| u32::from(b)).collect();
                    put_group(&mut bits, &vals, 2, 0, &[8]);
                }
                Part::Characters(values) => put_group(&mut bits, values, 3, 0, &[13]),
                Part::Bits(value, count) => put(&mut bits, value, count),
            }
        }
        bits
    }

    fn codewords(content: &[bool], count: usize) -> Vec<u8> {
        let mut bits = content.to_vec();
        bits.resize(bits.len() + (count * 8 - content.len()).min(4), false);
        bits.resize(bits.len() + (8 - bits.len() % 8) % 8, false);
        let mut data: Vec<u8> =
            bits.chunks_exact(8).map(|c| c.iter().fold(0u8, |a, &b| (a << 1) | u8::from(b))).collect();
        let rem = count - data.len();
        for i in 0..rem {
            data.push(if i % 2 == 0 { 0xEC } else { 0x11 });
        }
        data
    }

    fn product(a: usize, b: usize) -> usize {
        let mut result = 0usize;
        for place in (0..8).rev() {
            result = (result << 1) ^ ((result >> 7) * 0x11D) ^ (((b >> place) & 1) * a);
        }
        result
    }

    fn check(data: &[u8], length: usize) -> Vec<u8> {
        let mut divisor = vec![0usize; length];
        divisor[length - 1] = 1;
        let mut root = 1usize;
        for _ in 0..length {
            let mut next = vec![0usize; length];
            for i in 0..length {
                next[i] = Self::product(divisor[i], root) ^ if i + 1 < length { divisor[i + 1] } else { 0 };
            }
            divisor = next;
            root = Self::product(root, 2);
        }
        let mut rest = vec![0usize; length];
        for &value in data {
            let factor = usize::from(value) ^ rest[0];
            let mut next = vec![0usize; length];
            for i in 0..length {
                next[i] = (if i + 1 < length { rest[i + 1] } else { 0 }) ^ Self::product(divisor[i], factor);
            }
            rest = next;
        }
        rest.into_iter().map(|v| v as u8).collect()
    }

    fn interleaved(content: &[bool], count: usize, blocks: (usize, usize)) -> Vec<u8> {
        let plain = Self::codewords(content, count - blocks.0 * blocks.1);
        let mut rest = &plain[..];
        let mut data = Vec::with_capacity(blocks.0);
        for index in 0..blocks.0 {
            let take = (count + index) / blocks.0 - blocks.1;
            data.push(rest[..take].to_vec());
            rest = &rest[take..];
        }
        let checks: Vec<Vec<u8>> = data.iter().map(|b| Self::check(b, blocks.1)).collect();
        let mut result = Vec::with_capacity(count);
        for parts in [&data, &checks] {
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

    fn new(parts: &[Part<'_>], version: &QrVersion, level: usize, mask: usize) -> Self {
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
        let format = Self::checked((level << 3) | mask, 0x537, 10) ^ 0x5412;
        let number = Self::checked(version.number(), 0x1F25, 12);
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
        let free = is_fixed.iter().filter(|&&f| !f).count() / 8;
        let codewords =
            Self::interleaved(&Self::content(parts, version.number()), free, version.blocks(level).unwrap());
        let mut place = 0usize;
        let mut pair = size - 1;
        while pair > 0 {
            let right = if pair > 6 { pair } else { pair - 1 };
            for step in 0..size {
                let y = if (right + 1) % 4 < 2 { size - 1 - step } else { step };
                for x in [right, right - 1] {
                    if !is_fixed[y * size + x] {
                        let is_set =
                            place / 8 < codewords.len() && ((codewords[place / 8] >> (7 - place % 8)) & 1) == 1;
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
        Self { size, modules }
    }
}

struct Pose {
    center: [f64; 2],
    across: [f64; 2],
    down: [f64; 2],
    height: f64,
    slope: f64,
}

impl Pose {
    fn new(center: [f64; 2], module: f64, turn: f64, tilt: f64, distance: f64, is_mirrored: bool) -> Self {
        let turn = turn * std::f64::consts::PI / 180.0;
        let tilt = tilt * std::f64::consts::PI / 180.0;
        let sx = if is_mirrored { -module } else { module };
        Self {
            center,
            across: [turn.cos() * sx, turn.sin() * sx],
            down: [-turn.sin() * module, turn.cos() * module],
            height: tilt.cos(),
            slope: tilt.sin() / (module * distance),
        }
    }

    fn place(&self, x: f64, y: f64) -> [f64; 2] {
        let fx = self.across[0] * x + self.down[0] * y;
        let fy = self.across[1] * x + self.down[1] * y;
        let d = 1.0 + fy * self.slope;
        [self.center[0] + fx / d, self.center[1] + (fy * self.height) / d]
    }

    fn module(&self, place: [f64; 2]) -> [f64; 2] {
        let ox = place[0] - self.center[0];
        let oy = place[1] - self.center[1];
        let y = oy / (self.height - oy * self.slope);
        let fx = ox * (1.0 + y * self.slope);
        let denom = self.down[0] * self.down[0] + self.down[1] * self.down[1];
        [(fx * self.across[0] + y * self.across[1]) / denom, (fx * self.down[0] + y * self.down[1]) / denom]
    }
}

struct Painting {
    width: usize,
    height: usize,
    gray: Vec<f64>,
}

impl Painting {
    fn new(width: usize, height: usize, ground: f64) -> Self {
        Self { width, height, gray: vec![ground; width * height] }
    }

    fn add(&mut self, code: &Drawing, pose: &Pose, dark: f64, light: f64, softness: f64, bend: f64) {
        let half = code.size as f64 / 2.0;
        let side = if softness > 1.0 { 5usize } else { 3usize };
        let corners =
            [pose.place(-half, -half), pose.place(half, -half), pose.place(-half, half), pose.place(half, half)];
        let low_x = corners.iter().map(|c| c[0]).fold(f64::INFINITY, f64::min) - 9.0;
        let low_y = corners.iter().map(|c| c[1]).fold(f64::INFINITY, f64::min) - 9.0;
        let high_x = corners.iter().map(|c| c[0]).fold(f64::NEG_INFINITY, f64::max) + 9.0;
        let high_y = corners.iter().map(|c| c[1]).fold(f64::NEG_INFINITY, f64::max) + 9.0;
        let y0 = (low_y as isize).max(0) as usize;
        let y1 = (high_y as isize).min(self.height as isize).max(0) as usize;
        let x0 = (low_x as isize).max(0) as usize;
        let x1 = (high_x as isize).min(self.width as isize).max(0) as usize;
        for y in y0..y1 {
            for x in x0..x1 {
                let ground = self.gray[y * self.width + x];
                let mx = x as f64 + 0.5;
                let my = y as f64 + 0.5;
                let mut sum = 0.0;
                for sample in 0..side * side {
                    let sx = ((sample % side) as f64 * 2.0 + 1.0 - side as f64) * softness / (side * 2) as f64;
                    let sy = ((sample / side) as f64 * 2.0 + 1.0 - side as f64) * softness / (side * 2) as f64;
                    let mut m = pose.module([mx + sx, my + sy]);
                    if bend > 0.0 {
                        m[0] = (m[0] / half * bend.sin()).clamp(-1.0, 1.0).asin() / bend * half;
                    }
                    m[0] += half;
                    m[1] += half;
                    let inside = m[0] >= 0.0 && m[1] >= 0.0 && m[0] < code.size as f64 && m[1] < code.size as f64;
                    sum += if !inside {
                        ground
                    } else if code.modules[m[1] as usize * code.size + m[0] as usize] {
                        dark
                    } else {
                        light
                    };
                }
                self.gray[y * self.width + x] = sum / (side * side) as f64;
            }
        }
    }

    fn ruffle(&mut self, reach: usize, cell: usize, seed: usize) {
        let mut random = QrRandom::new();
        for _ in 0..seed * 97 {
            random.next(2);
        }
        let columns = self.width / cell + 2;
        let moves: Vec<[f64; 2]> = (0..columns * (self.height / cell + 2))
            .map(|_| [0, 1].map(|_| random.next(2 * reach + 1) as f64 - reach as f64))
            .collect();
        let flat = self.gray.clone();
        for y in 0..self.height {
            for x in 0..self.width {
                let (across, down) = ((x % cell) as f64 / cell as f64, (y % cell) as f64 / cell as f64);
                let at = |column: usize, row: usize| moves[(y / cell + row) * columns + x / cell + column];
                let [sx, sy] = [0, 1].map(|axis| {
                    let upper = at(0, 0)[axis] * (1.0 - across) + at(1, 0)[axis] * across;
                    let lower = at(0, 1)[axis] * (1.0 - across) + at(1, 1)[axis] * across;
                    upper * (1.0 - down) + lower * down
                });
                let column = ((x as f64 + sx).round().max(0.0) as usize).min(self.width - 1);
                let row = ((y as f64 + sy).round().max(0.0) as usize).min(self.height - 1);
                self.gray[y * self.width + x] = flat[row * self.width + column];
            }
        }
    }

    fn rgba(&self, noise: i64) -> Vec<u8> {
        let mut random = QrRandom::new();
        let mut out = Vec::with_capacity(self.width * self.height * 4);
        for &v in &self.gray {
            let delta = (random.next((2 * noise + 1) as usize) as i64 - noise) as f64;
            let byte = (v + delta).clamp(0.0, 255.0) as u8;
            out.extend_from_slice(&[byte, byte, byte, 255]);
        }
        out
    }
}

struct QrRandom {
    state: u64,
}

impl QrRandom {
    fn new() -> Self {
        Self { state: 0x9E37_79B9_7F4A_7C15 }
    }

    fn next(&mut self, limit: usize) -> usize {
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        ((self.state >> 33) as usize) % limit
    }
}

fn code(text: &str, version: usize, level: usize, mask: usize) -> Drawing {
    Drawing::new(&[Part::Bytes(text.as_bytes())], &QrVersion::new(version).unwrap(), level, mask)
}

fn texts(painting: &Painting, noise: i64) -> Vec<String> {
    codes_in_rgba(&painting.rgba(noise), painting.width, painting.height).into_iter().map(|c| c.text).collect()
}

fn digest(codes: &[Drawing]) -> u32 {
    codes.iter().fold(0x811C_9DC5u32, |acc, code| {
        code.modules.iter().fold(acc, |h, &m| (h ^ u32::from(m)).wrapping_mul(0x0100_0193))
    })
}

#[test]
fn corrects_the_example_of_the_standard() {
    let data: [u8; 16] =
        [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11];
    let mut block = data.to_vec();
    block.extend_from_slice(&[0xA5, 0x24, 0xD4, 0xC1, 0xED, 0x36, 0xC7, 0x87, 0x2C, 0x55]);
    assert_eq!(Drawing::codewords(&Drawing::content(&[Part::Digits("01234567")], 1), 16), data);
    let mut built = data.to_vec();
    built.extend_from_slice(&Drawing::check(&data, 10));
    assert_eq!(built, block);
    assert_eq!(QrMessage::decode(&data, 1).unwrap().text, "01234567");
    let mut damaged = block.clone();
    for (errors, place) in [25usize, 0, 7, 16, 11].into_iter().enumerate() {
        assert_eq!(Correction::corrected(&damaged, 10, 4).as_deref(), Some(block.as_slice()), "{errors}");
        damaged[place] ^= 0x55 + errors as u8;
    }
    assert!(Correction::corrected(&damaged, 10, 4).is_none());
}

#[test]
fn reads_every_version_and_level_as_another_encoder_draws_them() {
    for (level, expected) in [0x416C_F7B9u32, 0xF4FB_C377, 0x3BB3_8F25, 0x7BA7_93F1].into_iter().enumerate() {
        let mut codes = Vec::new();
        for number in 1..=40 {
            let version = QrVersion::new(number).unwrap();
            let blocks = version.blocks(level).unwrap();
            let across = version.centers().len();
            let free = (16 * number + 128) * number + 64
                - if number == 1 { 0 } else { (25 * across - 10) * across - 55 }
                - if number < 7 { 0 } else { 36 };
            let count = (free / 8 - blocks.0 * blocks.1 - if number < 10 { 2 } else { 3 }) * 3 / 4;
            let bytes: Vec<u8> = (0..count).map(|i| (i * 7 + number) as u8).collect();
            let code = Drawing::new(&[Part::Bytes(&bytes)], &version, level, number % 8);
            assert_eq!(version.message(&code.modules).map(|m| m.bytes), Some(bytes), "{number} {level}");
            codes.push(code);
        }
        assert_eq!(digest(&codes), expected, "{level}");
    }
}

#[test]
fn reads_mixed_content_with_every_mask() {
    let utf8 = "Щ€😀".as_bytes();
    let parts = [
        Part::Digits("31415926535"),
        Part::Letters("LOOM: $%*+-./9"),
        Part::Letters("QR7"),
        Part::Characters(&[0x0D9F, 0x1AAA]),
        Part::Bits(0x71A, 12),
        Part::Bytes(utf8),
        Part::Digits("7"),
    ];
    let mut codes = Vec::new();
    for number in [9usize, 10, 26, 27] {
        let version = QrVersion::new(number).unwrap();
        for mask in 0..8 {
            let code = Drawing::new(&parts, &version, 3, mask);
            assert_eq!(
                version.message(&code.modules).map(|m| m.text).as_deref(),
                Some("31415926535LOOM: $%*+-./9QR7点茗Щ€😀7"),
                "{number} {mask}"
            );
            codes.push(code);
        }
    }
    assert_eq!(digest(&codes), 0x27F7_2673);
}

#[test]
fn reads_encodings_and_marks() {
    let cafe_utf8 = "café".as_bytes();
    let e_acute = "é".as_bytes();
    let cases: [(&[Part<'_>], Option<&str>); 31] = [
        (&[], Some("")),
        (&[Part::Digits("0"), Part::Digits("00"), Part::Digits("007")], Some("000007")),
        (&[Part::Bytes(&[0x63, 0x61, 0x66, 0xE9])], Some("café")),
        (&[Part::Bytes(cafe_utf8)], Some("café")),
        (&[Part::Bytes(&[0xC3]), Part::Digits("1"), Part::Bytes(&[0xA9])], Some("Ã1©")),
        (&[Part::Bytes(&[0xC3]), Part::Bytes(&[0xA9])], Some("é")),
        (&[Part::Bits(0x703, 12), Part::Bytes(e_acute)], Some("Ã©")),
        (&[Part::Bits(0x704, 12), Part::Bytes(&[0xB1])], Some("ą")),
        (&[Part::Bits(0x714, 12), Part::Bytes(&[0x93, 0x5F])], Some("点")),
        (&[Part::Bits(0x715, 12), Part::Bytes(&[0xB9])], Some("ą")),
        (&[Part::Bits(0x716, 12), Part::Bytes(&[0xCF, 0xF0])], Some("Пр")),
        (&[Part::Bits(0x717, 12), Part::Bytes(&[0x80])], Some("€")),
        (&[Part::Bits(0x71B, 12), Part::Bytes(&[0x41])], Some("A")),
        (&[Part::Bits(0x7801A, 20), Part::Bytes(e_acute)], Some("é")),
        (&[Part::Bits(0x7C0001A, 28), Part::Bytes(e_acute)], Some("é")),
        (
            &[
                Part::Bits(0x716, 12),
                Part::Bytes(&[0xCF]),
                Part::Bits(0x71A, 12),
                Part::Bytes(e_acute),
                Part::Characters(&[0x0D9F]),
            ],
            Some("Пé点"),
        ),
        (&[Part::Bits(5, 4), Part::Letters("10%%5%"), Part::Bytes(&[0x25])], Some("10%5\u{1D}%")),
        (&[Part::Bits(0x925, 12), Part::Letters("A%B")], Some("A\u{1D}B")),
        (&[Part::Letters("A%%B")], Some("A%%B")),
        (&[Part::Bits(0x31234, 20), Part::Digits("12")], Some("12")),
        (&[Part::Bits(0x71A, 12), Part::Bytes(&[0xE9])], None),
        (&[Part::Bits(0x71B, 12), Part::Bytes(&[0xE9])], None),
        (&[Part::Bits(0x71E, 12), Part::Bytes(&[0x41])], Some("A")),
        (&[Part::Bits(0x7E0, 12)], None),
        (&[Part::Bits(0b1_0000_0000_1111_1110_1000, 24)], None),
        (&[Part::Bits(0b10_0000_0001_0111_1110_1001, 24)], None),
        (&[Part::Bits(0b10_0000_0000_1101_101, 19)], None),
        (&[Part::Bits(0x7034FF, 24)], None),
        (&[Part::Bits(0x7038FF, 24)], None),
        (&[Part::Bits(13, 4)], None),
        (&[Part::Digits("5"), Part::Bits(6, 4)], None),
    ];
    for (index, (parts, text)) in cases.into_iter().enumerate() {
        let data = Drawing::codewords(&Drawing::content(parts, 5), 40);
        assert_eq!(QrMessage::decode(&data, 5).map(|m| m.text).as_deref(), text, "{index}");
    }
    assert!(QrMessage::decode(&[0x40], 1).is_none());
    assert_eq!(QrMessage::decode(&[], 1).map(|m| m.text).as_deref(), Some(""));
}

#[test]
fn reads_codes_that_name_their_character_set() {
    let cases: [(u32, &[u8], &str); 8] = [
        (7, &[0xBF, 0xE0, 0xD8, 0xD2, 0xD5, 0xE2], "Привет"),
        (9, &[0xCA, 0xE1, 0xEB, 0xE7, 0xEC, 0xDD, 0xF1, 0xE1], "Καλημέρα"),
        (11, &[0xDE, 0x69, 0xFE, 0x6C, 0x69], "Şişli"),
        (17, &[0x35, 0x20, 0xA4, 0x20, 0xBC, 0x75, 0x76, 0x72, 0x65], "5 € Œuvre"),
        (24, &[0xD3, 0xE1, 0xC7, 0xE3], "سلام"),
        (
            25,
            &[
                0x04, 0x1F, 0x04, 0x40, 0x04, 0x38, 0x04, 0x32, 0x04, 0x35, 0x04, 0x42, 0x00, 0x20, 0xD8, 0x3D, 0xDE,
                0x00,
            ],
            "Привет 😀",
        ),
        (28, &[0xA7, 0x41, 0xA6, 0x6E, 0xA5, 0x40, 0xAC, 0xC9], "你好世界"),
        (29, &[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7], "你好世界"),
    ];
    for (designator, bytes, text) in cases {
        let parts = [Part::Bits(0x700 | designator, 12), Part::Bytes(bytes)];
        let drawing = Drawing::new(&parts, &QrVersion::new(3).unwrap(), 0, 3);
        let mut painting = Painting::new(300, 300, 255.0);
        let pose = Pose::new([150.0, 150.0], 6.0, 0.0, 0.0, 1000.0, false);
        painting.add(&drawing, &pose, 0.0, 255.0, 0.0, 0.0);
        assert_eq!(texts(&painting, 0), [text], "{designator}");
    }
    let marked = [Part::Bits(0x719, 12), Part::Bytes(&[0xFE, 0xFF, 0x04, 0x1F])];
    let data = Drawing::codewords(&Drawing::content(&marked, 5), 40);
    assert_eq!(QrMessage::decode(&data, 5).map(|m| m.text).as_deref(), Some("П"));
    for (designator, bytes) in
        [(9, &[0xFF][..]), (25, &[0x04, 0x1F, 0x04][..]), (25, &[0xD8, 0x3D][..]), (28, &[0xA7][..]), (29, &[0xC4][..])]
    {
        let parts = [Part::Bits(0x700 | designator, 12), Part::Bytes(bytes)];
        let data = Drawing::codewords(&Drawing::content(&parts, 5), 40);
        assert!(QrMessage::decode(&data, 5).is_none(), "{designator}");
    }
}

#[test]
fn reads_codes_that_name_little_endian_utf16() {
    let bytes: &[u8] = &[0x1F, 0x04, 0x40, 0x04, 0x38, 0x04, 0x32, 0x04, 0x35, 0x04, 0x42, 0x04, 0x3D, 0xD8, 0x00, 0xDE];
    assert_eq!(drawn(&[Part::Bits(0x721, 12), Part::Bytes(bytes)]), ["Привет😀"]);
    let marked = [&[0xFF, 0xFE][..], &bytes[..2]].concat();
    assert_eq!(drawn(&[Part::Bits(0x721, 12), Part::Bytes(&marked)]), ["П"]);
    for broken in [&[0x1F, 0x04, 0x40][..], &[0x3D, 0xD8][..]] {
        assert!(drawn(&[Part::Bits(0x721, 12), Part::Bytes(broken)]).is_empty());
    }
}

#[test]
fn reads_utf32_in_both_byte_orders_and_refuses_broken_scalars() {
    for (eci, little) in [(0x722, false), (0x723, true)] {
        let bytes = |n: u32| if little { n.to_le_bytes() } else { n.to_be_bytes() };
        let read = |data: &[u8]| drawn(&[Part::Bits(eci, 12), Part::Bytes(data)]);
        let text = "東京😀".chars().flat_map(|c| bytes(c as u32)).collect::<Vec<_>>();
        assert_eq!(read(&text), ["東京😀"]);
        assert_eq!(read(&[bytes(0xfeff), bytes(0x10ffff)].concat()), ["\u{10ffff}"]);
        assert_eq!(read(&[bytes(0xd7ff), bytes(0xe000)].concat()), ["\u{d7ff}\u{e000}"]);
        for invalid in [0xd800, 0xdfff, 0x110000] {
            assert!(read(&[bytes(65), bytes(invalid)].concat()).is_empty());
        }
        for missing in 1..=3 {
            assert!(read(&text[..text.len() - missing]).is_empty());
        }
    }
}

fn drawn(parts: &[Part<'_>]) -> Vec<String> {
    let drawing = Drawing::new(parts, &QrVersion::new(3).unwrap(), 0, 3);
    let mut painting = Painting::new(300, 300, 255.0);
    painting.add(&drawing, &Pose::new([150.0, 150.0], 6.0, 0.0, 0.0, 1000.0, false), 0.0, 255.0, 0.0, 0.0);
    texts(&painting, 0)
}

#[test]
fn reads_codes_that_name_gbk_or_gb18030() {
    let hello: &[u8] = &[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7];
    let rare: &[u8] = &[0x81, 0x30, 0x81, 0x30, 0xC4, 0xE3];
    for designator in [31, 32] {
        assert_eq!(drawn(&[Part::Bits(0x700 | designator, 12), Part::Bytes(hello)]), ["你好世界"], "{designator}");
    }
    assert_eq!(drawn(&[Part::Bits(0x720, 12), Part::Bytes(rare)]), ["\u{80}你"]);
    assert!(drawn(&[Part::Bits(0x71F, 12), Part::Bytes(&[0xC4])]).is_empty());
}

#[test]
fn reads_codes_that_name_the_korean_character_set() {
    let hello = [0xBE, 0xC8, 0xB3, 0xE7, 0xC7, 0xCF, 0xBC, 0xBC, 0xBF, 0xE4];
    assert_eq!(drawn(&[Part::Bits(0x71E, 12), Part::Bytes(&hello)]), ["안녕하세요"]);
    assert!(drawn(&[Part::Bits(0x71E, 12), Part::Bytes(&[0xBE])]).is_empty());
}

#[test]
fn reads_arabic_in_iso_8859_6() {
    let hello = [0xE5, 0xD1, 0xCD, 0xC8, 0xC7];
    assert_eq!(drawn(&[Part::Bits(0x708, 12), Part::Bytes(&hello)]), ["مرحبا"]);
    assert_eq!(drawn(&[Part::Bits(0x708, 12), Part::Bytes(&[0xAC, 0x20, 0xE1, 0xBF])]), ["، ف؟"]);
    assert!(drawn(&[Part::Bits(0x708, 12), Part::Bytes(&[0xDB])]).is_empty());
}

#[test]
fn reads_hebrew_in_iso_8859_8() {
    let hello = [0xF9, 0xEC, 0xE5, 0xED];
    assert_eq!(drawn(&[Part::Bits(0x70A, 12), Part::Bytes(&hello)]), ["שלום"]);
    let signs = [0xAA, 0xBA, 0xDF, 0xFD, 0xE1, 0xFE];
    assert_eq!(drawn(&[Part::Bits(0x70A, 12), Part::Bytes(&signs)]), ["×÷‗\u{200E}ב\u{200F}"]);
    assert!(drawn(&[Part::Bits(0x70A, 12), Part::Bytes(&[0xFB])]).is_empty());
}

#[test]
fn reads_thai_in_iso_8859_11() {
    let hello = [0xCA, 0xC7, 0xD1, 0xCA, 0xB4, 0xD5];
    assert_eq!(drawn(&[Part::Bits(0x70D, 12), Part::Bytes(&hello)]), ["สวัสดี"]);
    assert_eq!(drawn(&[Part::Bits(0x70D, 12), Part::Bytes(&[0xDF, 0x20, 0xE1, 0xF1])]), ["฿ แ๑"]);
    assert!(drawn(&[Part::Bits(0x70D, 12), Part::Bytes(&[0xDB])]).is_empty());
}

#[test]
fn reads_links_in_codes_that_name_a_rare_character_set() {
    let link = "https://t.me/telegram";
    for designator in [0, 2, 5, 6, 8, 10, 12, 13, 15, 16, 18] {
        let name = Part::Bits(0x700 | designator, 12);
        assert_eq!(drawn(&[name, Part::Bytes(link.as_bytes())]), [link], "{designator}");
    }
    assert_eq!(drawn(&[Part::Bits(0x780AA, 20), Part::Bytes(link.as_bytes())]), [link]);
    for (name, length) in [(0x70E, 12), (0x722, 12), (0x78383, 20)] {
        assert!(drawn(&[Part::Bits(name, length), Part::Bytes(link.as_bytes())]).is_empty(), "{name}");
    }
}

#[test]
fn reads_chinese_characters_in_their_own_mode() {
    let hello = [Part::Bits(0xD103, 16), Part::Bits(0xB82, 13), Part::Bits(0x7A2, 13), Part::Bits(2, 13)];
    assert_eq!(drawn(&hello), ["你好。"]);
    let mixed = [Part::Bytes(b"QR "), Part::Bits(0xD101, 16), Part::Bits(0xB82, 13), Part::Digits("7")];
    assert_eq!(drawn(&mixed), ["QR 你7"]);
    assert!(drawn(&[Part::Bits(0xD201, 16), Part::Bits(0xB82, 13)]).is_empty());
    assert!(drawn(&[Part::Bits(0xD101, 16), Part::Bits(0x65E, 13)]).is_empty());
}

#[test]
fn reads_cyrillic_and_japanese_text_without_a_named_character_set() {
    let cases: [(&[Part<'_>], &str); 11] = [
        (&[Part::Bytes(b"ST00011|Name=\xCE\xCE\xCE \xCB\xF3\xF7|Sum=150")], "ST00011|Name=ООО Луч|Sum=150"),
        (&[Part::Bytes(b"ST00013|Name=\xEF\xEF\xEF \xEC\xD5\xDE|Sum=150")], "ST00013|Name=ООО Луч|Sum=150"),
        (&[Part::Letters("ST00011"), Part::Bytes(b"|Name=\xCB\xF3\xF7")], "ST00011|Name=Луч"),
        (&[Part::Bytes("ST00012|Name=ООО Луч".as_bytes())], "ST00012|Name=ООО Луч"),
        (&[Part::Bytes("ST00011|Name=Луч".as_bytes())], "ST00011|Name=Луч"),
        (&[Part::Characters(&[0x0250, 0x0282, 0x0279]), Part::Bytes(b" \x84y 5")], "При и 5"),
        (&[Part::Bytes(b"\x84F\x84|\x84{\x84p \x84y \x84v\x84w")], "Ёлка и ёж"),
        (&[Part::Bytes(b"Wi-Fi: \x83J\x83t\x83F")], "Wi-Fi: カフェ"),
        (&[Part::Bytes(b"Gr\xFC\xDFe, \xE9t\xE9s, \xC0 \xE9")], "Grüße, étés, À é"),
        (&[Part::Bytes(b"\xE9t\xE9s")], "étés"),
        (&[Part::Bytes(b"don\x92t")], "don\u{92}t"),
    ];
    for (parts, text) in cases {
        let data = Drawing::codewords(&Drawing::content(parts, 5), 80);
        assert_eq!(QrMessage::decode(&data, 5).map(|m| m.text).as_deref(), Some(text));
    }
}

#[test]
fn reads_half_width_and_kanji_japanese_without_a_named_character_set() {
    let cases: [(&[u8], &str); 5] = [
        (b"*\xC3\xDE\xBB\xDE\xB2\xDDQR*", "*ﾃﾞｻﾞｲﾝQR*"),
        (b"\x8A\xBF\x8E\x9A\x8F\xEE\x95\xF1", "漢字情報"),
        (b"ID 7: \x93\xFA\x96{\x8C\xEA", "ID 7: 日本語"),
        (b"\xC9T\xC9 \xC0 \xC9vian", "ÉTÉ À Évian"),
        (b"l\x92\xE9t\xE9, l\x92\xE9cole", "l\u{92}été, l\u{92}école"),
    ];
    for (bytes, text) in cases {
        assert_eq!(drawn(&[Part::Bytes(bytes)]), vec![text.to_string()]);
    }
}

#[test]
fn follows_turned_tilted_and_mirrored_codes() {
    for (version, turn, tilt, module, is_mirrored) in [
        (2, 0.0, 0.0, 6.0, false),
        (3, 90.0, 0.0, 3.0, false),
        (3, 180.0, 0.0, 3.0, true),
        (3, 270.0, 0.0, 4.0, true),
        (3, 33.0, 0.0, 4.0, false),
        (7, 12.0, 40.0, 4.0, false),
        (12, 200.0, 30.0, 3.0, true),
        (3, -70.0, 50.0, 6.0, false),
        (25, 17.0, 35.0, 3.0, false),
        (40, 45.0, 40.0, 3.0, false),
    ] {
        let drawing = code(LINK, version, 0, 2);
        let size = drawing.size as f64;
        let side = size * module * 1.6;
        let pose = Pose::new([side / 2.0, side / 2.0], module, turn, tilt, size * 1.5, is_mirrored);
        let mut painting = Painting::new(side as usize, side as usize, 220.0);
        painting.add(&drawing, &pose, 30.0, 220.0, 1.0, 0.0);
        let found = codes_in_rgba(&painting.rgba(0), painting.width, painting.height);
        let accuracy = if tilt > 0.0 || turn % 90.0 == 0.0 { 0.6 } else { 0.15 };
        assert_eq!(found.len(), 1, "{version} {turn} {tilt}");
        assert_eq!(found[0].text, LINK);
        assert_eq!(found[0].bytes, LINK.as_bytes());
        for (corner, x, y) in [
            (found[0].top_left, -0.5, -0.5),
            (found[0].top_right, 0.5, -0.5),
            (found[0].bottom_left, -0.5, 0.5),
            (found[0].bottom_right, 0.5, 0.5),
        ] {
            let place = pose.place(x * size, y * size);
            assert!((corner.x * painting.width as f64 - place[0]).abs() <= accuracy);
            assert!(((1.0 - corner.y) * painting.height as f64 - place[1]).abs() <= accuracy);
        }
    }
}

#[test]
fn follows_bent_paper() {
    for (version, turn, module, bend, dark, light) in [
        (2, 0.0, 4.0, 0.5, 30.0, 220.0),
        (7, 20.0, 4.0, 0.6, 220.0, 30.0),
        (25, 0.0, 3.0, 0.6, 30.0, 220.0),
        (40, 75.0, 3.0, 0.35, 30.0, 220.0),
    ] {
        let drawing = code(LINK, version, 0, 2);
        let side = drawing.size as f64 * module * 1.5;
        let mut painting = Painting::new(side as usize, side as usize, light);
        let pose = Pose::new([side / 2.0, side / 2.0], module, turn, 0.0, 100.0, false);
        painting.add(&drawing, &pose, dark, light, 1.0, bend);
        assert_eq!(texts(&painting, 0), vec![LINK], "{version}");
    }
}

#[test]
fn reads_version_one_codes_with_ragged_edges() {
    for (reach, cell, seed) in [(4, 40, 1), (4, 40, 3), (4, 90, 5), (4, 90, 8), (5, 40, 0), (5, 40, 4)] {
        let drawing = code("HELLO 1", 1, 0, 2);
        let size = drawing.size as f64;
        let side = drawing.size * 12 * 7 / 5;
        let pose = Pose::new([side as f64 / 2.0, side as f64 / 2.0], 12.0, 0.0, 0.0, 100.0, false);
        let mut painting = Painting::new(side, side, 255.0);
        painting.add(&drawing, &pose, 0.0, 255.0, 1.0, 0.0);
        painting.ruffle(reach, cell, seed);
        let found = codes_in_rgba(&painting.rgba(0), side, side);
        assert_eq!(found.len(), 1, "{reach} {cell} {seed}");
        assert_eq!(found[0].text, "HELLO 1");
        for (corner, x, y) in [
            (found[0].top_left, -0.5, -0.5),
            (found[0].top_right, 0.5, -0.5),
            (found[0].bottom_left, -0.5, 0.5),
            (found[0].bottom_right, 0.5, 0.5),
        ] {
            let place = pose.place(x * size, y * size);
            assert!((corner.x * side as f64 - place[0]).abs() <= 12.0, "{reach} {cell} {seed}");
            assert!(((1.0 - corner.y) * side as f64 - place[1]).abs() <= 12.0, "{reach} {cell} {seed}");
        }
    }
}

#[test]
fn reads_blurred_faint_noisy_small_and_inverted_codes() {
    let drawing = code(LINK, 3, 0, 2);
    for (label, module, dark, light, softness, noise) in [
        ("blurred", 5.0, 30.0, 220.0, 8.0, 0),
        ("faint", 4.0, 110.0, 140.0, 1.0, 0),
        ("noisy", 5.0, 30.0, 220.0, 1.0, 90),
        ("large and noisy", 12.0, 30.0, 220.0, 1.0, 150),
        ("small", 1.75, 30.0, 220.0, 1.0, 0),
        ("inverted", 4.0, 220.0, 30.0, 1.0, 0),
    ] {
        let side = (drawing.size as f64 * module * 1.6).max(100.0);
        let mut painting = Painting::new(side as usize, side as usize, light);
        let pose = Pose::new([side / 2.0, side / 2.0], module, 20.0, 0.0, 100.0, false);
        painting.add(&drawing, &pose, dark, light, softness, 0.0);
        assert_eq!(texts(&painting, noise), vec![LINK], "{label}");
    }
    for (dark, light) in [(0.0, 255.0), (255.0, 0.0)] {
        let mut painting = Painting::new(drawing.size * 4, drawing.size * 4, 220.0);
        let pose = Pose::new([58.0, 58.0], 4.0, 0.0, 0.0, 100.0, false);
        painting.add(&drawing, &pose, dark, light, 1.0, 0.0);
        assert_eq!(texts(&painting, 0), vec![LINK], "without a margin");
    }
    let mut painting = Painting::new(240, 240, 220.0);
    painting.add(&drawing, &Pose::new([120.0, 120.0], 4.0, 0.0, 0.0, 100.0, false), 30.0, 220.0, 1.0, 0.0);
    for index in 0..painting.gray.len() {
        painting.gray[index] *= 0.15 + 0.85 * (index % painting.width) as f64 / painting.width as f64;
    }
    assert_eq!(texts(&painting, 0), vec![LINK], "in a shadow");
}

#[test]
fn reads_transparent_and_coloured_codes() {
    let mut painting = Painting::new(240, 240, 255.0);
    painting.add(&code(LINK, 3, 0, 2), &Pose::new([120.0, 120.0], 4.0, 0.0, 0.0, 100.0, false), 0.0, 255.0, 1.0, 0.0);
    let mut transparent = Vec::with_capacity(240 * 240 * 4);
    let mut blue = Vec::with_capacity(240 * 240 * 4);
    for &v in &painting.gray {
        transparent.extend_from_slice(&[0, 0, 0, (255.0 - v) as u8]);
        blue.extend_from_slice(&[v as u8, (v * 0.8 + 40.0) as u8, 230, 255]);
    }
    for pixels in [transparent, blue] {
        let found: Vec<String> = codes_in_rgba(&pixels, 240, 240).into_iter().map(|c| c.text).collect();
        assert_eq!(found, vec![LINK]);
    }
}

#[test]
fn mixed_qr_codes_keep_the_first_scan_and_add_white_ink_once_per_location() {
    for (left, transparent) in [("https://t.me/durov", false), (LINK, true)] {
        let mut painting = Painting::new(480, 240, 255.0);
        for (x, text) in [(120.0, left), (360.0, LINK)] {
            let pose = Pose::new([x, 120.0], 4.0, 0.0, 0.0, 100.0, false);
            painting.add(&code(text, 3, 0, 2), &pose, 0.0, 255.0, 1.0, 0.0);
        }
        let mut pixels = painting.rgba(0);
        for row in pixels.chunks_mut(480 * 4) {
            for (x, pixel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                let alpha = 255 - pixel[0];
                if x >= 240 {
                    pixel.fill(alpha);
                } else if transparent {
                    *pixel = [0, 0, 0, alpha];
                }
            }
        }
        let mut streamed = QrPixels::new(480, 240).unwrap();
        for batch in pixels.chunks(16_384 * 4) {
            assert!(streamed.add(batch));
        }
        let found = codes_in_rgba(&pixels, 480, 240);
        assert_eq!(streamed.codes().unwrap(), found);
        assert_eq!(found.iter().map(|c| c.text.as_str()).collect::<Vec<_>>(), [left, LINK]);
        assert!(found[0].top_right.x < 0.5 && found[1].top_left.x > 0.5);
    }
}

#[test]
fn reads_white_qr_exported_on_transparency() {
    let ffmpeg_qrencodesrc_rows: [u64; 37] = [
        0,
        0,
        0,
        0,
        0x1fd9707f0,
        0x1048a3410,
        0x1748725d0,
        0x1753235d0,
        0x174cb15d0,
        0x104084410,
        0x1fd5557f0,
        0x0007eb000,
        0x0b60f17a0,
        0x0ec5809c0,
        0x02fb0d710,
        0x121a49320,
        0x087594f70,
        0x155485050,
        0x12ed35450,
        0x1f61f3010,
        0x03a6c0700,
        0x01e030970,
        0x1309657f0,
        0x0cf983a70,
        0x17fb015b0,
        0x071acd000,
        0x0559fc7f0,
        0x131c67410,
        0x01faf15d0,
        0x0e846b5d0,
        0x19b0b85d0,
        0x173549410,
        0x01e8a07f0,
        0,
        0,
        0,
        0,
    ];
    let scale = 8;
    let side = ffmpeg_qrencodesrc_rows.len() * scale;
    for (ink, opacity) in [(0u8, 255u8), (128, 255), (255, 255), (255, 192)] {
        let gray = (u16::from(ink) * u16::from(opacity) / 255) as u8;
        let mut pixels = Vec::with_capacity(side * side * 4);
        for y in 0..side {
            let row = ffmpeg_qrencodesrc_rows[y / scale];
            for x in 0..side {
                let pixel = if row & (1 << (x / scale)) != 0 { [gray, gray, gray, opacity] } else { [0; 4] };
                pixels.extend(pixel);
            }
        }
        let mut streamed = QrPixels::new(side, side).unwrap();
        for batch in pixels.chunks(16_384 * 4) {
            assert!(streamed.add(batch));
        }
        for codes in [streamed.codes().unwrap(), codes_in_rgba(&pixels, side, side)] {
            assert_eq!(codes.len(), 1, "ink {ink}, opacity {opacity}");
            assert_eq!(codes[0].text, LINK);
        }
    }
}

#[test]
fn repairs_damaged_codes() {
    for (version, level, share) in [(3, 2, 0.12), (8, 2, 0.09), (8, 3, 0.07), (8, 0, 0.04), (8, 1, 0.02)] {
        let mut drawing = code(LINK, version, level, 2);
        let mut painting = Painting::new(280, 280, 220.0);
        let side = ((drawing.size * drawing.size) as f64 * share).sqrt() as usize;
        let start = drawing.size / 2 + 1;
        for index in 0..side * side {
            drawing.modules[(start + index / side) * drawing.size + start + index % side] = true;
        }
        painting.add(&drawing, &Pose::new([140.0, 140.0], 4.0, 5.0, 0.0, 100.0, false), 30.0, 220.0, 1.0, 0.0);
        assert_eq!(texts(&painting, 0), vec![LINK], "{version} {level}");
    }
}

#[test]
fn refuses_repairs_that_small_codes_cannot_prove() {
    let version = QrVersion::new(1).unwrap();
    let mut damaged = Drawing::new(&[Part::Digits("12345")], &version, 1, 3).modules;
    for (count, row) in [20usize, 16, 12].into_iter().enumerate() {
        assert_eq!(version.message(&damaged).map(|m| m.text).as_deref(), Some("12345"), "{count}");
        let idx = row * version.size() + 20;
        damaged[idx] = !damaged[idx];
    }
    assert!(version.message(&damaged).is_none());
}

#[test]
fn accepts_three_wrong_bits_in_the_format() {
    let version = QrVersion::new(7).unwrap();
    let size = version.size();
    let mut damaged = code(LINK, 7, 0, 5).modules;
    for (count, x) in [0usize, 2, 4, 5].into_iter().enumerate() {
        assert_eq!(version.message(&damaged).map(|m| m.text).as_deref(), Some(LINK), "{count}");
        for place in [8 * size + x, 8 * size + size - 1 - count] {
            damaged[place] = !damaged[place];
        }
    }
    assert!(version.message(&damaged).is_none());
    assert!(QrVersion::new(0).is_none());
    assert!(QrVersion::new(41).is_none());
}

#[test]
fn reads_every_code_of_a_picture_once_and_stops_at_64() {
    for (columns, rows, count) in [(3usize, 2usize, 6usize), (10, 7, 64)] {
        let mut painting = Painting::new(columns * 84, rows * 84, 220.0);
        let mut expected = HashSet::new();
        for index in 0..columns * rows {
            let center = [(index % columns) as f64 * 84.0 + 42.0, (index / columns) as f64 * 84.0 + 42.0];
            let label = format!("code {index}");
            expected.insert(label.clone());
            let drawing = code(&label, 1, 0, index % 8);
            painting.add(
                &drawing,
                &Pose::new(center, 2.5, (index * 13) as f64, 0.0, 100.0, false),
                30.0,
                220.0,
                1.0,
                0.0,
            );
        }
        let found = texts(&painting, 0);
        assert_eq!(found.len(), count);
        let unique: HashSet<String> = found.into_iter().collect();
        assert_eq!(unique.len(), count);
        assert!(expected.is_superset(&unique));
        let mut pixels = painting.rgba(0);
        for pixel in &mut pixels.as_chunks_mut::<4>().0[columns * 84 * (rows / 2) * 84..] {
            *pixel = [255 - pixel[0]; 4];
        }
        let mixed = codes_in_rgba(&pixels, columns * 84, rows * 84);
        assert_eq!(mixed.len(), count);
        assert_eq!(mixed.iter().map(|c| &c.text).collect::<HashSet<_>>().len(), count);
    }
}

#[test]
fn reduces_huge_pictures() {
    let drawing = code(LINK, 3, 0, 2);
    let (width, height, left, top, module) = (5200usize, 3400usize, 4000usize, 3000usize, 12usize);
    let mut pixels = vec![255u8; width * height * 4];
    for y in 0..drawing.size * module {
        for x in 0..drawing.size * module {
            if drawing.modules[(y / module) * drawing.size + (x / module)] {
                let at = ((top + y) * width + left + x) * 4;
                pixels[at] = 0;
                pixels[at + 1] = 0;
                pixels[at + 2] = 0;
            }
        }
    }
    let levels = QrPicture::levels_from_rgba(&pixels, width, height);
    let gray_bytes: usize = levels.iter().map(|l| l.gray().len()).sum();
    assert!(gray_bytes < width * height / 16);
    let found = codes_in_rgba(&pixels, width, height);
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].text, LINK);
    let corner = found[0].bottom_right;
    assert!((corner.x * width as f64 - (left + drawing.size * module) as f64).abs() <= 3.0);
    assert!(((1.0 - corner.y) * height as f64 - (top + drawing.size * module) as f64).abs() <= 3.0);
}

#[test]
fn finds_nothing_in_other_pictures() {
    for (width, height) in [(1usize, 1usize), (20, 400), (21, 21), (64, 1), (300, 21)] {
        for value in [0u8, 255] {
            let pixels = vec![value; width * height * 4];
            assert_eq!(codes_in_rgba(&pixels, width, height), Vec::new(), "{width} {height}");
        }
    }
    let mut board = Painting::new(300, 300, 220.0);
    for index in 0..board.gray.len() {
        board.gray[index] = if (index % 300 / 7 + index / 2100) % 2 == 0 { 0.0 } else { 255.0 };
    }
    assert_eq!(texts(&board, 0), Vec::<String>::new());
    let mut empty = Painting::new(240, 240, 220.0);
    empty.add(&code("", 1, 0, 2), &Pose::new([120.0, 120.0], 4.0, 0.0, 0.0, 100.0, false), 30.0, 220.0, 1.0, 0.0);
    assert_eq!(texts(&empty, 0), Vec::<String>::new());
    assert_eq!(texts(&Painting::new(240, 240, 128.0), 120), Vec::<String>::new());

    let mut random = QrRandom::new();
    for _ in 0..3000 {
        let num = if random.next(8) == 0 { random.next(40) + 1 } else { random.next(6) + 1 };
        let version = QrVersion::new(num).unwrap();
        let mods: Vec<bool> = (0..version.size() * version.size()).map(|_| random.next(2) == 0).collect();
        assert!(version.message(&mods).is_none());
        let len = random.next(60);
        let bytes: Vec<u8> = (0..len).map(|_| random.next(256) as u8).collect();
        let _ = QrMessage::decode(&bytes, version.number());
    }
}

#[test]
fn limits_and_malformed_inputs_never_panic() {
    assert!(codes_in_rgba(&[], 0, 0).is_empty());
    assert!(codes_in_rgba(&[0; 16], usize::MAX, 2).is_empty());
    assert!(codes_in_rgba(&[0; 16], 21, 21).is_empty());
    assert!(codes_in_rgba_strided(&[0; 21 * 84], 21, 21, 80).is_empty());
    assert!(codes_in_rgba_strided(&[0; 21 * 84 - 1], 21, 21, 84).is_empty());
    assert!(Correction::divisor(0).is_none());
    assert!(Correction::divisor(256).is_none());
    assert!(Correction::corrected(&[0u8; 256], 10, 4).is_none());
    assert!(Correction::corrected(&[0u8; 5], 10, 4).is_none());
    assert_eq!(Correction::corrected(&[1, 2, 3], 0, 0), Some(vec![1, 2, 3]));
    let v1 = QrVersion::new(1).unwrap();
    assert!(v1.blocks(4).is_none());
    assert!(v1.message(&[false; 10]).is_none());
    assert!(QrPicture::thresholds(&[], 0, None).is_empty());
    assert!(QrPicture::thresholds(&[0; 10], 0, None).is_empty());
    assert_eq!(QrPicture::spread(&[1, 2, 3], 0, 1), vec![1, 2, 3]);
    assert_eq!(QrPicture::spread(&[1, 2, 3], 2, 1), vec![1, 2, 3]);
}

#[test]
fn reads_more_latin_parts_of_iso_8859_and_code_page_437() {
    // Designators 5, 6, 12, 15, 16, 18 and 0 or 2 were read as plain ASCII, so one accented letter made the code unreadable.
    let cases: [(u32, &[u8], &str); 8] = [
        (5, &[0xA1, 0xC6, 0xDE, 0xFE], "\u{126}\u{108}\u{15c}\u{15d}"),
        (6, &[0xA1, 0xAA, 0xB1, 0xDE], "\u{104}\u{112}\u{105}\u{16a}"),
        (12, &[0xA1, 0xA9, 0xD0, 0xF1], "\u{104}\u{110}\u{d0}\u{146}"),
        (15, &[0xC0, 0xC8, 0xD9, 0xFE], "\u{104}\u{10c}\u{141}\u{17e}"),
        (16, &[0xA1, 0xA6, 0xB4, 0xFE], "\u{1e02}\u{1e0a}\u{1e40}\u{177}"),
        (18, &[0xA1, 0xA2, 0xC3, 0xDE], "\u{104}\u{105}\u{102}\u{21a}"),
        (0, &[0x82, 0xA5, 0xE1], "\u{e9}\u{d1}\u{df}"),
        (2, &[0x84, 0x94, 0x81], "\u{e4}\u{f6}\u{fc}"),
    ];
    for (designator, bytes, expected) in cases {
        assert_eq!(drawn(&[Part::Bits(0x700 | designator, 12), Part::Bytes(bytes)]), [expected], "{designator}");
    }
    assert!(drawn(&[Part::Bits(0x705, 12), Part::Bytes(&[0xA5])]).is_empty());
    assert_eq!(drawn(&[Part::Bits(0x706, 12), Part::Bytes(b"Riga 12")]), ["Riga 12"]);
}
