use std::f32::consts::SQRT_2;

pub const STEPS: [(isize, isize, f32); 8] = [
    (1, 0, 1.0),
    (0, 1, 1.0),
    (1, 1, SQRT_2),
    (-1, 1, SQRT_2),
    (-1, 0, 1.0),
    (0, -1, 1.0),
    (-1, -1, SQRT_2),
    (1, -1, SQRT_2),
];
const STRAIGHT: [usize; 4] = [0, 1, 4, 5];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Grid {
    pub width: usize,
    pub height: usize,
}

pub struct Regions {
    pub labels: Vec<u32>,
    places: Vec<u32>,
    starts: Vec<usize>,
}

impl Regions {
    pub fn count(&self) -> usize {
        self.starts.len() - 1
    }

    pub fn places(&self, region: usize) -> &[u32] {
        &self.places[self.starts[region]..self.starts[region + 1]]
    }

    pub fn iter(&self) -> impl Iterator<Item = &[u32]> {
        (0..self.count()).map(|region| self.places(region))
    }
}

impl Grid {
    pub fn count(self) -> usize {
        self.width * self.height
    }

    pub fn index(self, x: isize, y: isize) -> Option<usize> {
        let (x, y) = (usize::try_from(x).ok()?, usize::try_from(y).ok()?);
        (x < self.width && y < self.height).then(|| y * self.width + x)
    }

    pub fn place(self, index: usize) -> (isize, isize) {
        ((index % self.width) as isize, (index / self.width) as isize)
    }

    pub fn is_edge(self, index: usize) -> bool {
        let (x, y) = (index % self.width, index / self.width);
        x == 0 || y == 0 || x == self.width - 1 || y == self.height - 1
    }

    pub fn offsets(self) -> [isize; 8] {
        STEPS.map(|(x, y, _)| y * self.width as isize + x)
    }

    pub fn open_directions(self) -> Vec<u8> {
        let closed = |is_outside: fn(isize, isize) -> bool| {
            STEPS
                .iter()
                .enumerate()
                .filter(|(_, step)| is_outside(step.0, step.1))
                .fold(0, |bits, (at, _)| bits | 1 << at)
        };
        let (up, down, left, right): (u8, u8, u8, u8) =
            (closed(|_, y| y < 0), closed(|_, y| y > 0), closed(|x, _| x < 0), closed(|x, _| x > 0));
        let mut open = vec![255; self.count()];
        for row in open.chunks_exact_mut(self.width) {
            row[0] &= !left;
            row[self.width - 1] &= !right;
        }
        open[..self.width].iter_mut().for_each(|bits| *bits &= !up);
        open[self.count() - self.width..].iter_mut().for_each(|bits| *bits &= !down);
        open
    }

    pub fn regions<Value: PartialEq + Copy>(self, open: &[u8], values: &[Value]) -> Regions {
        let offsets = self.offsets();
        let straight = STRAIGHT.map(|direction| (1 << direction, offsets[direction]));
        let mut labels = vec![u32::MAX; self.count()];
        let mut places: Vec<u32> = Vec::with_capacity(self.count());
        let mut starts = Vec::new();
        for start in 0..self.count() {
            if labels[start] != u32::MAX {
                continue;
            }
            let (value, label) = (values[start], starts.len() as u32);
            let mut next = places.len();
            starts.push(next);
            places.push(start as u32);
            labels[start] = label;
            while next < places.len() {
                let index = places[next] as usize;
                let directions = open[index];
                for (bit, offset) in straight {
                    if directions & bit == 0 {
                        continue;
                    }
                    let other = index.wrapping_add_signed(offset);
                    if labels[other] == u32::MAX && values[other] == value {
                        labels[other] = label;
                        places.push(other as u32);
                    }
                }
                next += 1;
            }
        }
        starts.push(places.len());
        Regions { labels, places, starts }
    }

    pub fn smoothed<const LANES: usize>(self, plane: &[[f32; LANES]], radius: usize) -> Vec<[f32; LANES]> {
        let (width, height) = (self.width, self.height);
        let mut rows = vec![[0.0; LANES]; self.count()];
        for (row, plane) in rows.chunks_exact_mut(width).zip(plane.chunks_exact(width)) {
            let mut sum = [0.0; LANES];
            for value in &plane[..radius.min(width)] {
                add(&mut sum, value);
            }
            for (x, mean) in row.iter_mut().enumerate() {
                if let Some(value) = plane.get(x + radius) {
                    add(&mut sum, value);
                }
                if x > radius {
                    subtract(&mut sum, &plane[x - radius - 1]);
                }
                *mean = divided(&sum, span(x, radius, width));
            }
        }
        let mut sums = vec![[0.0; LANES]; width];
        for row in rows.chunks_exact(width).take(radius) {
            sums.iter_mut().zip(row).for_each(|(sum, value)| add(sum, value));
        }
        let mut result = Vec::with_capacity(self.count());
        for y in 0..height {
            if y + radius < height {
                let row = &rows[(y + radius) * width..][..width];
                sums.iter_mut().zip(row).for_each(|(sum, value)| add(sum, value));
            }
            if y > radius {
                let row = &rows[(y - radius - 1) * width..][..width];
                sums.iter_mut().zip(row).for_each(|(sum, value)| subtract(sum, value));
            }
            let size = span(y, radius, height);
            result.extend(sums.iter().map(|sum| divided(sum, size)));
        }
        result
    }

    pub fn closed(self, mask: &[bool], radius: usize) -> Vec<bool> {
        let plane: Vec<[f32; 1]> = mask.iter().map(|&is_in| [f32::from(u8::from(is_in))]).collect();
        let wide = self.smoothed(&plane, radius);
        let outside: Vec<[f32; 1]> = wide.iter().map(|&[value]| [if value > 1e-4 { 0.0 } else { 1.0 }]).collect();
        let back = self.smoothed(&outside, radius);
        mask.iter().zip(back).map(|(&is_in, [value])| is_in || value < 1e-4).collect()
    }
}

fn span(place: usize, radius: usize, length: usize) -> f32 {
    ((place + radius).min(length - 1) - place.saturating_sub(radius) + 1) as f32
}

#[inline(always)]
fn add<const LANES: usize>(sum: &mut [f32; LANES], value: &[f32; LANES]) {
    sum.iter_mut().zip(value).for_each(|(sum, value)| *sum += value);
}

#[inline(always)]
fn subtract<const LANES: usize>(sum: &mut [f32; LANES], value: &[f32; LANES]) {
    sum.iter_mut().zip(value).for_each(|(sum, value)| *sum -= value);
}

#[inline(always)]
fn divided<const LANES: usize>(sum: &[f32; LANES], count: f32) -> [f32; LANES] {
    sum.map(|sum| sum / count)
}
