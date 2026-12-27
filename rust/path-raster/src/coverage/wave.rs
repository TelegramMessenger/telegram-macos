const WHOLE: f64 = 4_503_599_627_370_496.0;

#[derive(Clone, Copy, Debug)]
pub struct Wave<const LINES: usize> {
    pub x: [f64; LINES],
    pub cells: [u32; LINES],
    pub leaves: [f32; LINES],
    pub enters: [f32; LINES],
    pub from: usize,
    pub to: usize,
    pub winding: i32,
}

impl<const LINES: usize> Wave<LINES> {
    pub const FLAT: Self = Self {
        x: [0.0; LINES],
        cells: [0; LINES],
        leaves: [0.0; LINES],
        enters: [0.0; LINES],
        from: 0,
        to: 0,
        winding: 0,
    };

    #[inline(always)]
    pub fn fill(&mut self, x: &[f64; LINES]) {
        let floors = floors(x);
        self.x = *x;
        self.cells = cells(&floors);
        self.leaves = parts(&floors, x);
        self.enters = parts(x, &floors.map(|floor| floor + 1.0));
    }

    #[inline(always)]
    pub fn fill_short(&mut self, x: &[f64; LINES]) {
        for (line, &coordinate) in (self.from..self.to).zip(&x[self.from..self.to]) {
            let floor = coordinate as u32;
            self.x[line] = coordinate;
            self.cells[line] = floor;
            self.leaves[line] = (coordinate - f64::from(floor)) as f32;
            self.enters[line] = (f64::from(floor) + 1.0 - coordinate) as f32;
        }
    }
}

#[inline(always)]
pub fn floors<const COUNT: usize>(x: &[f64; COUNT]) -> [f64; COUNT] {
    let mut floors = *x;
    for floor in &mut floors {
        let near = *floor + WHOLE - WHOLE;
        *floor = near - if near > *floor { 1.0 } else { 0.0 };
    }
    floors
}

#[inline(always)]
pub fn cells<const COUNT: usize>(floors: &[f64; COUNT]) -> [u32; COUNT] {
    let mut cells = [0; COUNT];
    for (cell, floor) in cells.iter_mut().zip(floors) {
        *cell = (floor + WHOLE).to_bits() as u32;
    }
    cells
}

#[inline(always)]
pub fn parts<const COUNT: usize>(from: &[f64; COUNT], to: &[f64; COUNT]) -> [f32; COUNT] {
    let mut parts = [0.0; COUNT];
    for (part, (from, to)) in parts.iter_mut().zip(from.iter().zip(to)) {
        *part = (to - from) as f32;
    }
    parts
}
