use telegram_call_pixels::{Frame, Order, Plane, Size, Turn};

const START: u64 = 0xcbf2_9ce4_8422_2325;
const HALF_TURN: f32 = f32::from_bits(0x4049_0FDA);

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

    fn side(&mut self) -> usize {
        let limit = self.of(&[2, 9, 40, 140]);
        1 + self.next(limit)
    }

    fn plane(&mut self, size: Size, damage: usize) -> (Vec<u8>, usize) {
        let stride = size.width + self.of(&[0, 0, 1, 3, 16, 61]);
        let whole = stride * (size.height - 1) + size.width;
        let count = whole + self.of(&[0, 0, 1, 500]);
        let style = self.next(6);
        let count = match damage {
            0 => count - 1 - self.next(count),
            1 => whole - 1,
            _ => count,
        };
        let bytes = (0..count)
            .map(|index| match style {
                0 | 1 => self.next(256) as u8,
                2 => self.of(&[0, 255]),
                3 => 255,
                4 => 0,
                _ => (index / 3) as u8,
            })
            .collect();
        let stride = match damage {
            2 => size.width - 1,
            3 => 1 << 31,
            4 if size.height == 1 => i32::MAX as usize,
            _ => stride,
        };
        (bytes, stride)
    }
}

fn hash(value: u64, bytes: &[u8]) -> u64 {
    bytes.iter().fold(value, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn answer(seed: u64) -> String {
    let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let (mut width, mut height) = (random.side(), random.side());
    match random.next(24) {
        0 => width += random.next(3000),
        1 => height += random.next(3000),
        2 => (width, height) = (width + 300, height + 200),
        _ => {}
    }
    let whole = Size { width, height };
    let chroma = Size { width: width.div_ceil(2), height: height.div_ceil(2) };
    let damaged = if random.next(6) == 0 { random.next(3) } else { 3 };
    let planes = [whole, chroma, chroma].into_iter().enumerate().map(|(index, size)| {
        let damage = if index == damaged { random.next(5) } else { 5 };
        random.plane(size, damage)
    });
    let planes: Vec<(Vec<u8>, usize)> = planes.collect();
    let angle = if random.next(16) == 0 {
        let near = [HALF_TURN.next_up(), (HALF_TURN / 2.0).next_down()];
        random.of(&[-0.0, 1.0, f32::NAN, f32::INFINITY, -HALF_TURN, HALF_TURN * 2.0, near[0], near[1]])
    } else {
        random.of(&[0.0, HALF_TURN / 2.0, HALF_TURN, HALF_TURN * 3.0 / 2.0])
    };
    let mirrors = [random.next(3) == 0, random.next(3) == 0];
    let order = random.of(&[Order::Bgra, Order::Rgba]);
    let (width, height) = match random.next(16) {
        0..=3 => (width, height),
        4 | 5 => (width.div_ceil(2), height.div_ceil(2)),
        6 => ((width / 4).max(1), (height / 4).max(1)),
        7 => (width, 1 + random.next(height)),
        8 => (1 + random.next(width), height),
        9 => random.of(&[(0, 1), (1, 0), (width + 1, 1), (1, height + 1)]),
        10 => (width - width / 3, height - height / 3),
        _ => (1 + random.next(width), 1 + random.next(height)),
    };
    let size = Size { width, height };
    let input = planes.iter().fold(START, |value, (bytes, _)| hash(value, bytes));
    let [y, u, v] = std::array::from_fn(|at| Plane { bytes: &planes[at].0, stride: planes[at].1 });
    let picture = Frame::new(whole, y, u, v).zip(Turn::new(angle, mirrors[0], mirrors[1])).and_then(|(frame, turn)| {
        let mut picture = vec![7; size.bytes()];
        frame.paint(size, turn, order, &mut picture).then(|| (turn.turned(size), picture))
    });
    match picture {
        Some((size, bytes)) => format!("{seed} {input:x} {}x{} {:x}", size.width, size.height, hash(START, &bytes)),
        None => format!("{seed} {input:x} nil"),
    }
}

#[test]
fn random_frames_give_the_answers_of_swift() {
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
