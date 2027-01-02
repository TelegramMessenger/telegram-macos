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

    pub fn smoothed<const LANES: usize>(self, mut plane: Vec<[f32; LANES]>, radius: usize) -> Vec<[f32; LANES]> {
        let (width, height) = (self.width, self.height);
        let ring_len = 2 * radius + 2;
        let mut ring = vec![[0.0; LANES]; ring_len * width];
        let mut sums = vec![[0.0; LANES]; width];
        let full_span = (2 * radius + 1) as f32;
        let fast_x = width > 2 * radius + 1;
        let fill_row = |dst: &mut [[f32; LANES]], src: &[[f32; LANES]]| {
            let mut sum = [0.0; LANES];
            if fast_x {
                let right_start = width - radius;
                for value in &src[..radius] {
                    add(&mut sum, value);
                }
                for x in 0..=radius {
                    add(&mut sum, &src[x + radius]);
                    dst[x] = divided(&sum, (x + radius + 1) as f32);
                }
                for ((mean, add_v), sub_v) in dst[radius + 1..right_start]
                    .iter_mut()
                    .zip(&src[2 * radius + 1..width])
                    .zip(&src[..width - 2 * radius - 1])
                {
                    for lane in 0..LANES {
                        let v = sum[lane] + add_v[lane] - sub_v[lane];
                        sum[lane] = v;
                        mean[lane] = v / full_span;
                    }
                }
                for x in right_start..width {
                    subtract(&mut sum, &src[x - radius - 1]);
                    dst[x] = divided(&sum, (width - x + radius) as f32);
                }
            } else {
                for value in &src[..radius.min(width)] {
                    add(&mut sum, value);
                }
                for (x, mean) in dst.iter_mut().enumerate() {
                    if let Some(value) = src.get(x + radius) {
                        add(&mut sum, value);
                    }
                    if x > radius {
                        subtract(&mut sum, &src[x - radius - 1]);
                    }
                    *mean = divided(&sum, span(x, radius, width));
                }
            }
        };
        for r in 0..radius.min(height) {
            let dst = &mut ring[r * width..(r + 1) * width];
            fill_row(dst, &plane[r * width..(r + 1) * width]);
            sums.iter_mut().zip(dst.iter()).for_each(|(sum, value)| add(sum, value));
        }
        let mut add_slot = radius % ring_len;
        let mut sub_slot = 0;
        for y in 0..height {
            let has_add = y + radius < height;
            let has_sub = y > radius;
            if has_add {
                let src_y = y + radius;
                fill_row(
                    &mut ring[add_slot * width..(add_slot + 1) * width],
                    &plane[src_y * width..(src_y + 1) * width],
                );
            }
            let size = span(y, radius, height);
            let result = &mut plane[y * width..(y + 1) * width];
            match (has_add, has_sub) {
                (true, true) => {
                    let add_row = &ring[add_slot * width..(add_slot + 1) * width];
                    let sub_row = &ring[sub_slot * width..(sub_slot + 1) * width];
                    for (((mean, sum), add_v), sub_v) in result.iter_mut().zip(&mut sums).zip(add_row).zip(sub_row) {
                        for lane in 0..LANES {
                            let v = sum[lane] + add_v[lane] - sub_v[lane];
                            sum[lane] = v;
                            mean[lane] = v / size;
                        }
                    }
                }
                (true, false) => {
                    let add_row = &ring[add_slot * width..(add_slot + 1) * width];
                    for ((mean, sum), add_v) in result.iter_mut().zip(&mut sums).zip(add_row) {
                        for lane in 0..LANES {
                            let v = sum[lane] + add_v[lane];
                            sum[lane] = v;
                            mean[lane] = v / size;
                        }
                    }
                }
                (false, true) => {
                    let sub_row = &ring[sub_slot * width..(sub_slot + 1) * width];
                    for ((mean, sum), sub_v) in result.iter_mut().zip(&mut sums).zip(sub_row) {
                        for lane in 0..LANES {
                            let v = sum[lane] - sub_v[lane];
                            sum[lane] = v;
                            mean[lane] = v / size;
                        }
                    }
                }
                (false, false) => {
                    for (mean, sum) in result.iter_mut().zip(&sums) {
                        *mean = divided(sum, size);
                    }
                }
            }
            add_slot += 1;
            if add_slot == ring_len {
                add_slot = 0;
            }
            if has_sub {
                sub_slot += 1;
                if sub_slot == ring_len {
                    sub_slot = 0;
                }
            }
        }
        plane
    }

    pub fn closed(self, mask: &[bool], radius: usize) -> Vec<bool> {
        let plane = mask.iter().map(|&is_in| [f32::from(u8::from(is_in))]).collect();
        let mut buf = self.smoothed(plane, radius);
        for [value] in &mut buf {
            *value = if *value > 1e-4 { 0.0 } else { 1.0 };
        }
        let back = self.smoothed(buf, radius);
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
