use telegram_qr_writer::{Code, Correction};

const TEXTS_PER_LINE: usize = 20;
const LEVELS: [Correction; 4] = [Correction::Low, Correction::Medium, Correction::Quartile, Correction::High];
const FORMATS: u64 = 0x5412;

struct Random(u64);

impl Random {
    fn next(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % limit
    }

    fn text(&mut self) -> Vec<u8> {
        let limit = [20, 100, 400, 1300, 3000, 7100][self.next(6)];
        let length = 1 + self.next(limit);
        let kind = self.next(6);
        let mut text = Vec::new();
        while text.len() < length {
            let run = if kind < 3 { length } else { 1 + self.next(40) };
            let letters: &[u8] = match if kind < 3 { kind } else { self.next(3) } {
                0 => b"0123456789",
                1 => b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:",
                _ => &[],
            };
            for _ in 0..run {
                text.push(if letters.is_empty() { self.next(256) as u8 } else { letters[self.next(letters.len())] });
            }
        }
        text.truncate(length);
        text
    }
}

#[test]
fn same_squares_as_swift() {
    let lines: Vec<&str> = include_str!("swift.txt").lines().collect();
    assert_eq!(lines.len() * TEXTS_PER_LINE, 4000);
    let mut random = Random(4625);
    let mut seen = [[[false; 8]; 41]; 4];
    let mut refused = 0;
    for (line, expected) in lines.iter().enumerate() {
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for index in 0..TEXTS_PER_LINE {
            let level = index % 4;
            let code = Code::from_bytes(&random.text(), LEVELS[level]);
            let size = code.as_ref().map_or(0, Code::size);
            hash = (hash ^ size as u64).wrapping_mul(0x100_0000_01b3);
            let Some(code) = code else {
                refused += 1;
                continue;
            };
            for square in 0..size * size {
                hash = (hash ^ u64::from(code.is_dark(square % size, square / size))).wrapping_mul(0x100_0000_01b3);
            }
            let mask = (0..3).fold(0, |mask, bit| mask | u64::from(code.is_dark(4 - bit, 8)) << bit);
            seen[level][size / 4 - 4][(mask ^ FORMATS >> 10 & 7) as usize] = true;
        }
        assert_eq!(format!("{hash:016x}"), *expected, "line {}", line + 1);
    }
    assert!(refused > 0);
    for level in seen {
        assert!(level[1..].iter().all(|masks| masks.contains(&true)));
        assert!((0..8).all(|mask| level.iter().any(|masks| masks[mask])));
    }
}
