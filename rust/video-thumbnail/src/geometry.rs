use crate::Shown;

const MAXIMUM_SOURCE_SIDE: f64 = 131_072.0;

pub struct Layout {
    pub width: usize,
    pub height: usize,
    pub source_width: f64,
    pub source_height: f64,
    matrix: [f64; 4],
    left: f64,
    top: f64,
    determinant: f64,
}

impl Layout {
    pub fn new(shown: &Shown, maximum_width: f64, maximum_height: f64) -> Option<Self> {
        let [a, b, c, d] = shown.matrix?;
        let aspect_width = shown.width as f64 * shown.sample_aspect_ratio;
        let (a, b) = (a * aspect_width, b * aspect_width);
        let (c, d) = (c * shown.height as f64, d * shown.height as f64);
        let determinant = a * d - b * c;
        let (source_width, source_height) = (a.abs() + c.abs(), b.abs() + d.abs());
        let valid = |side: f64| side > 0.0 && side <= MAXIMUM_SOURCE_SIDE;
        if determinant == 0.0 || !valid(source_width) || !valid(source_height) {
            return None;
        }
        let (width, height) = fit(source_width, source_height, maximum_width, maximum_height)?;
        Some(Self {
            width,
            height,
            source_width,
            source_height,
            matrix: [a, b, c, d],
            left: smaller(0.0, a) + smaller(0.0, c),
            top: smaller(0.0, b) + smaller(0.0, d),
            determinant,
        })
    }

    pub fn is_turned(&self) -> bool {
        self.matrix[0] == 0.0 && self.matrix[3] == 0.0
    }

    pub fn is_separable(&self) -> bool {
        self.is_turned() || self.matrix[1] == 0.0 && self.matrix[2] == 0.0
    }

    pub fn across(&self, part: f64, columns: usize) -> f64 {
        self.left + part * self.source_width / columns as f64
    }

    pub fn down(&self, part: f64, rows: usize) -> f64 {
        self.top + part * self.source_height / rows as f64
    }

    pub fn across_terms(&self, x: f64) -> (f64, f64) {
        let [_, b, _, d] = self.matrix;
        (d * x, b * x)
    }

    pub fn down_terms(&self, y: f64) -> (f64, f64) {
        let [a, _, c, _] = self.matrix;
        (c * y, a * y)
    }

    pub fn meet(&self, (dx, bx): (f64, f64), (cy, ay): (f64, f64)) -> (f64, f64) {
        ((dx - cy) / self.determinant, (ay - bx) / self.determinant)
    }

    pub fn place(&self, x: f64, y: f64) -> (f64, f64) {
        self.meet(self.across_terms(x), self.down_terms(y))
    }
}

fn smaller(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

fn fit(width: f64, height: f64, maximum_width: f64, maximum_height: f64) -> Option<(usize, usize)> {
    let valid = |side: f64| side.is_finite() && side > 0.0;
    if !valid(maximum_width) || !valid(maximum_height) {
        return None;
    }
    let scale = smaller(smaller(1.0, maximum_width / width), maximum_height / height);
    if scale <= 0.0 {
        return None;
    }
    let mut fitted = (width.trunc().max(1.0), height.trunc().max(1.0));
    if scale < 1.0 {
        if width / maximum_width >= height / maximum_height {
            let across = smaller(width, maximum_width).trunc().max(1.0);
            fitted = (across, (across / f64::from((width / height) as f32)).trunc());
        } else {
            let down = smaller(height, maximum_height).trunc().max(1.0);
            fitted = ((down / f64::from((height / width) as f32)).trunc(), down);
        }
    }
    let limit = i64::MAX as f64;
    (fitted.0 < limit && fitted.1 < limit).then(|| (fitted.0.max(1.0) as usize, fitted.1.max(1.0) as usize))
}
