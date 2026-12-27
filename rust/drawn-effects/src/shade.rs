use super::math::sin;

pub const LONGEST_CANVAS: usize = 8192;

const WHOLE: f32 = 8_388_608.0;

#[derive(Clone, Copy, Debug)]
pub struct Canvas {
    pub width: f32,
    pub height: f32,
    pub scale: f32,
}

impl Canvas {
    pub(crate) fn pixels(&self) -> Option<(usize, usize)> {
        let sides = [self.width, self.height].map(|side| (side * self.scale).round());
        let is_drawn = sides.iter().all(|side| (1.0..=LONGEST_CANVAS as f32).contains(side));
        is_drawn.then_some((sides[0] as usize, sides[1] as usize))
    }
}

#[inline]
pub fn floor(value: f32) -> f32 {
    let whole = value as i32 as f32;
    if whole > value { whole - 1.0 } else { whole }
}

#[inline]
pub fn mix(from: f32, to: f32, part: f32) -> f32 {
    from + (to - from) * part
}

#[inline]
pub fn smoothstep(low: f32, high: f32, x: f32) -> f32 {
    let t = ((x - low) / (high - low)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

#[inline]
pub fn hash(n: f32) -> f32 {
    let value = sin(n * 127.1) * 43_758.547;
    value - floor(value)
}

#[inline]
pub fn level(value: f32) -> u32 {
    let value = if value > 0.0 { value } else { 0.0 };
    let value = if value < 255.0 { value } else { 255.0 };
    let whole = value + WHOLE;
    (whole.to_bits() & 0xFF) + u32::from(value - (whole - WHOLE) >= 0.5)
}

#[inline]
pub fn byte(value: f32) -> u8 {
    level(value) as u8
}

pub struct NoiseRow {
    upper: f32,
    lower: f32,
    down: f32,
    cell: f32,
    left: [f32; 2],
    right: [f32; 2],
}

impl NoiseRow {
    pub fn new(y: f32) -> Self {
        let row = floor(y);
        let (upper, lower, down) = (row * 57.0, (row + 1.0) * 57.0, smoothstep(0.0, 1.0, y - row));
        Self { upper, lower, down, cell: f32::NAN, left: [0.0; 2], right: [0.0; 2] }
    }

    fn corners(&self, cell: f32) -> [f32; 2] {
        [hash(cell + self.upper), hash(cell + self.lower)]
    }

    pub fn at(&mut self, x: f32) -> f32 {
        let cell = floor(x);
        if cell != self.cell {
            self.left = if cell == self.cell + 1.0 { self.right } else { self.corners(cell) };
            self.right = self.corners(cell + 1.0);
            self.cell = cell;
        }
        let across = smoothstep(0.0, 1.0, x - cell);
        let [upper, lower] = [0, 1].map(|row| mix(self.left[row], self.right[row], across));
        mix(upper, lower, self.down)
    }
}
