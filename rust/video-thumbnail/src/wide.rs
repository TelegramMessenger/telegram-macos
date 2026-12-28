use crate::average::Planes;
use crate::color::{Conversion, Mixer, Pixel, Sums, fixed};
use std::sync::LazyLock;

const WHITE: f64 = 203.0;

const ENCODED_COUNT: usize = 1 << 17;
static ENCODED: LazyLock<Box<[u8; ENCODED_COUNT]>> = LazyLock::new(|| table(encode));
static STANDARD: LazyLock<Tables> = LazyLock::new(|| Tables::new(standard_light, Gain::None));
static HYBRID_LOG_GAMMA: LazyLock<Tables> =
    LazyLock::new(|| Tables::new(hybrid_light, Gain::Luminance(table(|index| hybrid_gain(step(index)) as f32))));
static PERCEPTUAL_QUANTIZER: LazyLock<Tables> = LazyLock::new(|| {
    let light = |code| nits(code) / WHITE;
    let peaks = table(|code| {
        let peak = light(f64::from(code) / 1023.0) as f32;
        roll_off(step(peak.to_bits() >> 16), 1000.0) as f32
    });
    Tables::new(light, Gain::Brightest(peaks))
});

fn step(index: u32) -> f64 {
    f64::from(f32::from_bits((index.max(111 << 7) << 16) + (1 << 15)))
}

enum Gain {
    None,
    Brightest(Box<[f32; 1024]>),
    Luminance(Box<[f32; 1 << 16]>),
}

struct Tables {
    inputs: [Box<[[f32; 4]; 1024]>; 3],
    gain: Gain,
}

impl Tables {
    fn new(light: impl Fn(f64) -> f64, gain: Gain) -> Self {
        let lights: Vec<f64> = (0..=1023).map(|code| light(f64::from(code) / 1023.0)).collect();
        let column = |[red, green, blue, luminance]: [f64; 4]| {
            table(|code| {
                let light = lights[code as usize];
                let level = luminance * light;
                [(red * light) as f32, (green * light) as f32, (blue * light) as f32, level as f32]
            })
        };
        Self {
            inputs: [
                column([1.660491, -0.12455, -0.018151, 0.2627]),
                column([-0.587641, 1.1329, -0.100579, 0.678]),
                column([-0.07285, -0.008349, 1.11873, 0.0593]),
            ],
            gain,
        }
    }
}

fn table<T, const COUNT: usize>(value: impl Fn(u32) -> T) -> Box<[T; COUNT]> {
    let values: Vec<T> = (0..COUNT as u32).map(value).collect();
    values.try_into().unwrap_or_else(|_| unreachable!())
}

fn standard_light(code: f64) -> f64 {
    if code <= 0.04045 { code / 12.92 } else { ((code + 0.055) / 1.055).powf(2.4) }
}

fn hybrid_light(code: f64) -> f64 {
    if code <= 0.5 { code * code / 3.0 } else { (((code - 0.55991073) / 0.17883277).exp() + 0.28466892) / 12.0 }
}

fn hybrid_gain(light: f64) -> f64 {
    let boost = 500.0 / WHITE * light.powf(1.2 * 1.111f64.powf((500.0f64 / 1000.0).log2()) - 1.0);
    boost * roll_off(light * boost, 500.0)
}

fn nits(code: f64) -> f64 {
    let power = code.powf(1.0 / 78.84375);
    let above = power - 0.8359375;
    let above = if above >= 0.0 { above } else { 0.0 };
    10000.0 * (above / (18.8515625 - 18.6875 * power)).powf(1.0 / 0.1593017578125)
}

fn roll_off(light: f64, peak: f64) -> f64 {
    (1.0 + light * (WHITE / peak).powf(2.0)) / (1.0 + light)
}

fn encode(index: u32) -> u8 {
    let light = f64::from(f32::from_bits((index << 15) + (1 << 14)));
    if light.is_nan() || light <= 0.0 {
        return 0;
    }
    let code = if light <= 0.0031308 { light * 12.92 } else { 1.055 * light.powf(1.0 / 2.4) - 0.055 };
    let scaled = code * 255.0 + 0.5;
    if scaled < 255.0 { scaled as u8 } else { 255 }
}

pub fn convert(conversion: &Conversion, transfer: i64, width: usize, planes: &Planes, result: &mut [u8]) {
    let tables: &Tables = match transfer {
        3 => &PERCEPTUAL_QUANTIZER,
        4 => &HYBRID_LOG_GAMMA,
        _ => &STANDARD,
    };
    let encoded: &[u8; ENCODED_COUNT] = &ENCODED;
    let mixer = Mixer::new(conversion, 1023.0, fixed(conversion.luma_gain * conversion.base, 1023.0));
    mixer.paint(width, planes, result, |sums, pixels| tables.paint(sums, encoded, pixels));
}

impl Tables {
    #[inline(always)]
    fn paint(&self, sums: &[Sums; 4], encoded: &[u8; ENCODED_COUNT], pixels: &mut [Pixel; 4]) {
        let places = self.places(&codes(sums));
        for (pixel, [red, green, blue, _]) in pixels.iter_mut().zip(places) {
            let [blue, green, red] = [blue, green, red].map(|place| encoded[place as usize % ENCODED_COUNT]);
            *pixel = [blue, green, red, 255];
        }
    }

    fn places(&self, codes: &[[u16; 4]; 4]) -> [[u32; 4]; 4] {
        match &self.gain {
            Gain::None => self.apply(codes, |_, _| 1.0),
            Gain::Brightest(peaks) => self.apply(codes, |_, peak| peaks[peak]),
            Gain::Luminance(gains) => self.apply(codes, |level, _| gains[(level.to_bits() >> 16) as usize]),
        }
    }

    #[inline(always)]
    fn apply(&self, codes: &[[u16; 4]; 4], gain: impl Fn(f32, usize) -> f32) -> [[u32; 4]; 4] {
        let mut places = [[0; 4]; 4];
        for (places, code) in places.iter_mut().zip(codes) {
            let [blue, green, red, _] = code.map(|code| usize::from(code) % 1024);
            let [first, second, third] = [&self.inputs[0][red], &self.inputs[1][green], &self.inputs[2][blue]];
            let mut light = *first;
            for at in 0..4 {
                light[at] += second[at];
            }
            for at in 0..4 {
                light[at] += third[at];
            }
            let gain = gain(light[3], red.max(green).max(blue));
            for at in 0..4 {
                places[at] = (light[at] * gain).to_bits() >> 15;
            }
        }
        places
    }
}

fn codes(sums: &[Sums; 4]) -> [[u16; 4]; 4] {
    let mut codes = [[0; 4]; 4];
    for (code, sum) in codes.as_flattened_mut().iter_mut().zip(sums.as_flattened()) {
        *code = (sum >> 16).clamp(0, 1023) as u16;
    }
    codes
}
