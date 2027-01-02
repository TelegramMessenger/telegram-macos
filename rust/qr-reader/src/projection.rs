use crate::{QrPoint, swift_max_f64};

const UNKNOWNS: usize = 8;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Line {
    pub place: QrPoint,
    pub is_across: bool,
    pub position: f64,
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Projection {
    x: [f64; 3],
    y: [f64; 3],
    w: [f64; 3],
}

impl Projection {
    pub(crate) fn from_lines(lines: &[Line], size: usize) -> Option<Self> {
        if lines.len() < UNKNOWNS {
            return None;
        }
        let half = size as f64 / 2.0;
        let mut sum = QrPoint::ZERO;
        for line in lines {
            sum = sum.add(line.place);
        }
        let origin = sum.div_scalar(lines.len() as f64);
        let mut spread = 1e-9_f64;
        for line in lines {
            spread =
                swift_max_f64(swift_max_f64(spread, (line.place.x - origin.x).abs()), (line.place.y - origin.y).abs());
        }
        let mut rows = [[0.0_f64; UNKNOWNS + 1]; UNKNOWNS];
        for line in lines {
            let place = line.place.sub(origin).div_scalar(spread);
            let position = line.position / half - 1.0;
            let start = if line.is_across { 0usize } else { 3usize };
            let factors = [
                (start, place.x),
                (start + 1, place.y),
                (start + 2, 1.0),
                (6, -position * place.x),
                (7, -position * place.y),
                (8, position),
            ];
            for &(row, factor) in &factors[..5] {
                for &(column, other) in &factors {
                    rows[row][column] += factor * other;
                }
            }
        }
        for column in 0..UNKNOWNS {
            let mut pivot = column;
            let mut best = rows[column][column].abs();
            for row in column + 1..UNKNOWNS {
                let candidate = rows[row][column].abs();
                if candidate > best {
                    best = candidate;
                    pivot = row;
                }
            }
            if !(best > 1e-7) {
                return None;
            }
            rows.swap(column, pivot);
            let pivot_row = rows[column];
            let diag = pivot_row[column];
            for row in 0..UNKNOWNS {
                if row == column {
                    continue;
                }
                let factor = rows[row][column] / diag;
                for index in column..=UNKNOWNS {
                    rows[row][index] -= factor * pivot_row[index];
                }
            }
        }
        let mut solved = [0.0_f64; UNKNOWNS];
        for i in 0..UNKNOWNS {
            solved[i] = rows[i][UNKNOWNS] / rows[i][i];
        }
        let unscaled = |a: f64, b: f64, c: f64| -> [f64; 3] {
            [a / spread, b / spread, c - (a * origin.x + b * origin.y) / spread]
        };
        let depth = unscaled(solved[6], solved[7], 1.0);
        let ux = unscaled(solved[0], solved[1], solved[2]);
        let uy = unscaled(solved[3], solved[4], solved[5]);
        Some(Self {
            x: [(ux[0] + depth[0]) * half, (ux[1] + depth[1]) * half, (ux[2] + depth[2]) * half],
            y: [(uy[0] + depth[0]) * half, (uy[1] + depth[1]) * half, (uy[2] + depth[2]) * half],
            w: depth,
        })
    }

    pub(crate) fn parallelogram([first, right, below]: [QrPoint; 3], size: usize) -> Self {
        let span = size as f64 - 7.0;
        let across = right.sub(first).div_scalar(span);
        let down = below.sub(first).div_scalar(span);
        let origin = first.sub(across.add(down).mul_scalar(3.5));
        Self { x: [across.x, down.x, origin.x], y: [across.y, down.y, origin.y], w: [0.0, 0.0, 1.0] }
    }

    pub(crate) fn inverse(self) -> Self {
        let cross = |a: [f64; 3], b: [f64; 3]| -> [f64; 3] {
            [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
        };
        let a = cross(self.y, self.w);
        let b = cross(self.w, self.x);
        let c = cross(self.x, self.y);
        Self { x: [a[0], b[0], c[0]], y: [a[1], b[1], c[1]], w: [a[2], b[2], c[2]] }
    }

    #[inline(always)]
    pub(crate) fn apply(self, point: QrPoint) -> QrPoint {
        let d = self.depth(point);
        QrPoint::new(
            ((self.x[0] * point.x + self.x[1] * point.y) + self.x[2]) / d,
            ((self.y[0] * point.x + self.y[1] * point.y) + self.y[2]) / d,
        )
    }

    #[inline(always)]
    pub(crate) fn depth(self, point: QrPoint) -> f64 {
        (self.w[0] * point.x + self.w[1] * point.y) + self.w[2]
    }
}
