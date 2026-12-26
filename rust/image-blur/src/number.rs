pub trait Number: Copy + Send + Sync {
    const ZERO: Self;
    fn plus(self, other: Self) -> Self;
    fn minus(self, other: Self) -> Self;
    fn times(self, count: usize) -> Self;
}

macro_rules! number {
    ($($kind:ty)*) => {$(
        impl Number for $kind {
            const ZERO: Self = 0;

            #[inline(always)]
            fn plus(self, other: Self) -> Self {
                self.wrapping_add(other)
            }

            #[inline(always)]
            fn minus(self, other: Self) -> Self {
                self.wrapping_sub(other)
            }

            #[inline(always)]
            fn times(self, count: usize) -> Self {
                self.wrapping_mul(count as Self)
            }
        }
    )*};
}

number!(u16 u32 u64);

#[inline(always)]
pub fn single_mean(area: u64) -> impl Fn(u32) -> u8 + Copy + Send + Sync {
    let inverse = 1.0 / area as f32;
    move |sum| (sum as i32 as f32 * inverse + 8_388_608.0).to_bits() as u8
}

#[inline(always)]
pub fn double_mean(area: u64) -> impl Fn(u32) -> u8 + Copy + Send + Sync {
    let inverse = 1.0 / area as f64;
    move |sum| (f64::from(sum as i32) * inverse + 4_503_599_627_370_496.0).to_bits() as u8
}

pub fn whole_mean(area: u64) -> impl Fn(u64) -> u8 + Copy + Send + Sync {
    move |sum| ((sum + area / 2) / area) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rounds_every_step(size: u64, mean: impl Fn(u32) -> u8) {
        let area = size * size;
        for value in 0..=255 {
            let first = (value * area).saturating_sub(area / 2);
            let last = (value * area + area / 2).min(255 * area);
            assert_eq!(u64::from(mean(first as u32)), value, "{size}");
            assert_eq!(u64::from(mean(last as u32)), value, "{size}");
        }
    }

    #[test]
    fn means_round_like_whole_numbers_at_every_step() {
        for size in (3..=crate::LARGEST_SINGLE_MEAN as u64).step_by(2) {
            rounds_every_step(size, single_mean(size * size));
        }
        for size in (3..=crate::LARGEST_DOUBLE_MEAN as u64).step_by(2) {
            rounds_every_step(size, double_mean(size * size));
        }
    }
}
