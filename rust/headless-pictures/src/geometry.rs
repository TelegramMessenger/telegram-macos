use telegram_picture_filters::Rect;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Transform {
    pub m11: f64,
    pub m12: f64,
    pub m21: f64,
    pub m22: f64,
    pub x: f64,
    pub y: f64,
}

impl Transform {
    pub fn apply(&self, x: f64, y: f64) -> (f64, f64) {
        (self.m11 * x + self.m21 * y + self.x, self.m12 * x + self.m22 * y + self.y)
    }

    pub fn inverted(&self) -> Option<Self> {
        const FOUNDATION_INVERSION_LIMIT: f64 = 2.22045e-16;
        let scale = self.m11 * self.m22 - self.m12 * self.m21;
        if scale.abs() <= FOUNDATION_INVERSION_LIMIT {
            return None;
        }
        Some(Self {
            m11: self.m22 / scale,
            m12: -self.m12 / scale,
            m21: -self.m21 / scale,
            m22: self.m11 / scale,
            x: (-self.m22 * self.x + self.m21 * self.y) / scale,
            y: (self.m12 * self.x - self.m11 * self.y) / scale,
        })
    }

    pub(crate) fn is_finite(&self) -> bool {
        [self.m11, self.m12, self.m21, self.m22, self.x, self.y].iter().all(|part| part.is_finite())
    }

    pub(crate) fn is_shift(&self) -> bool {
        self.m11 == 1.0 && self.m12 == 0.0 && self.m21 == 0.0 && self.m22 == 1.0
    }

    pub(crate) fn bounds(&self, area: Rect) -> Rect {
        let area = area.normalized();
        let (left, right, bottom, top) = (area.x, area.max_x(), area.y, area.max_y());
        let corners = [(left, bottom), (right, bottom), (left, top), (right, top)].map(|(x, y)| self.apply(x, y));
        let x = sorted(corners.map(|corner| corner.0));
        let y = sorted(corners.map(|corner| corner.1));
        Rect::new(x[0], y[0], x[3] - x[0], y[3] - y[0])
    }
}

fn sorted(mut values: [f64; 4]) -> [f64; 4] {
    for end in 1..4 {
        for at in (1..=end).rev() {
            if values[at] < values[at - 1] {
                values.swap(at, at - 1);
            }
        }
    }
    values
}

#[inline(always)]
pub fn least(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

#[inline(always)]
pub fn most(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

pub fn missing() -> Rect {
    Rect::MISSING
}

pub fn unbounded() -> Rect {
    Rect::new(-f64::MAX / 2.0, -f64::MAX / 2.0, f64::MAX, f64::MAX)
}

pub fn is_unbounded(area: Rect) -> bool {
    area == unbounded()
}

pub fn is_empty(area: Rect) -> bool {
    area.width <= 0.0 || area.height <= 0.0
}

pub fn combined(one: Rect, other: Rect) -> Rect {
    if one.is_missing() {
        return other;
    }
    if other.is_missing() {
        return one;
    }
    let (a, b) = (one.normalized(), other.normalized());
    let (x, y) = (least(a.x, b.x), least(a.y, b.y));
    Rect::new(x, y, most(a.max_x(), b.max_x()) - x, most(a.max_y(), b.max_y()) - y)
}

pub fn clipped(one: Rect, other: Rect) -> Rect {
    if one.is_missing() || other.is_missing() {
        return Rect::MISSING;
    }
    let (a, b) = (one.normalized(), other.normalized());
    let (x, y) = (most(a.x, b.x), most(a.y, b.y));
    let (width, height) = (least(a.max_x(), b.max_x()) - x, least(a.max_y(), b.max_y()) - y);
    if width < 0.0 || height < 0.0 { Rect::MISSING } else { Rect::new(x, y, width, height) }
}

pub fn integral(area: Rect) -> Rect {
    let (x, y) = (area.x.floor(), area.y.floor());
    Rect::new(x, y, area.max_x().ceil() - x, area.max_y().ceil() - y)
}
