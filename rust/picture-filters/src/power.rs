use std::sync::LazyLock;

const LOWEST: u32 = 0x3b00_0000;
const NEAR: f64 = 1.0 / (1u64 << 30) as f64;
const UNKNOWN: [f64; 2] = [0.0, f64::NAN];

static DECODING: LazyLock<Power> = LazyLock::new(|| Power::new(2.4));
static ENCODING: LazyLock<Power> = LazyLock::new(|| Power::new(1.0 / 2.4));

pub(crate) struct Power {
    exponent: f32,
    places: Box<[[f64; 2]]>,
    steps: [f64; 4],
}

impl Power {
    pub(crate) fn new(exponent: f32) -> Self {
        let power = f64::from(exponent);
        let second = power * (power - 1.0) / 2.0;
        let places = (0..640u32)
            .map(|place| {
                let middle = f64::from(f32::from_bits(LOWEST + (place << 17) + (1 << 16)));
                [1.0 / middle, middle.powf(power)]
            })
            .collect();
        let third = second * (power - 2.0) / 3.0;
        Self { exponent, places, steps: [power, second, third, third * (power - 3.0) / 4.0] }
    }

    #[inline(always)]
    pub(crate) fn raise<const N: usize>(&self, values: &[f32; N]) -> [f32; N] {
        let (mut inverses, mut middles) = ([0.0; N], [0.0; N]);
        for lane in 0..N {
            let place = values[lane].to_bits().wrapping_sub(LOWEST) >> 17;
            [inverses[lane], middles[lane]] = *self.places.get(place as usize).unwrap_or(&UNKNOWN);
        }
        let [first, second, third, fourth] = self.steps;
        let (mut low, mut high) = ([0.0; N], [0.0; N]);
        for lane in 0..N {
            let rest = f64::from(values[lane]) * inverses[lane] - 1.0;
            let found = middles[lane] * (1.0 + rest * (first + rest * (second + rest * (third + rest * fourth))));
            low[lane] = (found * (1.0 - NEAR)) as f32;
            high[lane] = (found * (1.0 + NEAR)) as f32;
        }
        if !(0..N).fold(true, |same, lane| same & (low[lane] == high[lane])) {
            self.settle(values, &mut low, &high);
        }
        low
    }

    #[cold]
    #[inline(never)]
    fn settle(&self, values: &[f32], low: &mut [f32], high: &[f32]) {
        for (value, (low, high)) in values.iter().zip(low.iter_mut().zip(high)) {
            if low != high {
                *low = value.powf(self.exponent);
            }
        }
    }
}

pub fn srgb_decode_all<const N: usize>(values: &mut [f32; N]) {
    let mut asked = [1.0; N];
    for lane in 0..N {
        let c = values[lane];
        asked[lane] = if c <= 0.04045 { 1.0 } else { (c + 0.055) / 1.055 };
    }
    let raised = DECODING.raise(&asked);
    for lane in 0..N {
        let c = values[lane];
        values[lane] = if c <= 0.04045 { c / 12.92 } else { raised[lane] };
    }
}

pub fn srgb_encode_all<const N: usize>(values: &mut [f32; N]) {
    let mut asked = [1.0; N];
    for lane in 0..N {
        let c = values[lane];
        asked[lane] = if c <= 0.0031308 || c >= 1.0 { 1.0 } else { c };
    }
    let raised = ENCODING.raise(&asked);
    for lane in 0..N {
        let c = values[lane];
        let dark = if c <= 0.0 { 0.0 } else { 12.92 * c };
        let inside = if c <= 0.0031308 { dark } else { 1.055 * raised[lane] - 0.055 };
        values[lane] = if c >= 1.0 { 1.0 } else { inside };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{srgb_decode, srgb_encode};
    use std::array::from_fn;

    #[test]
    fn many_colors_are_the_same_as_one_by_one() {
        let all = (0..=u32::MAX).step_by(65_521);
        let mut values = (LOWEST..0x4000_0000).step_by(97).chain(all).map(f32::from_bits);
        while let Some(first) = values.next() {
            let colors: [f32; 16] = from_fn(|lane| if lane == 0 { first } else { values.next().unwrap_or(0.0) });
            let (mut decoded, mut encoded) = (colors, colors);
            srgb_decode_all(&mut decoded);
            srgb_encode_all(&mut encoded);
            assert_eq!(decoded.map(f32::to_bits), colors.map(|c| srgb_decode(c).to_bits()), "{colors:?}");
            assert_eq!(encoded.map(f32::to_bits), colors.map(|c| srgb_encode(c).to_bits()), "{colors:?}");
        }
    }

    #[test]
    fn every_exponent_of_the_editor_gives_the_bits_of_powf() {
        for exponent in [0.25, 0.49, 0.645_161_3, 1.33, 2.045, 2.222_222_3, 3.3, 4.0] {
            let power = Power::new(exponent);
            let mut values = (LOWEST..0x4000_0000).step_by(331).map(f32::from_bits);
            while let Some(first) = values.next() {
                let asked: [f32; 8] = from_fn(|lane| if lane == 0 { first } else { values.next().unwrap_or(0.0) });
                assert_eq!(
                    power.raise(&asked).map(f32::to_bits),
                    asked.map(|c| c.powf(exponent).to_bits()),
                    "{exponent}"
                );
            }
        }
    }
}
