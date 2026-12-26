use super::{Digest, Random};
use path_raster::{Bend, Cap, Contours, Coverage, Ink, Join, Lines, Part, Point, Rule, Stroke};

#[derive(Clone, Copy, PartialEq)]
enum Places {
    Ordinary,
    Grid,
    Far,
    Near,
    Odd,
}

fn place(random: &mut Random, places: Places, size: usize, scale: f64) -> f64 {
    const SPECIAL: [f64; 14] =
        [0.0, -0.0, 1e-320, -1e-320, 0.03125, 1e15, -1e15, 1e290, -1e290, 1e305, -1e305, f64::INFINITY, f64::NAN, 1e-9];
    let (unit, extent) = (random.unit(), size as f64);
    match places {
        Places::Ordinary => (unit * 1.5 - 0.25) * extent,
        Places::Grid => ((unit * 48.0 * extent) as i64 - 8 * size as i64) as f64 / 32.0,
        Places::Far => (unit - 0.5) * scale,
        Places::Near => 0.5 * extent + (unit - 0.5) / scale,
        Places::Odd => match random.below(40) {
            pick if pick < 4 => SPECIAL[pick],
            4 => extent,
            5 => extent - 0.5,
            pick if pick < 16 => SPECIAL[pick - 2],
            _ => (unit * 1.5 - 0.25) * extent,
        },
    }
}

pub struct Case {
    pub width: usize,
    pub height: usize,
    rule: Rule,
    is_fine: bool,
    room: usize,
    stroke: Option<Stroke>,
    pub has_arcs: bool,
    lines: Lines,
}

impl Case {
    pub fn new(seed: u64) -> Self {
        let mut random = Random(seed);
        let (is_large, is_dense) = (random.below(8) == 0, random.below(16) == 0);
        let width = 1 + random.below(if is_large { 300 } else { 40 });
        let height = 1 + random.below(if is_large { 300 } else { 40 });
        let rule = if random.below(3) == 0 { Rule::EvenOdd } else { Rule::NonZero };
        let is_fine = random.below(4) != 0;
        let tolerance = [0.04, 0.08, 0.1, 0.5][random.below(4)];
        let places = match random.below(12) {
            0..6 => Places::Ordinary,
            6..8 => Places::Grid,
            8 => Places::Far,
            9 => Places::Near,
            _ => Places::Odd,
        };
        let power = random.below(if places == Places::Odd { 1 } else { 24 });
        let scale = (0..power).fold(1.0, |scale, _| scale * 10.0);
        let is_stroke = random.below(3) == 0;
        let spread = if is_dense { 0.2 } else { 1.0 };
        let (mut room, mut has_arcs) = (1 << 20, false);
        let stroke = is_stroke.then(|| {
            let wide = [0.0, 0.01, 0.3, 1.0, 1.5, 4.0, 20.0, 1e9][random.below(8)];
            let width = wide * (0.5 + random.unit());
            let miter = 1.0 + random.unit() * 9.0;
            let cap = Cap::from(random.below(3) as i32);
            let join = Join::from(random.below(3) as i32);
            has_arcs = cap == Cap::Round || join == Join::Round;
            if random.below(8) == 0 {
                room = random.below(60);
            }
            Stroke::new(width, miter, cap, join, tolerance)
        });
        let contours = if is_dense { 40 + random.below(160) } else { 1 + random.below(4) };
        let most = if is_dense {
            4
        } else if is_stroke {
            8
        } else {
            14
        };
        let mut lines = Lines::new();
        for _ in 0..contours {
            let mut middle = [0.0; 2];
            if is_dense {
                middle = [random.unit() * width as f64, random.unit() * height as f64];
            }
            let point = |random: &mut Random| -> Point {
                let x = place(random, places, width, scale);
                let y = place(random, places, height, scale);
                [middle[0] + x * spread, middle[1] + y * spread]
            };
            lines.start(point(&mut random));
            for _ in 0..random.below(most) {
                let start = lines.end().unwrap_or_default();
                match random.below(4) {
                    0 => {
                        let (first, second, end) = (point(&mut random), point(&mut random), point(&mut random));
                        lines.curve(&Bend::new(start, first, second, end, tolerance));
                    }
                    1 => lines.line(start, false),
                    _ => lines.line(point(&mut random), false),
                }
            }
            if random.below(2) == 0 {
                lines.close();
            }
        }
        has_arcs |= is_stroke && lines.iter().any(|line| line.inside_curve.contains(&true));
        Self { width, height, rule, is_fine, room, stroke, has_arcs, lines }
    }

    pub fn contours(&self, digest: &mut Digest) -> Contours {
        let Some(stroke) = &self.stroke else { return self.lines.contours().clone() };
        let mut pieces = Contours::new();
        for line in self.lines.iter() {
            digest.add(stroke.outline(line, self.room, &mut pieces) as u64);
        }
        pieces
    }

    pub fn answer(&self) -> String {
        let mut digest = Digest::default();
        let contours = self.contours(&mut digest);
        digest.add_contours(&contours);
        self.covers(&contours, &mut digest);
        digest.text()
    }

    pub fn covers(&self, contours: &Contours, digest: &mut Digest) -> Vec<f32> {
        if self.is_fine {
            self.cover(Coverage::<16>::new(self.width, self.height), contours, digest)
        } else {
            self.cover(Coverage::<4>::new(self.width, self.height), contours, digest)
        }
    }

    fn cover<const LINES: usize>(
        &self,
        mut coverage: Coverage<LINES>,
        contours: &Contours,
        digest: &mut Digest,
    ) -> Vec<f32> {
        let mut random = Random(contours.len() as u64);
        let mut color = [0, 1, 2, 3].map(|_| random.unit() as f32);
        if random.below(3) == 0 {
            color[3] = 1.0;
        }
        let ink = Ink::new(color);
        let mut covers = Vec::new();
        for pass in 0..2 {
            covers = vec![0.0; self.width * self.height];
            digest.add(coverage.take(contours, self.rule) as u64);
            let mut rows = coverage.rows();
            while let Some(row) = rows.next_row() {
                let line = &mut covers[row.row * self.width..][..self.width];
                for part in row.parts() {
                    match part {
                        Part::Even { start, end, cover } => line[start..end].fill(cover),
                        Part::Cells { start, covers } => line[start..start + covers.len()].copy_from_slice(covers),
                    }
                }
                [row.row, row.start, row.end].iter().for_each(|place| digest.add(*place as u64));
                line[row.columns()].iter().for_each(|cover| digest.add_float(*cover));
                if pass == 0 {
                    let mut pixels = vec![0; self.width * 4];
                    let columns = row.start * 4..row.end * 4;
                    pixels[columns.clone()].iter_mut().for_each(|value| *value = random.byte());
                    ink.paint(&row, &mut pixels);
                    pixels[columns].iter().for_each(|value| digest.add(u64::from(*value)));
                }
            }
        }
        covers
    }
}
