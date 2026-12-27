const ROUNDS_TO_WHOLE: f64 = (1u64 << 52) as f64;

#[derive(Clone, Copy)]
pub struct Channel {
    pub shift: u32,
    most: u32,
    factor: f64,
}

impl Channel {
    pub fn new(mask: u32) -> Option<Self> {
        let shift = mask.trailing_zeros();
        let most = mask.checked_shr(shift)?;
        if most & most.wrapping_add(1) != 0 {
            return None;
        }
        Some(Self { shift, most, factor: 255.0 / f64::from(most) })
    }

    pub fn is_byte(&self) -> bool {
        self.most == 255
    }

    #[inline(always)]
    pub fn byte(&self, pixel: u32) -> u32 {
        let value = (pixel >> self.shift & self.most) as i32;
        (f64::from(value) * self.factor + ROUNDS_TO_WHOLE).to_bits() as u32 & 255
    }
}
