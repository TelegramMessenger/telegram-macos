use crate::math::swift_max_f32;

pub const LANES: usize = 4;

pub trait Exponent {
    const IS_NEAR: bool;
    const UNIT: f32;

    fn power(value: f32) -> f32;
}

pub struct Exact;

impl Exponent for Exact {
    const IS_NEAR: bool = false;
    const UNIT: f32 = 1.0;

    #[inline(always)]
    fn power(value: f32) -> f32 {
        value.exp()
    }
}

pub struct Near;

impl Exponent for Near {
    const IS_NEAR: bool = true;
    const UNIT: f32 = std::f32::consts::LOG2_E;

    #[inline(always)]
    fn power(value: f32) -> f32 {
        near_power(value)
    }
}

#[allow(clippy::approx_constant)]
#[inline(always)]
pub fn near_power(value: f32) -> f32 {
    let x = swift_max_f32(value, -100.0);
    let z = x + 12_582_912.0;
    let f = x - (z - 12_582_912.0);
    let part = 1.0 + f * (0.693_147 + f * (0.240_222_42 + f * (0.055_507_336 + f * (0.009_671_513 + f * 0.001_326_472_7))));
    part * f32::from_bits((z.to_bits() << 23).wrapping_add(0x3f80_0000))
}

#[inline(always)]
fn near_byte(value: f32) -> (u32, f32) {
    let u = value * 255.0;
    let z = u + 8_388_608.0;
    (z.to_bits() & 255, (u - (z - 8_388_608.0)).abs())
}

#[inline(always)]
pub fn near_pixel(red: f32, green: f32, blue: f32, alpha: f32, margin: f32) -> (u32, u32) {
    let (b, b_rest) = near_byte(blue);
    let (g, g_rest) = near_byte(green);
    let (r, r_rest) = near_byte(red);
    let (a, a_rest) = near_byte(alpha);
    let rest = swift_max_f32(swift_max_f32(b_rest, g_rest), swift_max_f32(r_rest, a_rest));
    (b | g << 8 | r << 16 | a << 24, u32::from(!(rest <= 0.5 - margin)))
}

#[cfg(test)]
mod tests {
    use super::{Exponent, Near};

    #[test]
    fn near_power_stays_within_its_error() {
        for bits in (0..=60_f32.to_bits()).step_by(1009) {
            let value = -f32::from_bits(bits);
            let exact = f64::from(value).exp();
            let error = (f64::from(Near::power(value * Near::UNIT)) - exact).abs() / exact;
            assert!(error <= 1.6e-7 - 1.2e-7 * f64::from(value), "{value}");
        }
    }
}
