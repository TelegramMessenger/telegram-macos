use crate::features::LENGTH;
use std::{array::from_fn, f64::consts::PI, mem::swap};

pub const HALF: usize = LENGTH / 2;
const LANES: usize = 8;
const EIGHTH: usize = HALF / LANES;

#[derive(Clone, Copy)]
struct Row {
    x: [f32; LANES],
    y: [f32; LANES],
}

impl Row {
    #[inline(always)]
    fn turned(self, turn: Row) -> Row {
        Row {
            x: from_fn(|lane| self.x[lane] * turn.x[lane] - self.y[lane] * turn.y[lane]),
            y: from_fn(|lane| self.x[lane] * turn.y[lane] + self.y[lane] * turn.x[lane]),
        }
    }

    #[inline(always)]
    fn pair(self, turned: Row) -> [Row; 2] {
        [
            Row { x: from_fn(|lane| self.x[lane] + turned.x[lane]), y: from_fn(|lane| self.y[lane] + turned.y[lane]) },
            Row { x: from_fn(|lane| self.x[lane] - turned.x[lane]), y: from_fn(|lane| self.y[lane] - turned.y[lane]) },
        ]
    }

    #[inline(always)]
    fn four(rows: [Row; 4], one: Row, two: [Row; 2]) -> [Row; 4] {
        let [a, b] = rows[0].pair(rows[2].turned(one));
        let [c, d] = rows[1].pair(rows[3].turned(one));
        let [first, third] = a.pair(c.turned(two[0]));
        let [second, fourth] = b.pair(d.turned(two[1]));
        [first, second, third, fourth]
    }

    fn transposed(rows: [Row; LANES]) -> [Row; LANES] {
        from_fn(|lane| Row { x: from_fn(|row| rows[row].x[lane]), y: from_fn(|row| rows[row].y[lane]) })
    }
}

pub struct Spectrum {
    window: Vec<f32>,
    turns: Vec<Row>,
    first: [Row; 7],
    steps: Vec<Vec<Row>>,
    rows: Vec<Row>,
    next: Vec<Row>,
}

impl Spectrum {
    pub fn new() -> Spectrum {
        let turns: Vec<[f32; 2]> = (0..HALF)
            .map(|index| (PI * index as f64 / HALF as f64).sin_cos())
            .map(|(sin, cos)| [cos as f32, -sin as f32])
            .collect();
        let turn = |size: usize, index: usize| turns[index * (HALF / size)];
        let step = |size: usize, row: usize| Row {
            x: from_fn(|lane| turn(size, row * LANES + lane)[0]),
            y: from_fn(|lane| turn(size, row * LANES + lane)[1]),
        };
        let same = |[x, y]: [f32; 2]| Row { x: [x; LANES], y: [y; LANES] };
        let empty = Row { x: [0.0; LANES], y: [0.0; LANES] };
        let share = |index: usize| 1.0 - (2.0 * PI * index as f64 / LENGTH as f64).cos();
        Spectrum {
            window: (0..LENGTH).map(|index| ((2.0f64 / 3.0).sqrt() * share(index)) as f32).collect(),
            first: [(1, 0), (2, 0), (2, 1), (4, 0), (4, 1), (4, 2), (4, 3)].map(|(size, at)| same(turn(size, at))),
            steps: (0..7).map(|power| (0..1 << power).map(|row| step(LANES << power, row)).collect()).collect(),
            rows: vec![empty; EIGHTH],
            next: vec![empty; EIGHTH],
            turns: (0..EIGHTH).map(|row| step(HALF, row)).collect(),
        }
    }

    pub fn transform(&mut self, samples: &[f32]) {
        for ((row, samples), window) in
            self.rows.iter_mut().zip(samples.chunks_exact(LANES * 2)).zip(self.window.chunks_exact(LANES * 2))
        {
            row.x = from_fn(|lane| samples[lane * 2] * window[lane * 2]);
            row.y = from_fn(|lane| samples[lane * 2 + 1] * window[lane * 2 + 1]);
        }
        self.start();
        for power in [0, 2, 4] {
            swap(&mut self.rows, &mut self.next);
            let (one, two) = (&self.steps[power], self.steps[power + 1].split_at(1 << power));
            let quarter = EIGHTH / 4;
            for (block, next) in self.next.chunks_exact_mut(4 << power).enumerate() {
                for index in 0..1 << power {
                    let from = (block << power) + index;
                    let rows = from_fn(|part| self.rows[from + part * quarter]);
                    let made = Row::four(rows, one[index], [two.0[index], two.1[index]]);
                    for (part, row) in made.into_iter().enumerate() {
                        next[(part << power) + index] = row;
                    }
                }
            }
        }
        let (low, high) = self.rows.split_at_mut(EIGHTH / 2);
        let (first, second) = self.next.split_at(EIGHTH / 2);
        for (index, turn) in self.steps[6].iter().enumerate() {
            [low[index], high[index]] = first[index].pair(second[index].turned(*turn));
        }
    }

    fn start(&mut self) {
        let [one, two @ .., c, d, e, f] = self.first;
        for (index, next) in self.next.chunks_exact_mut(LANES).enumerate() {
            let rows: [Row; LANES] = from_fn(|part| self.rows[index + part * (EIGHTH / LANES)]);
            let even = Row::four([rows[0], rows[2], rows[4], rows[6]], one, two);
            let odd = Row::four([rows[1], rows[3], rows[5], rows[7]], one, two);
            let turns = [c, d, e, f];
            let pairs: [[Row; 2]; 4] = from_fn(|part| even[part].pair(odd[part].turned(turns[part])));
            next.copy_from_slice(&Row::transposed(from_fn(|part| pairs[part % 4][part / 4])));
        }
    }

    pub fn powers(&self, powers: &mut [f32; HALF]) {
        for (index, (powers, turn)) in powers.chunks_exact_mut(LANES).zip(&self.turns).enumerate() {
            let (row, edge, mirror) =
                (self.rows[index], self.rows[(EIGHTH - index) % EIGHTH], self.rows[EIGHTH - 1 - index]);
            let mirrored = Row {
                x: from_fn(|lane| if lane == 0 { edge.x[0] } else { mirror.x[LANES - lane] }),
                y: from_fn(|lane| if lane == 0 { -edge.y[0] } else { -mirror.y[LANES - lane] }),
            };
            let [even, odd] = row.pair(mirrored);
            let odd = odd.turned(*turn);
            for (lane, power) in powers.iter_mut().enumerate() {
                let (x, y) = (even.x[lane] + odd.y[lane], even.y[lane] - odd.x[lane]);
                *power = x * x + y * y;
            }
        }
    }
}
