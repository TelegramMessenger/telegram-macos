use crate::{BLOCK, Format, Frame};

const HALF: i32 = 1 << 15;

pub struct Matrix {
    luma: i32,
    offset: i32,
    red: i32,
    green_red: i32,
    green_blue: i32,
    blue: i32,
}

pub struct Shift {
    high: [i16; BLOCK],
    low: [u16; BLOCK],
}

#[derive(Clone, Copy)]
pub struct Light {
    high: i16,
    low: u16,
}

impl Matrix {
    pub fn new(frame: &Frame) -> Self {
        let plain = Self::scaled(frame, |value| (value * 65536.0).round() as i32);
        let base = if frame.format == Format::FullRange { 0 } else { 16 };
        Self { offset: HALF - base * plain.luma, ..plain }
    }

    pub fn wide(frame: &Frame) -> Self {
        Self::scaled(frame, |value| (value * 65536.0 * 1023.0 / 255.0).round() as i32)
    }

    fn scaled(frame: &Frame, fixed: impl Fn(f64) -> i32) -> Self {
        let (red, blue, red_weight, blue_weight): (f64, f64, f64, f64) = match frame.color.matrix {
            2 => (1.5748, 1.8556, 0.2126, 0.0722),
            3 => (1.4746, 1.8814, 0.2627, 0.0593),
            _ => (1.402, 1.772, 0.299, 0.114),
        };
        let (luma, chroma, base) = match frame.format {
            Format::FullRange => (1.0, 1.0, 0.0),
            _ => (255.0 / 219.0, 255.0 / 224.0, 16.0),
        };
        let green = 1.0 - red_weight - blue_weight;
        Self {
            luma: fixed(luma),
            offset: HALF - fixed(luma * base),
            red: fixed(red * chroma),
            green_red: fixed(red * red_weight / green * chroma),
            green_blue: fixed(blue * blue_weight / green * chroma),
            blue: fixed(blue * chroma),
        }
    }

    pub fn shift(&self, chroma: &[u8], [blue, green, red]: &mut [Shift; 3]) {
        for (index, pair) in chroma.as_chunks::<2>().0.iter().enumerate().take(BLOCK / 2) {
            let [cb, cr] = pair.map(|value| i32::from(value) - 128);
            blue.set(index, self.offset + cb * self.blue);
            green.set(index, self.offset - cb * self.green_blue - cr * self.green_red);
            red.set(index, self.offset + cr * self.red);
        }
    }

    #[inline(always)]
    pub fn levels(&self, luma: i32, cb: i32, cr: i32) -> [u32; 4] {
        let light = luma * self.luma + self.offset;
        let (cb, cr) = (cb - 128, cr - 128);
        let [red, green, blue] =
            [light + cr * self.red, light - cb * self.green_blue - cr * self.green_red, light + cb * self.blue]
                .map(|level| ((level >> 16) as i16).clamp(0, 1023) as u32);
        [red, green, blue, red.max(green).max(blue)]
    }

    #[inline(always)]
    pub fn light(&self, luma: u8) -> Light {
        let part = u32::from(luma) * (self.luma as u32 & 0xffff);
        Light { high: i16::from(luma) * (self.luma >> 16) as i16 + (part >> 16) as i16, low: part as u16 }
    }
}

impl Shift {
    pub fn new() -> Self {
        Self { high: [0; BLOCK], low: [0; BLOCK] }
    }

    #[inline(always)]
    fn set(&mut self, index: usize, value: i32) {
        for place in [index * 2, index * 2 + 1] {
            self.high[place] = (value >> 16) as i16;
            self.low[place] = value as u16;
        }
    }

    #[inline(always)]
    pub fn level(&self, x: usize, light: Light) -> i16 {
        let low = light.low.wrapping_add(self.low[x % BLOCK]);
        light.high + self.high[x % BLOCK] + i16::from(low < light.low)
    }
}
