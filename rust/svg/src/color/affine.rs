use crate::bounds::Bounds;
use crate::matrix::Matrix;
use path_raster::Point;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Affine {
    pub across: Point,
    pub down: Point,
    pub origin: Point,
}

impl Affine {
    pub const IDENTITY: Self = Self::scaled(1.0);

    pub const fn scaled(scale: f64) -> Self {
        Self { across: [scale, 0.0], down: [0.0, scale], origin: [0.0; 2] }
    }

    pub fn followed_by(&self, next: &Self) -> Self {
        let turned = |[x, y]: Point| [x * next.across[0] + y * next.down[0], x * next.across[1] + y * next.down[1]];
        let origin = turned(self.origin);
        Self {
            across: turned(self.across),
            down: turned(self.down),
            origin: [origin[0] + next.origin[0], origin[1] + next.origin[1]],
        }
    }

    pub fn point(&self, [x, y]: Point) -> Point {
        let Self { across, down, origin } = self;
        [across[0] * x + down[0] * y + origin[0], across[1] * x + down[1] * y + origin[1]]
    }

    pub fn scale(&self) -> f64 {
        let [a, b] = self.across;
        let [c, d] = self.down;
        ((a * a + b * b + c * c + d * d) / 2.0).sqrt()
    }

    pub fn inverse(&self) -> Option<Self> {
        let Self { across: [a, b], down: [c, d], origin: [x, y] } = *self;
        let size = a * d - b * c;
        if size.abs() <= f64::from_bits(1) {
            return None;
        }
        let result = Self {
            across: [d / size, -b / size],
            down: [-c / size, a / size],
            origin: [(c * y - d * x) / size, (b * x - a * y) / size],
        };
        let is_finite =
            [result.across, result.down, result.origin].as_flattened().iter().all(|value| value.is_finite());
        is_finite.then_some(result)
    }
}

impl From<Matrix> for Affine {
    fn from(matrix: Matrix) -> Self {
        let pair = |x: f32, y: f32| [f64::from(x), f64::from(y)];
        Self { across: pair(matrix.a, matrix.b), down: pair(matrix.c, matrix.d), origin: pair(matrix.x, matrix.y) }
    }
}

impl From<Bounds> for Affine {
    fn from(bounds: Bounds) -> Self {
        let Bounds { left, top, right, bottom } = bounds;
        Matrix::new(right - left, 0.0, 0.0, bottom - top, left, top).into()
    }
}
