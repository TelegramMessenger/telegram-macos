use super::button::{Caption, STATES, Track, draw_track};
use super::grains::{Dust, draw_grains};
use super::picture::{Image, Picture};
use super::rain::Rain;
use super::shade::Canvas;

pub struct Random(pub u64);

impl Random {
    pub fn next(&mut self, limit: u64) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) % limit) as usize
    }

    fn part(&mut self, from: f32, to: f32) -> f32 {
        from + (to - from) * (self.next(4097) as f32 / 4096.0)
    }

    pub fn bytes(&mut self, count: usize) -> Vec<u8> {
        (0..count).map(|_| self.next(256) as u8).collect()
    }
}

pub struct Hash(u64);

impl Default for Hash {
    fn default() -> Self {
        Self(0xCBF2_9CE4_8422_2325)
    }
}

impl Hash {
    fn add(&mut self, value: u64) {
        self.0 = (self.0 ^ value).wrapping_mul(0x100_0000_01B3);
    }

    fn add_image(&mut self, image: Option<&Image>) {
        let (width, height) = image.map_or((0, 0), |image| (image.width, image.height));
        self.add(width as u64);
        self.add(height as u64);
        image.iter().flat_map(|image| &image.pixels).for_each(|level| self.add(u64::from(*level)));
    }

    pub fn line(&self, kind: &str) -> String {
        format!("{kind} {:016x}", self.0)
    }
}

pub fn textures(random: &mut Random) -> Rain {
    let (symbols, noise) = (16 << random.next(4), 16 << random.next(3));
    let (letters, waves) = (random.bytes(symbols * symbols * 4), random.bytes(noise * noise * 4));
    let pictures = Picture::new(symbols, symbols, &letters).zip(Picture::new(noise, noise, &waves));
    pictures.and_then(|(letters, waves)| Rain::new(letters, waves)).expect("two square textures")
}

pub fn rain(random: &mut Random, hash: &mut Hash) {
    let mut rain = textures(random);
    for _ in 0..3 {
        let (width, height) = (1 + random.next(90), 1 + random.next(90));
        let start = random.next(40_000);
        for step in 0..3 {
            hash.add_image(rain.draw(width, height, (start + step) as f32 * 0.025).as_ref());
        }
    }
}

pub fn button(random: &mut Random, hashes: &mut [Hash; 2]) {
    let scale = [1.0, 1.25, 1.5, 2.0][random.next(4)];
    let (width, height) = ((30 + random.next(300)) as f32, (10 + random.next(50)) as f32);
    let (progress, time) = ([0.0, 0.01, 0.4, 0.95, 1.0][random.next(5)], random.part(0.0, 40.0));
    let is_reduced = random.next(8) == 0;
    let mut states = vec![[0.0f32; 4]; STATES];
    states[0] = [random.part(0.0, width), time, progress, f32::from(u8::from(is_reduced))];
    let growing = random.next(3) as u64 * 60;
    for state in &mut states[122..] {
        if (random.next(120) as u64) < growing {
            *state = [time - random.part(0.0, 0.5), 1.0, 0.0, 0.0];
        }
    }
    let color = [random.part(0.0, 1.0), random.part(0.0, 1.0), random.part(0.0, 1.0)];
    let (columns, rows, is_written) = (1 + random.next(80), 1 + random.next(20), random.next(4) > 0);
    let mut letters = random.bytes(columns * rows * 4);
    for pixel in letters.as_chunks_mut::<4>().0 {
        let level = if pixel[3] < 128 { 0 } else { pixel[3] };
        *pixel = [level; 4];
    }
    let (left, bottom) = (random.part(-10.0, width), random.part(-4.0, height));
    let (wide, high) = (random.part(0.0, width), random.part(0.0, height));
    let phase = random.part(0.0, 1.6);
    let caption = Picture::new(columns, rows, &letters).map(|picture| Caption {
        picture,
        left,
        bottom,
        width: wide,
        height: high,
    });
    let canvas = Canvas { width, height: height + 48.0, scale };
    let caption = caption.filter(|_| is_written);
    let track = draw_track(&Track { states: &states, color, canvas, time: phase, caption });
    let (origin, count) = ([random.part(-20.0, 20.0), random.part(-20.0, 20.0)], random.next(200));
    let grains = (0..count).map(|_| {
        let (x, y) = (random.part(-10.0, width), random.part(-10.0, height + 48.0));
        let (radius, alpha, shade) = (random.part(-0.1, 6.0), random.part(-0.2, 1.0), random.part(0.0, 1.0));
        [x, y, radius, alpha, shade, 0.0, 0.0, 0.0]
    });
    let grains = grains.collect::<Vec<_>>();
    let grains = draw_grains(&Dust { grains: &grains, background: color[0], canvas, origin });
    hashes[0].add_image(track.as_ref());
    hashes[1].add_image(grains.as_ref().map(|grains| &grains.image));
    let place = grains.map_or([0, 0], |grains| [grains.left, grains.top]);
    place.iter().for_each(|place| hashes[1].add(*place as u64));
}
