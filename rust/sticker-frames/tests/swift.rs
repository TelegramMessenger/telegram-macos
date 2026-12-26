use telegram_sticker_frames::{decode, encode};

struct Maker(u64);

impl Maker {
    fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn next(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % limit
    }

    fn word(&mut self, limit: usize) -> u32 {
        self.next(limit) as u32
    }

    fn color(&mut self) -> u32 {
        self.word(1 << 24) | [255, 255, 254, 128, 1, 0][self.next(6)] << 24
    }

    fn length(&mut self) -> usize {
        let random = [1 + self.next(8), 1 + self.next(80), 1 + self.next(900)];
        let fixed = [1, 2, 3, 4, 5, 15, 16, 17, 18, 63, 64, 65, 66, 270, 271, 272, 526, 527];
        [&fixed[..], &random].concat()[self.next(21)]
    }

    fn frame(&mut self, count: usize) -> Vec<u32> {
        let mut pixels = vec![self.color()];
        let palette: Vec<u32> = (0..1 + self.next(6)).map(|_| self.color()).collect();
        let styles = 1 + self.next(8);
        let mut last = 1;
        while pixels.len() < count {
            let end = count.min(pixels.len() + self.length());
            let left = |pixels: &Vec<u32>| pixels[pixels.len() - 1];
            match self.next(styles) {
                0 => {
                    let choices = [0, left(&pixels), palette[self.next(palette.len())]];
                    pixels.resize(end.max(pixels.len()), choices[self.next(3)]);
                }
                1 => {
                    let near = last as i64 + [-129, -128, -127, -1, 0, 1, 126, 127, 128, 129][self.next(10)];
                    let near = near.max(1) as usize;
                    let (short, medium) = (1 + self.next(8), 1 + self.next(700));
                    let choices = [near, near, short, medium, 65535, 65536, 1 + self.next(pixels.len())];
                    last = pixels.len().min(choices[self.next(7)]);
                    while pixels.len() < end {
                        pixels.push(pixels[pixels.len() - last]);
                    }
                }
                2 => {
                    let base = palette[0] | 0xFF00_0000;
                    pixels.push(base);
                    while pixels.len() < end {
                        pixels.push(scaled(base, self.word(256)));
                    }
                }
                3 => {
                    while pixels.len() < end {
                        let left = left(&pixels);
                        let channel =
                            |shift: u32| ((left >> shift).wrapping_add(self.word(17)).wrapping_sub(8) & 255) << shift;
                        pixels.push([0, 8, 16, 24].map(channel).iter().sum());
                    }
                }
                4 => {
                    while pixels.len() < end {
                        pixels.push(palette[self.next(palette.len())]);
                    }
                }
                5 => {
                    while pixels.len() < end {
                        pixels.push(left(&pixels) & 0xFF00_0000 | self.word(1 << 24));
                    }
                }
                6 => {
                    for _ in 0..4 {
                        if pixels.len() < end {
                            pixels.push(self.color());
                        }
                    }
                }
                _ => {
                    while pixels.len() < end {
                        pixels.push(self.word(1 << 31) << 1 | self.word(2));
                    }
                }
            }
        }
        pixels.truncate(count);
        pixels
    }

    fn damaged(&mut self, stored: &[u8]) -> Vec<u8> {
        let mut out = stored.to_vec();
        for _ in 0..=self.next(3) {
            let limit = out.len().saturating_sub(self.next(2) * 3).max(1);
            let at = self.next(limit);
            match self.next(6) {
                0 => out[at] ^= 1 << self.next(8),
                1 => out[at] = self.next(256) as u8,
                2 => out[at] = [0, 1, 15, 16, 48, 63, 64, 128, 129, 192, 207, 255][self.next(12)],
                3 => out.insert(at, self.next(256) as u8),
                4 if out.len() > 1 => drop(out.remove(at)),
                4 => {}
                _ => {
                    out.truncate(at);
                    out.extend([0; 3]);
                }
            }
        }
        out
    }

    fn invented(&mut self) -> (Vec<u8>, usize) {
        let pixels = 1 + self.next(400);
        let mut out = (self.word(1 << 31) << 1).to_le_bytes().to_vec();
        let mut rest = pixels - 1;
        while rest > 0 && out.len() < 3000 {
            let literals = rest.min([0, 1, 2, 3, 4, 5, 9, 260][self.next(8)]);
            rest -= literals;
            let kind = self.next(4);
            let length = if rest == 0 { 0 } else { rest.min(1 + [0, 3, 8, 14, 15, 16, 40, 270, 390][self.next(9)]) };
            rest -= length;
            let copy = if length == 0 { 0 } else { kind << 6 | (length - 1).min(15) };
            out.push((literals.min(3) << 4 | copy) as u8);
            if literals > 2 {
                extend(&mut out, literals - 3);
            }
            for start in (0..literals).step_by(4) {
                let control = self.next(256);
                out.push(control as u8);
                for place in 0..4.min(literals - start) {
                    for _ in 0..=control >> (place * 2) & 3 {
                        out.push(self.next(256) as u8);
                    }
                }
            }
            if length > 0 && kind == 2 {
                out.push(if self.next(4) == 0 { 0 } else { 120 + self.next(24) as u8 });
            }
            if length > 0 && kind == 3 {
                out.extend((1 + self.word((pixels - rest - length).max(1)) as u16).to_le_bytes());
            }
            if length > 15 {
                extend(&mut out, length - 16);
            }
        }
        out.extend([0; 3]);
        (out, pixels * 4)
    }
}

fn extend(out: &mut Vec<u8>, count: usize) {
    out.extend(std::iter::repeat_n(255, count / 255));
    out.push((count % 255) as u8);
}

fn scaled(color: u32, alpha: u32) -> u32 {
    [0, 8, 16, 24].iter().map(|shift| (((color >> shift & 255) * alpha + 127) / 255) << shift).sum()
}

struct Hash(u64);

impl Hash {
    fn new() -> Self {
        Self(0xcbf2_9ce4_8422_2325)
    }

    fn add(&mut self, word: u64) {
        self.0 = (self.0 ^ word).wrapping_mul(0x100_0000_01b3);
    }

    fn bytes(&mut self, bytes: &[u8]) {
        self.add(bytes.len() as u64);
        bytes.iter().for_each(|&byte| self.add(u64::from(byte)));
    }

    fn outcome(&mut self, stored: &[u8], size: usize) {
        let mut frame = vec![7; size];
        let decoded = decode(stored, &mut frame);
        self.add(u64::from(decoded));
        if decoded {
            self.bytes(&frame);
        }
    }
}

fn answers(seed: u64) -> String {
    let mut maker = Maker::new(seed);
    let sizes = [1 + maker.next(12), 1 + maker.next(300), 1 + maker.next(5000), 60000 + maker.next(40000)];
    let count = if maker.next(100) < 1 { sizes[3] } else { sizes[maker.next(3)] };
    let frame: Vec<u8> = maker.frame(count).iter().flat_map(|pixel| pixel.to_le_bytes()).collect();
    let size = if maker.next(10) == 0 { (frame.len() - maker.next(4)).max(2) } else { frame.len() };
    let stored = encode(&frame, size).expect("a stored frame");
    let (mut input, mut output, mut decoded) = (Hash::new(), Hash::new(), Hash::new());
    input.bytes(&frame);
    output.bytes(&stored);
    decoded.outcome(&stored, size);
    if stored.len() < 400 {
        for count in 0..stored.len() {
            decoded.outcome(&stored[..count], size);
            decoded.outcome(&[&stored[..count], &[0; 3]].concat(), size);
        }
    }
    for _ in 0..if size > 100_000 { 4 } else { 40 } {
        decoded.outcome(&maker.damaged(&stored), size);
    }
    for _ in 0..40 {
        let (stream, size) = maker.invented();
        decoded.outcome(&stream, size);
        decoded.outcome(&maker.damaged(&stream), size);
    }
    format!("{seed} {:x} {} {:x} {:x}", input.0, stored.len(), output.0, decoded.0)
}

#[test]
fn random_and_damaged_frames_give_the_answers_of_swift() {
    let path = std::env::var("SWIFT_ANSWERS").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt").into());
    let recorded = std::fs::read_to_string(path).expect("the answers of Swift");
    let lines: Vec<&str> = recorded.lines().collect();
    assert!(!lines.is_empty());
    std::thread::scope(|scope| {
        for part in lines.chunks(lines.len().div_ceil(4)) {
            scope.spawn(move || {
                for line in part {
                    let seed = line.split(' ').next().and_then(|seed| seed.parse().ok()).expect("a seed");
                    assert_eq!(answers(seed), *line);
                }
            });
        }
    });
}
