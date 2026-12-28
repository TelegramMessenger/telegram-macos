use telegram_frost_mask::{eroded, mask};

const PICTURES: usize = 1000;

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn pick(&mut self, count: usize) -> usize {
        ((self.next() >> 20) % count as u64) as usize
    }

    fn picture(&mut self, width: usize, height: usize, row: usize) -> Vec<u8> {
        let mut pixels = vec![0; row * height];
        let (kind, noise) = (self.pick(4), 1 + self.pick(40));
        let (hole, half) = (self.pick(width * height), width.min(height) as i64 / 2);
        for y in 0..height {
            for x in 0..width {
                let (left, up) = (x as i64 - width as i64 / 2, y as i64 - height as i64 / 2);
                let alpha = match kind {
                    0 => self.pick(256),
                    1 => ((half * half - left * left - up * up) / 2).clamp(0, 255) as usize,
                    2 => 255 - self.pick(noise),
                    _ => usize::from(y * width + x != hole) * 255,
                };
                pixels[y * row + x * 4 + 3] = alpha as u8;
                pixels[y * row + x * 4] = 7;
            }
        }
        pixels
    }
}

#[test]
fn same_masks_as_swift() {
    let mut random = Random(4493);
    let lines: Vec<&str> = include_str!("swift.txt").lines().collect();
    assert_eq!(lines.len() * 25, PICTURES);
    let (mut solid, mut empty) = (0, 0);
    for (line, expected) in lines.iter().enumerate() {
        let mut digest = 0xcbf2_9ce4_8422_2325_u64;
        for _ in 0..25 {
            let (width, height) = (1 + random.pick(150), 1 + random.pick(150));
            let row = width * 4 + 4 * random.pick(9);
            let radius = random.pick(1600) as f64 / 100.0;
            let pixels = random.picture(width, height, row);
            let mask = mask(&pixels, width, height, row, radius).unwrap();
            solid += usize::from(mask.contains(&255));
            empty += usize::from(mask.iter().all(|value| *value == 0));
            digest =
                mask.iter().fold(digest, |digest, value| (digest ^ u64::from(*value)).wrapping_mul(0x100_0000_01b3));
        }
        assert_eq!(format!("{digest:016x}"), *expected, "line {}", line + 1);
    }
    assert!(solid > 300 && empty > 100, "{solid} {empty}");
}

#[test]
fn refuses_sizes_that_do_not_fit() {
    assert!(mask(&[0; 63], 4, 4, 16, 3.0).is_none());
    assert!(mask(&[0; 64], 5, 4, 16, 3.0).is_none());
    assert!(mask(&[], usize::MAX, 1, 16, 3.0).is_none());
    assert!(mask(&[], 1, usize::MAX, 16, 3.0).is_none());
    assert_eq!(mask(&[], 0, 0, 0, 3.0), Some(vec![]));
    assert_eq!(mask(&[9; 32], 0, 2, 16, 3.0), Some(vec![0; 32]));
    for radius in [f64::NAN, f64::INFINITY, -1.0, 1e300] {
        assert_eq!(mask(&[255; 64], 4, 4, 16, radius).unwrap().len(), 64);
    }
    assert!(eroded(Vec::new(), 10, 10, 1.0).is_empty());
    assert!(eroded(vec![255; 3], 2, 2, 1.0).is_empty());
}

#[test]
fn erosion_selects_the_lowest_value_in_the_disc() {
    let mut seed = 5u64;
    let mut random = |count| {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) % count
    };
    for (width, height, radius) in [
        (10usize, 6usize, 0.9),
        (1, 1, 1.),
        (16, 9, 1.),
        (17, 33, 1.5),
        (40, 31, 2.9),
        (50, 48, 6.75),
        (31, 70, 15.2),
        (30, 70, 15.2),
        (64, 33, 9.),
    ] {
        let reach = radius as isize;
        for gap in [1u64, 40, 400] {
            let values: Vec<_> = (0..width * height)
                .map(|_| if gap == 1 || random(gap) == 0 { random(256) as u8 } else { 255 })
                .collect();
            let actual = eroded(values.clone(), width, height, radius);
            assert_eq!(actual.len(), values.len());
            for (i, &v) in actual.iter().enumerate() {
                let mut minimum = u8::MAX;
                for dy in -reach..=reach {
                    for dx in -reach..=reach {
                        if (dx * dx + dy * dy) as f64 <= radius * radius {
                            let x = (i % width).wrapping_add_signed(dx);
                            let y = (i / width).wrapping_add_signed(dy);
                            minimum = minimum.min(if x < width && y < height { values[y * width + x] } else { 0 });
                        }
                    }
                }
                assert_eq!(v, minimum, "{width} x {height}, {radius}, pixel {i}");
            }
        }
    }
}
