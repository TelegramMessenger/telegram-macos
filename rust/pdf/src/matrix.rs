use path_raster::Point;
use std::ops::Mul;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Matrix(pub [f64; 6]);

impl Default for Matrix {
    fn default() -> Self {
        Self([1., 0., 0., 1., 0., 0.])
    }
}

impl Matrix {
    pub const fn new(values: [f64; 6]) -> Self {
        Self(values)
    }

    pub fn determinant(self) -> f64 {
        let [a, b, c, d, ..] = self.0;
        a * d - b * c
    }

    pub fn scale(self) -> f64 {
        self.determinant().abs().sqrt()
    }

    pub fn inverse(self) -> Option<Self> {
        let size = self.determinant();
        let [a, b, c, d, x, y] = self.0;
        (size.is_finite() && size.abs() > 1e-18)
            .then(|| Self([d / size, -b / size, -c / size, a / size, (c * y - d * x) / size, (b * x - a * y) / size]))
    }

    pub fn apply(self, point: Point) -> Point {
        let [x, y] = self.turned(point);
        [x + self.0[4], y + self.0[5]]
    }

    pub fn turned(self, [x, y]: Point) -> Point {
        let [a, b, c, d, ..] = self.0;
        [a * x + c * y, b * x + d * y]
    }
}

impl Mul for Matrix {
    type Output = Self;
    fn mul(self, other: Self) -> Self {
        let [a, b, c, d, x, y] = self.0;
        let [u, v] = other.apply([x, y]);
        let [e, f, g, h, ..] = other.0;
        Self([a * e + b * g, a * f + b * h, c * e + d * g, c * f + d * h, u, v])
    }
}
