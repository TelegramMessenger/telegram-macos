use crate::features::LENGTH;
use std::{array::from_fn, f64::consts::PI, mem::swap};

pub const HALF: usize = LENGTH / 2;
pub const LANES: usize = 8;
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
}

#[inline(always)]
fn four_chunk<const OFF: usize>(
    r0: &Row,
    r1: &Row,
    r2: &Row,
    r3: &Row,
    one: &Row,
    t0: &Row,
    t1: &Row,
    o0: &mut Row,
    o1: &mut Row,
    o2: &mut Row,
    o3: &mut Row,
) {
    for k in 0..4 {
        let lane = OFF + k;
        let (x0, y0) = (r0.x[lane], r0.y[lane]);
        let (x1, y1) = (r1.x[lane], r1.y[lane]);
        let (x2, y2) = (r2.x[lane], r2.y[lane]);
        let (x3, y3) = (r3.x[lane], r3.y[lane]);
        let (ox, oy) = (one.x[lane], one.y[lane]);
        let (u2x, u2y) = (x2 * ox - y2 * oy, x2 * oy + y2 * ox);
        let (u3x, u3y) = (x3 * ox - y3 * oy, x3 * oy + y3 * ox);
        let (ax, ay, bx, by) = (x0 + u2x, y0 + u2y, x0 - u2x, y0 - u2y);
        let (cx, cy, dx, dy) = (x1 + u3x, y1 + u3y, x1 - u3x, y1 - u3y);
        let (t0x, t0y) = (t0.x[lane], t0.y[lane]);
        let (t1x, t1y) = (t1.x[lane], t1.y[lane]);
        let (vcx, vcy) = (cx * t0x - cy * t0y, cx * t0y + cy * t0x);
        let (vdx, vdy) = (dx * t1x - dy * t1y, dx * t1y + dy * t1x);
        o0.x[lane] = ax + vcx;
        o0.y[lane] = ay + vcy;
        o2.x[lane] = ax - vcx;
        o2.y[lane] = ay - vcy;
        o1.x[lane] = bx + vdx;
        o1.y[lane] = by + vdy;
        o3.x[lane] = bx - vdx;
        o3.y[lane] = by - vdy;
    }
}

#[inline(always)]
fn start_lanes(
    rows: &[Row; EIGHTH],
    index: usize,
    c: f32,
    next: &mut [Row],
) {
    let r0 = &rows[index];
    let r1 = &rows[index + 16];
    let r2 = &rows[index + 32];
    let r3 = &rows[index + 48];
    let r4 = &rows[index + 64];
    let r5 = &rows[index + 80];
    let r6 = &rows[index + 96];
    let r7 = &rows[index + 112];
    for lane in 0..LANES {
        let (x0, y0) = (r0.x[lane], r0.y[lane]);
        let (x2, y2) = (r2.x[lane], r2.y[lane]);
        let (x4, y4) = (r4.x[lane], r4.y[lane]);
        let (x6, y6) = (r6.x[lane], r6.y[lane]);
        let (eax, eay, ebx, eby) = (x0 + x4, y0 + y4, x0 - x4, y0 - y4);
        let (ecx, ecy, edx, edy) = (x2 + x6, y2 + y6, x2 - x6, y2 - y6);
        let (e0x, e0y) = (eax + ecx, eay + ecy);
        let (e2x, e2y) = (eax - ecx, eay - ecy);
        let (e1x, e1y) = (ebx + edy, eby - edx);
        let (e3x, e3y) = (ebx - edy, eby + edx);

        let (x1, y1) = (r1.x[lane], r1.y[lane]);
        let (x3, y3) = (r3.x[lane], r3.y[lane]);
        let (x5, y5) = (r5.x[lane], r5.y[lane]);
        let (x7, y7) = (r7.x[lane], r7.y[lane]);
        let (oax, oay, obx, oby) = (x1 + x5, y1 + y5, x1 - x5, y1 - y5);
        let (ocx, ocy, odx, ody) = (x3 + x7, y3 + y7, x3 - x7, y3 - y7);
        let (o0x, o0y) = (oax + ocx, oay + ocy);
        let (o2x, o2y) = (oax - ocx, oay - ocy);
        let (o1x, o1y) = (obx + ody, oby - odx);
        let (o3x, o3y) = (obx - ody, oby + odx);

        let (t1x, t1y) = (o1x * c + o1y * c, -o1x * c + o1y * c);
        let (t2x, t2y) = (o2y, -o2x);
        let (t3x, t3y) = (-o3x * c + o3y * c, -o3x * c - o3y * c);

        let dst = &mut next[lane];
        dst.x = [e0x + o0x, e1x + t1x, e2x + t2x, e3x + t3x, e0x - o0x, e1x - t1x, e2x - t2x, e3x - t3x];
        dst.y = [e0y + o0y, e1y + t1y, e2y + t2y, e3y + t3y, e0y - o0y, e1y - t1y, e2y - t2y, e3y - t3y];
    }
}

pub struct Spectrum {
    window: Vec<f32>,
    turns: Vec<Row>,
    diag: f32,
    steps: Vec<Vec<Row>>,
    rows: Box<[Row; EIGHTH]>,
    next: Box<[Row; EIGHTH]>,
}

impl Spectrum {
    pub fn new(power_rows: usize) -> Spectrum {
        let turns: Vec<[f32; 2]> = (0..HALF)
            .map(|index| (PI * index as f64 / HALF as f64).sin_cos())
            .map(|(sin, cos)| [cos as f32, -sin as f32])
            .collect();
        let turn = |size: usize, index: usize| turns[index * (HALF / size)];
        let step = |size: usize, row: usize| Row {
            x: from_fn(|lane| turn(size, row * LANES + lane)[0]),
            y: from_fn(|lane| turn(size, row * LANES + lane)[1]),
        };
        let empty = Row { x: [0.0; LANES], y: [0.0; LANES] };
        let share = |index: usize| 1.0 - (2.0 * PI * index as f64 / LENGTH as f64).cos();
        Spectrum {
            window: (0..LENGTH).map(|index| ((2.0f64 / 3.0).sqrt() * share(index)) as f32).collect(),
            diag: turn(4, 1)[0],
            steps: (0..7).map(|power| (0..1 << power).map(|row| step(LANES << power, row)).collect()).collect(),
            rows: Box::new([empty; EIGHTH]),
            next: Box::new([empty; EIGHTH]),
            turns: (0..power_rows).map(|row| step(HALF, row)).collect(),
        }
    }

    pub fn transform(&mut self, samples: &[f32]) {
        for ((row, samples), window) in
            self.rows.iter_mut().zip(samples.chunks_exact(LANES * 2)).zip(self.window.chunks_exact(LANES * 2))
        {
            row.x = from_fn(|lane| samples[lane * 2] * window[lane * 2]);
            row.y = from_fn(|lane| samples[lane * 2 + 1] * window[lane * 2 + 1]);
        }
        for (index, next) in self.next.chunks_exact_mut(LANES).enumerate() {
            start_lanes(&self.rows, index, self.diag, next);
        }
        let quarter = EIGHTH / 4;
        for power in [0, 2, 4] {
            swap(&mut self.rows, &mut self.next);
            let span = 1 << power;
            let (one, two) = (&self.steps[power], self.steps[power + 1].split_at(span));
            for (block, next) in self.next.chunks_exact_mut(4 << power).enumerate() {
                let (s0, rest) = next.split_at_mut(span);
                let (s1, rest) = rest.split_at_mut(span);
                let (s2, s3) = rest.split_at_mut(span);
                for index in 0..span {
                    let from = (block << power) + index;
                    let (r0, r1, r2, r3) =
                        (&self.rows[from], &self.rows[from + quarter], &self.rows[from + 2 * quarter], &self.rows[from + 3 * quarter]);
                    let (w0, w1, w2) = (&one[index], &two.0[index], &two.1[index]);
                    four_chunk::<0>(r0, r1, r2, r3, w0, w1, w2, &mut s0[index], &mut s1[index], &mut s2[index], &mut s3[index]);
                    four_chunk::<4>(r0, r1, r2, r3, w0, w1, w2, &mut s0[index], &mut s1[index], &mut s2[index], &mut s3[index]);
                }
            }
        }
        let (low, high) = self.rows.split_at_mut(EIGHTH / 2);
        let (first, second) = self.next.split_at(EIGHTH / 2);
        for (index, turn) in self.steps[6].iter().enumerate() {
            [low[index], high[index]] = first[index].pair(second[index].turned(*turn));
        }
    }

    pub fn powers(&self) -> impl Iterator<Item = [f32; LANES]> {
        self.turns.iter().enumerate().map(|(index, turn)| {
            let row = self.rows[index];
            let edge = self.rows[if index == 0 { 0 } else { EIGHTH - index }];
            let mirror = self.rows[EIGHTH - 1 - index];
            let mirrored = Row {
                x: [edge.x[0], mirror.x[7], mirror.x[6], mirror.x[5], mirror.x[4], mirror.x[3], mirror.x[2], mirror.x[1]],
                y: [-edge.y[0], -mirror.y[7], -mirror.y[6], -mirror.y[5], -mirror.y[4], -mirror.y[3], -mirror.y[2], -mirror.y[1]],
            };
            let [even, odd] = row.pair(mirrored);
            let odd = odd.turned(*turn);
            from_fn(|lane| {
                let (x, y) = (even.x[lane] + odd.y[lane], even.y[lane] - odd.x[lane]);
                x * x + y * y
            })
        })
    }
}
