use crate::BLOCK;
use crate::matrix::Matrix;
use std::sync::OnceLock;

const WHITE: f64 = 203.0;
const LEVELS: usize = 1024;
const DARKEST: u32 = 111 << 7;
const LIGHTS: usize = 1 << 12;
const CODES: usize = 1 << 16;
const MOST_KNOWN: usize = 1 << 16;
const STEP: usize = 8;
const IS_KNOWN: u32 = 1 << 24;

type Light = [f32; 4];

enum Gain {
    None,
    Luminance(Box<[f32; LIGHTS]>),
    Brightest(Box<[f32; LEVELS]>),
}

pub struct Tables {
    reds: Box<[Light; LEVELS]>,
    greens: Box<[Light; LEVELS]>,
    blues: Box<[Light; LEVELS]>,
    gain: Gain,
}

pub struct Known {
    pixels: Vec<u64>,
    colors: [u32; BLOCK],
    places: [u16; BLOCK],
    new: [u32; BLOCK],
    levels: [[u32; 4]; BLOCK],
    dense: bool,
}

impl Tables {
    pub fn of(transfer: i64) -> &'static Self {
        static STANDARD: OnceLock<Tables> = OnceLock::new();
        static HYBRID_LOG_GAMMA: OnceLock<Tables> = OnceLock::new();
        static PERCEPTUAL_QUANTIZER: OnceLock<Tables> = OnceLock::new();
        match transfer {
            3 => PERCEPTUAL_QUANTIZER.get_or_init(|| {
                let light = |code| nits(code) / WHITE;
                let gain = |level| {
                    let peak = light(f64::from(level as u32) / 1023.0) as f32;
                    roll_off(step(peak.to_bits() >> 16), 1000.0) as f32
                };
                Self::new(light, Gain::Brightest(table(gain)))
            }),
            4 => HYBRID_LOG_GAMMA.get_or_init(|| {
                let power = 1.2 * 1.111_f64.powf((500.0_f64 / 1000.0).log2()) - 1.0;
                let gain = |index| {
                    let light = step(DARKEST + index as u32);
                    let boost = 500.0 / WHITE * light.powf(power);
                    (boost * roll_off(light * boost, 500.0)) as f32
                };
                Self::new(hybrid_light, Gain::Luminance(table(gain)))
            }),
            _ => STANDARD.get_or_init(|| Self::new(standard_light, Gain::None)),
        }
    }

    fn new(light: impl Fn(f64) -> f64, gain: Gain) -> Self {
        let column = |weights: [f64; 4]| {
            table(|level| {
                let light = light(level as f64 / 1023.0);
                weights.map(|weight| (weight * light) as f32)
            })
        };
        Self {
            reds: column([1.660491, -0.12455, -0.018151, 0.2627]),
            greens: column([-0.587641, 1.1329, -0.100579, 0.678]),
            blues: column([-0.07285, -0.008349, 1.11873, 0.0593]),
            gain,
        }
    }

    fn codes(&self, levels: &mut [[u32; 4]]) {
        match &self.gain {
            Gain::None => self.fill(levels, |_, _| 1.0),
            Gain::Luminance(gains) => self
                .fill(levels, |light, _| gains[(light[3].to_bits() >> 16).saturating_sub(DARKEST) as usize % LIGHTS]),
            Gain::Brightest(gains) => self.fill(levels, |_, brightest| gains[brightest]),
        }
    }

    #[inline(always)]
    fn fill(&self, levels: &mut [[u32; 4]], gain: impl Fn(&Light, usize) -> f32) {
        for levels in levels {
            let [red, green, blue, brightest] = levels.map(|level| level as usize % LEVELS);
            let (red, green, blue) = (&self.reds[red], &self.greens[green], &self.blues[blue]);
            let light: Light = std::array::from_fn(|part| red[part] + green[part] + blue[part]);
            let gain = gain(&light, brightest);
            *levels = light.map(|light| (light * gain).max(0.0).to_bits() >> 15);
        }
    }
}

impl Known {
    pub fn new(count: usize) -> Box<Self> {
        Box::new(Self {
            pixels: vec![0; count.next_power_of_two().min(MOST_KNOWN)],
            colors: [0; BLOCK],
            places: [0; BLOCK],
            new: [0; BLOCK],
            levels: [[0; 4]; BLOCK],
            dense: false,
        })
    }

    pub fn color(&mut self, chroma: &[u8]) {
        for (colors, pair) in self.colors.as_chunks_mut::<2>().0.iter_mut().zip(chroma.as_chunks::<2>().0) {
            let [cb, cr] = pair.map(u32::from);
            let color = IS_KNOWN | (cb & 15) << 8 | (cr & 15) << 12 | (cb >> 4) << 16 | (cr >> 4) << 20;
            *colors = [color, color];
        }
    }

    pub fn paint(&mut self, tables: &Tables, matrix: &Matrix, luma: &[u8], target: &mut [[u8; 4]]) {
        static CODE: OnceLock<Box<[u8; CODES]>> = OnceLock::new();
        let len = luma.len().min(target.len()).min(BLOCK);
        let last = self.pixels.len() - 1;
        let mut count = 0;
        let Self { pixels, colors, places, new, levels, dense } = &mut *self;
        if *dense {
            let mut look = |x: usize, color: u32, y: u8, dst: &mut [u8; 4]| {
                let key = color | u32::from(y);
                let pixel = pixels[key as usize & last];
                *dst = (pixel as u32).to_le_bytes();
                places[count % BLOCK] = x as u16;
                new[count % BLOCK] = key;
                count += usize::from((pixel >> 32) as u32 != key);
            };
            let (target_steps, target_rest) = target[..len].as_chunks_mut::<STEP>();
            let (luma_steps, luma_rest) = luma[..len].as_chunks::<STEP>();
            let (color_steps, color_rest) = colors[..len].as_chunks::<STEP>();
            let done = target_steps.len() * STEP;
            for (index, ((cs, ys), dsts)) in color_steps.iter().zip(luma_steps).zip(target_steps).enumerate() {
                let base = index * STEP;
                for part in 0..STEP {
                    look(base + part, cs[part], ys[part], &mut dsts[part]);
                }
            }
            for (offset, ((&c, &y), dst)) in color_rest.iter().zip(luma_rest).zip(target_rest).enumerate() {
                look(done + offset, c, y, dst);
            }
        } else {
            for (x, ((&color, &y), dst)) in colors[..len].iter().zip(&luma[..len]).zip(&mut target[..len]).enumerate() {
                let key = color | u32::from(y);
                let pixel = pixels[key as usize & last];
                if (pixel >> 32) as u32 == key {
                    *dst = (pixel as u32).to_le_bytes();
                } else {
                    places[count % BLOCK] = x as u16;
                    new[count % BLOCK] = key;
                    count += 1;
                }
            }
        }
        *dense = count * 8 >= len;
        if count == 0 {
            return;
        }
        let (places, keys) = (&places[..count], &new[..count]);
        let levels = &mut levels[..count];
        for (levels, key) in levels.iter_mut().zip(keys) {
            let cb = key >> 8 & 15 | key >> 12 & 0xf0;
            let cr = key >> 12 & 15 | key >> 16 & 0xf0;
            *levels = matrix.levels((key & 255) as i32, cb as i32, cr as i32);
        }
        tables.codes(levels);
        let code: &[u8; CODES] = CODE.get_or_init(|| table(encoded));
        for ((codes, key), place) in levels.iter().zip(keys).zip(places) {
            let [red, green, blue, _] = codes.map(|index| u32::from(code[index as usize % CODES]));
            let pixel = 255 << 24 | red << 16 | green << 8 | blue;
            pixels[*key as usize & last] = u64::from(*key) << 32 | u64::from(pixel);
            target[usize::from(*place)] = pixel.to_le_bytes();
        }
    }
}

fn table<T, const COUNT: usize>(value: impl Fn(usize) -> T) -> Box<[T; COUNT]> {
    let values: Box<[T]> = (0..COUNT).map(value).collect();
    values.try_into().unwrap_or_else(|_| unreachable!())
}

fn step(index: u32) -> f64 {
    f64::from(f32::from_bits(index.max(DARKEST) << 16 | 1 << 15))
}

fn standard_light(code: f64) -> f64 {
    if code <= 0.04045 { code / 12.92 } else { ((code + 0.055) / 1.055).powf(2.4) }
}

fn hybrid_light(code: f64) -> f64 {
    if code <= 0.5 { code * code / 3.0 } else { (((code - 0.55991073) / 0.17883277).exp() + 0.28466892) / 12.0 }
}

fn nits(code: f64) -> f64 {
    let power = code.powf(1.0 / 78.84375);
    10000.0 * ((power - 0.8359375).max(0.0) / (18.8515625 - 18.6875 * power)).powf(1.0 / 0.1593017578125)
}

fn roll_off(light: f64, peak: f64) -> f64 {
    (1.0 + light * (WHITE / peak).powf(2.0)) / (1.0 + light)
}

fn encoded(index: usize) -> u8 {
    let light = f64::from(f32::from_bits((index << 15 | 1 << 14) as u32));
    if light >= 1.0 {
        return 255;
    }
    let code = if light <= 0.0031308 { light * 12.92 } else { 1.055 * light.powf(1.0 / 2.4) - 0.055 };
    (code * 255.0 + 0.5) as u8
}
