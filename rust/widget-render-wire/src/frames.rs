#[derive(Default)]
pub struct ClientFrames {
    slots: [Option<(usize, usize)>; 4],
    last: i64,
    displayed: Option<usize>,
}

#[derive(Debug, PartialEq)]
pub struct Geometry {
    pub scale: f64,
    pub top: f64,
    pub height: f64,
    pub shown: [f64; 2],
    pub surface: [f64; 2],
}

impl ClientFrames {
    pub fn reset(&mut self) {
        self.slots.fill(None);
        self.displayed = None;
    }

    pub fn last_frame(&self) -> i64 {
        self.last
    }
    pub fn displayed_slot(&self) -> Option<usize> {
        self.displayed
    }

    pub fn register(&mut self, slot: usize, width: usize, height: usize, stride: usize, allocation: usize) -> bool {
        let Some(entry) = self.slots.get_mut(slot) else { return false };
        if !(1..=16384).contains(&width)
            || !(1..=16384).contains(&height)
            || !(width * 4..=width * 4 + 4096).contains(&stride)
            || allocation > 256 << 20
            || !(stride * height..=stride * height + 16384).contains(&allocation)
        {
            return false;
        }
        *entry = Some((width, height));
        true
    }

    pub fn accept(
        &mut self,
        number: i64,
        slot: usize,
        width: f64,
        height: f64,
        top: f64,
        sizes: i64,
    ) -> Option<Geometry> {
        if number <= self.last
            || sizes < 0
            || !(1.0..=4096.0).contains(&width)
            || height <= 0.0
            || height > 16384.0
            || !(0.0..height).contains(&top)
        {
            return None;
        }
        let (w, h) = (*self.slots.get(slot)?)?;
        let scale = (w as f64 / width).clamp(1.0, 4.0);
        let surface = [w as f64 / scale, h as f64 / scale];
        let shown = [width.min(surface[0]), (height - top).min(surface[1])];
        self.last = number;
        self.displayed = Some(slot);
        Some(Geometry { scale, top, height, shown, surface })
    }
}
