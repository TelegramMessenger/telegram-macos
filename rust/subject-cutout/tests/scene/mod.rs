pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    pub fn next(&mut self, limit: i64) -> i64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as i64 % limit
    }

    fn of(&mut self, values: &[i64]) -> i64 {
        values[self.next(values.len() as i64) as usize]
    }
}

pub struct Look {
    pub noise: i64,
    pub slope: i64,
    pub levels: i64,
    pub spots: i64,
    pub fade: i64,
}

pub struct Scene {
    pub pixels: Vec<u8>,
    pub width: usize,
    pub height: usize,
    pub row_bytes: usize,
    pub is_bgra: bool,
    pub point: Option<(f64, f64)>,
}

impl Scene {
    pub fn of(seed: u64, larger: i64) -> Self {
        let mut random = Random::new(seed);
        let mut side = |limits: &[i64]| {
            let limit = random.of(limits) * larger;
            8 + random.next(limit)
        };
        let (width, height) = (side(&[40, 90, 160, 160]), side(&[40, 90, 160, 160]));
        let look = Look {
            noise: random.of(&[0, 1, 4, 12, 40]),
            slope: random.of(&[0, 30, 90, 200]),
            levels: random.of(&[1, 1, 1, 48]),
            spots: random.next(6),
            fade: random.of(&[0, 0, 0, 6]),
        };
        let mut scene = Self::drawn(width, height, random.of(&[0, 0, 4, 20]), &look, &mut random);
        scene.is_bgra = random.next(2) == 1;
        if random.next(3) == 0 {
            scene.point = Some((random.next(1001) as f64 / 1000.0, random.next(1001) as f64 / 1000.0));
        }
        scene
    }

    pub fn drawn(width: i64, height: i64, padding: i64, look: &Look, random: &mut Random) -> Self {
        let long = width.max(height);
        let ground = [random.next(256), random.next(256), random.next(256)];
        let across = [random.next(256) - 128, random.next(256) - 128, random.next(256) - 128];
        let down = [random.next(256) - 128, random.next(256) - 128, random.next(256) - 128];
        let spots: Vec<[i64; 7]> = (0..look.spots)
            .map(|_| {
                let place = [width / 8 + random.next(width * 3 / 4 + 1), height / 8 + random.next(height * 3 / 4 + 1)];
                let size = [1 + long / 24 + random.next(long / 5 + 1), 1 + long / 24 + random.next(long / 5 + 1)];
                [place[0], place[1], size[0], size[1], random.next(256), random.next(256), random.next(256)]
            })
            .collect();
        let row_bytes = width * 4 + padding;
        let mut pixels = vec![77; (row_bytes * height) as usize];
        for y in 0..height {
            for x in 0..width {
                let spot = spots.iter().rev().find(|spot| {
                    let (dx, dy) = ((x - spot[0]) * spot[3], (y - spot[1]) * spot[2]);
                    dx * dx + dy * dy <= spot[2] * spot[2] * spot[3] * spot[3]
                });
                let (dx, dy) = (2 * x - width, 2 * y - height);
                let opacity = if look.fade == 0 {
                    255
                } else {
                    (255 - (dx * dx + dy * dy) * look.fade * 32 / (long * long)).max(0)
                };
                let target = (y * row_bytes + x * 4) as usize;
                for channel in 0..3 {
                    let slope = (across[channel] * x / width + down[channel] * y / height) * look.slope / 100;
                    let color =
                        spot.map_or(ground[channel] + slope, |spot| spot[4 + channel] - (y - spot[1]) * 40 / long);
                    let noise = random.next(look.noise * 2 + 1) - look.noise;
                    let color = (color + noise).clamp(0, 255) / look.levels * look.levels;
                    pixels[target + channel] = (color * opacity / 255) as u8;
                }
                pixels[target + 3] = opacity as u8;
            }
        }
        let [width, height, row_bytes] = [width, height, row_bytes].map(|value| value as usize);
        Self { pixels, width, height, row_bytes, is_bgra: false, point: None }
    }
}

pub fn hash(bytes: impl IntoIterator<Item = u8>) -> u64 {
    bytes.into_iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}
