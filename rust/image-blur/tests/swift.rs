use telegram_image_blur::Plan;

const RADII: [f64; 30] = [
    2.0,
    3.0,
    5.0,
    15.0,
    15.9,
    63.0,
    65.0,
    70.0,
    101.0,
    103.0,
    105.0,
    107.0,
    255.0,
    257.0,
    259.0,
    1023.0,
    1025.0,
    2895.0,
    2897.0,
    4095.0,
    65535.0,
    1_000_001.0,
    268_435_455.0,
    268_435_457.0,
    4_294_967_295.0,
    4_294_967_296.0,
    0.0,
    -3.0,
    f64::NAN,
    f64::INFINITY,
];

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

    fn side(&mut self, large: bool) -> usize {
        let limit = self.of(&[1, 9, 40, 300]);
        1 + self.next(limit) + if large { 900 } else { 0 }
    }
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn answer(seed: u64) -> String {
    let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let large = random.next(60) == 0;
    let (width, height) = (random.side(large), random.side(large));
    let row = width * 4 + random.of(&[0, 0, 0, 1, 3, 4, 60]);
    let extra = random.of(&[0, 0, 1, 5, 400]);
    let style = random.next(4);
    let mut pixels: Vec<u8> = (0..row * height + extra)
        .map(|index| match style {
            0 => random.next(256) as u8,
            1 => random.of(&[0, 255]),
            2 => 255,
            _ => (index / 7) as u8,
        })
        .collect();
    let input = hash(&pixels);
    let radius = if random.next(4) == 0 {
        random.of(&RADII)
    } else {
        let limit = random.of(&[12, 120, 1200]);
        random.next(limit) as f64 + 0.5
    };
    let iterations = random.of(&[1, 1, 2, 3, 0, 5, -1]);
    let (w, h) = match random.next(12) {
        0 => (row / 4 + 1, height),
        1 => (width, pixels.len() / row + 1),
        2 => (width, 0),
        _ => (width, height),
    };
    let blurred = Plan::new(radius, iterations).is_some_and(|plan| plan.apply(&mut pixels, w, h, row));
    if blurred { format!("{seed} {input:x} {:x}", hash(&pixels)) } else { format!("{seed} {input:x} nil") }
}

#[test]
fn random_pictures_give_the_answers_of_swift() {
    let path = std::env::var("SWIFT_ANSWERS").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt").into());
    let recorded = std::fs::read_to_string(path).expect("the answers of Swift");
    let lines: Vec<&str> = recorded.lines().collect();
    assert!(!lines.is_empty());
    std::thread::scope(|scope| {
        for part in lines.chunks(lines.len().div_ceil(4)) {
            scope.spawn(move || {
                for line in part {
                    let seed = line.split(' ').next().and_then(|seed| seed.parse().ok()).expect("a seed");
                    assert_eq!(answer(seed), *line);
                }
            });
        }
    });
}

#[test]
fn a_wide_window_over_several_threads_gives_the_answer_of_swift() {
    let (width, height) = (700, 1200);
    let mut random = Random(0x9E37_79B9_7F4A_7C15);
    let mut pixels: Vec<u8> = (0..width * height * 4).map(|_| random.next(256) as u8).collect();
    assert!(Plan::new(501.0, 2).is_some_and(|plan| plan.apply(&mut pixels, width, height, width * 4)));
    assert_eq!(hash(&pixels), 0x236e_b9f9_4b33_4b18);
}
