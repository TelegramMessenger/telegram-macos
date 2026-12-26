use std::sync::LazyLock;

pub const CHUNK: usize = 32;
const STEPS: usize = 16384;

static ENCODED: LazyLock<Box<[u8; STEPS + 1]>> = LazyLock::new(|| {
    let mut table = Box::new([0; STEPS + 1]);
    for (index, value) in table.iter_mut().enumerate() {
        let light = index as f64 / STEPS as f64;
        let curved = if light <= 0.0031308 { light * 12.92 } else { 1.055 * light.powf(1.0 / 2.4) - 0.055 };
        *value = (255.0 * curved).round() as u8;
    }
    table
});

#[derive(Clone, Copy)]
pub struct Encoder(&'static [u8; STEPS + 1]);

impl Encoder {
    pub fn new() -> Self {
        Self(&ENCODED)
    }

    #[inline(always)]
    pub fn level(self, light: f32) -> u8 {
        let light = light * STEPS as f32;
        let light = if light > 0.0 { light } else { 0.0 };
        let light = if light < STEPS as f32 { light } else { STEPS as f32 };
        self.0[(light + 0.5) as usize]
    }

    pub fn linear(self, value: usize, top: usize) -> u8 {
        self.0[(value * STEPS + top / 2) / top]
    }

    #[inline(always)]
    pub fn paint(self, lights: &[[f32; CHUNK]; 3], output: &mut [[u8; 4]]) {
        let mut places = [[0u16; CHUNK]; 3];
        for (places, lights) in places.iter_mut().zip(lights) {
            for (place, light) in places.iter_mut().zip(lights) {
                let light = light * STEPS as f32;
                let light = if light > 0.0 { light } else { 0.0 };
                let light = if light < STEPS as f32 { light } else { STEPS as f32 };
                *place = (light + 0.5) as i32 as u16;
            }
        }
        let [red, green, blue] = &places;
        for (((pixel, red), green), blue) in output.iter_mut().zip(red).zip(green).zip(blue) {
            *pixel = [self.at(*blue), self.at(*green), self.at(*red), 255];
        }
    }

    #[inline(always)]
    fn at(self, place: u16) -> u8 {
        self.0[usize::from(place).min(STEPS)]
    }

    #[inline(always)]
    pub fn color(self, x: f32, y: f32, z: f32) -> [u8; 3] {
        light(x, y, z).map(|light| self.level(light))
    }
}

#[inline(always)]
pub fn light(x: f32, y: f32, z: f32) -> [f32; 3] {
    [
        3.133_856 * x - 1.6168667 * y - 0.4906146 * z,
        -0.9787684 * x + 1.9161415 * y + 0.0334540 * z,
        0.0719453 * x - 0.2289914 * y + 1.4052427 * z,
    ]
}

#[derive(Clone, Copy, PartialEq)]
pub enum LabEncoding {
    Photoshop,
    Cie,
    Icc,
    IccV4,
}

#[derive(Clone, Copy)]
pub struct Lab {
    white: u16,
    sign_bit: u16,
    step: f32,
    pub encoder: Encoder,
}

impl Lab {
    pub fn new(levels: usize, encoding: LabEncoding) -> Self {
        let is_wide = levels == 65536;
        Self {
            white: if encoding == LabEncoding::Icc && is_wide { 65280 } else { (levels - 1) as u16 },
            sign_bit: if encoding == LabEncoding::Cie { (levels / 2) as u16 } else { 0 },
            step: if encoding == LabEncoding::IccV4 && is_wide { 257.0 } else { (levels / 256) as f32 },
            encoder: Encoder::new(),
        }
    }

    #[inline(always)]
    pub fn light(&self, lightness: u16, a: u16, b: u16) -> [f32; 3] {
        let y = (f32::from(lightness.min(self.white)) * 100.0 / f32::from(self.white) + 16.0) / 116.0;
        let x = y + (f32::from(a ^ self.sign_bit) / self.step - 128.0) / 500.0;
        let z = y - (f32::from(b ^ self.sign_bit) / self.step - 128.0) / 200.0;
        [0.9642 * straight(x), straight(y), 0.8249 * straight(z)]
    }

    #[inline(always)]
    pub fn color(&self, lightness: u16, a: u16, b: u16) -> [u8; 3] {
        let [x, y, z] = self.light(lightness, a, b);
        self.encoder.color(x, y, z)
    }
}

#[inline(always)]
fn straight(value: f32) -> f32 {
    if value > 6.0 / 29.0 { value * value * value } else { (value - 4.0 / 29.0) * 108.0 / 841.0 }
}
