use telegram_theme_filter::ContentFilter;

const SATURATIONS: [f64; 11] =
    [0.0, 1.0, 0.5, -0.0, -1.0, 4.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 1e-300, 0.999_999];
const TINTS: [u32; 6] = [0, 0xff_ffff, 0xff_0000, 0xffff_ffff, 0x00_00ff, 0x01_0101];
const LARGEST: usize = isize::MAX as usize;
const START: u64 = 0xcbf2_9ce4_8422_2325;

struct Random(u64);

impl Random {
    fn next(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % limit
    }

    fn of<Value: Copy>(&mut self, values: &[Value]) -> Value {
        values[self.next(values.len())]
    }

    fn color(&mut self) -> u32 {
        (self.next(1 << 31) as u32) << 1 | self.next(2) as u32
    }
}

fn add(hash: u64, value: u32) -> u64 {
    (hash ^ u64::from(value)).wrapping_mul(0x100_0000_01b3)
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(START, |hash, &byte| add(hash, u32::from(byte)))
}

fn picture(seed: u64) -> String {
    let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let saturation =
        if random.next(3) == 0 { random.of(&SATURATIONS) } else { random.next(100_001) as f64 / 100_000.0 };
    let tint = match random.next(6) {
        0 | 1 => None,
        2 => Some(random.of(&TINTS)),
        _ => Some(random.color()),
    };
    let sides = random.of(&[[3, 3], [40, 9], [300, 20], [20, 300], [1200, 3]]);
    let (width, height) = (1 + random.next(sides[0]), 1 + random.next(sides[1]));
    let padding = random.of(&[0, 0, 0, 1, 2, 3, 4, 7, 60, 64]);
    let row = width * 4 + padding;
    let extra = random.of(&[0, 0, 1, 2, 3, 400]);
    let missing = if random.next(4) == 0 { padding } else { 0 };
    let style = random.next(6);
    let mut pixels: Vec<u8> = (0..row * height + extra - missing)
        .map(|index| match style {
            0 => random.next(256) as u8,
            1 => random.of(&[0, 255]),
            2 => 255,
            3 => u8::from(random.next(50) == 0),
            _ if index / 256 % 3 == 0 => random.next(256) as u8,
            4 => u8::from(index % 4 == 3) * 255,
            _ => 0,
        })
        .collect();
    let input = hash(&pixels);
    let (width, height, row) = match random.next(16) {
        0 => (row / 4 + 1, height, row),
        1 => (width, pixels.len() / row + 2, row),
        2 => (0, height, row),
        3 => (width, 0, row),
        4 => (LARGEST, height, LARGEST),
        5 => (width, LARGEST, row),
        6 => (width, height, width * 4 - 1),
        7 => (LARGEST / 4, 2, LARGEST),
        _ => (width, height, row),
    };
    let filter = ContentFilter::new(saturation, tint);
    filter.apply_bgra(&mut pixels, width, height, row);
    let colors = (0..64).fold(START, |hash, _| add(hash, filter.apply_rgb(random.color())));
    format!("{seed} {input:x} {:x} {colors:x}", hash(&pixels))
}

fn every_color(saturation: f64, tint: Option<u32>) -> String {
    let filter = ContentFilter::new(saturation, tint);
    let hash = (0..1 << 24).fold(START, |hash, rgb| add(hash, filter.apply_rgb(rgb)));
    format!("{saturation} {} {hash:x}", tint.map_or("none".into(), |tint| format!("{tint:x}")))
}

fn compare(path: &str, answer: impl Fn(&[&str]) -> String + Sync) {
    let recorded = std::fs::read_to_string(path).expect("the answers of Swift");
    let lines: Vec<&str> = recorded.lines().collect();
    assert!(!lines.is_empty());
    std::thread::scope(|scope| {
        for part in lines.chunks(lines.len().div_ceil(4)) {
            let answer = &answer;
            scope.spawn(move || {
                for line in part {
                    assert_eq!(answer(&line.split(' ').collect::<Vec<_>>()), *line);
                }
            });
        }
    });
}

#[test]
fn random_pictures_get_the_bytes_of_swift() {
    let path =
        std::env::var("SWIFT_PICTURES").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/pictures.txt").into());
    compare(&path, |words| picture(words[0].parse().expect("a seed")));
}

#[test]
fn every_color_gets_the_answer_of_swift() {
    compare(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/colors.txt"), |words| {
        every_color(words[0].parse().expect("a saturation"), u32::from_str_radix(words[1], 16).ok())
    });
}

#[test]
fn large_pictures_match_small_groups_of_rows() {
    let filter = ContentFilter::new(0.37, Some(0xe4_8a53));
    let (width, height) = (2049, 4097);
    for padding in [0, 7] {
        let stride = width * 4 + padding;
        let mut pixels = vec![0; stride * height - padding];
        for (index, row) in pixels.chunks_mut(stride).enumerate() {
            row[..4].copy_from_slice(&[index as u8, 120, 255, 190]);
            row[width * 4 - 4..].fill(217);
        }
        let mut expected = pixels.clone();
        for rows in expected.chunks_mut(31 * stride) {
            filter.apply_bgra(rows, width, rows.len().div_ceil(stride), stride);
        }
        filter.apply_bgra(&mut pixels, width, height, stride);
        assert!(pixels == expected, "padding {padding}");
    }
}
