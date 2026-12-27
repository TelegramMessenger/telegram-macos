use crate::average::Planes;
use crate::color::{Conversion, lines};
use std::array::from_fn;
use std::sync::LazyLock;

const WHITE: f64 = 203.0;

static ENCODED: LazyLock<Vec<u8>> = LazyLock::new(|| (0..1u32 << 17).map(encode).collect());
static STANDARD: LazyLock<Tables> = LazyLock::new(|| Tables::new(0.0, standard_light, |_| 1.0));
static HYBRID_LOG_GAMMA: LazyLock<Tables> = LazyLock::new(|| Tables::new(0.0, hybrid_light, hybrid_gain));
static PERCEPTUAL_QUANTIZER: LazyLock<Tables> =
    LazyLock::new(|| Tables::new(1.0, |code| nits(code) / WHITE, |light| roll_off(light, 1000.0)));

struct Tables {
    inputs: [Vec<[f32; 4]>; 3],
    peaks: Vec<f32>,
    gains: Vec<f32>,
}

impl Tables {
    fn new(peak_share: f64, light: impl Fn(f64) -> f64, gain: impl Fn(f64) -> f64) -> Self {
        let lights: Vec<f64> = (0..=1023).map(|code| light(f64::from(code) / 1023.0)).collect();
        let column = |[red, green, blue, luminance]: [f64; 4]| {
            lights
                .iter()
                .map(|&light| {
                    let level = luminance * (1.0 - peak_share) * light;
                    [(red * light) as f32, (green * light) as f32, (blue * light) as f32, level as f32]
                })
                .collect()
        };
        Self {
            inputs: [
                column([1.660491, -0.12455, -0.018151, 0.2627]),
                column([-0.587641, 1.1329, -0.100579, 0.678]),
                column([-0.07285, -0.008349, 1.11873, 0.0593]),
            ],
            peaks: lights.iter().map(|&light| (light * peak_share) as f32).collect(),
            gains: (0..1u32 << 16)
                .map(|high| gain(f64::from(f32::from_bits((high.max(111 << 7) << 16) + (1 << 15)))) as f32)
                .collect(),
        }
    }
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
    let encoded: &[u8] = &ENCODED;
    let fixed = |value: f64| (value * 65536.0 * 1023.0 / 255.0).round() as i64;
    let scale = fixed(conversion.luma_gain);
    let offset = 32768 - fixed(conversion.luma_gain * conversion.base);
    let [red, green_red, green_blue, blue] = conversion.factors().map(fixed);
    let code = |value: i64| (value >> 16).clamp(0, 1023) as usize;
    for ((line, luma), chroma) in lines(width, planes, result) {
        for ((pixels, luma), pair) in line.chunks_mut(8).zip(luma.chunks(2)).zip(chroma.as_chunks::<2>().0) {
            let (cb, cr) = (i64::from(pair[0]) - 128, i64::from(pair[1]) - 128);
            let shifts = [offset + cr * red, offset - cb * green_blue - cr * green_red, offset + cb * blue];
            for (pixel, &luma) in pixels.as_chunks_mut::<4>().0.iter_mut().zip(luma) {
                let codes = shifts.map(|shift| code(i64::from(luma) * scale + shift));
                let [first, second, third] = from_fn(|channel| tables.inputs[channel][codes[channel]]);
                let mut light: [f32; 4] = from_fn(|at| first[at] + second[at] + third[at]);
                let level = light[3] + tables.peaks[codes[0].max(codes[1]).max(codes[2])];
                let gain = tables.gains[(level.to_bits() >> 16) as usize];
                for value in &mut light {
                    *value *= gain;
                }
                for (byte, value) in pixel.iter_mut().zip([light[2], light[1], light[0]]) {
                    *byte = encoded[(value.to_bits() >> 15) as usize];
                }
            }
        }
    }
}
