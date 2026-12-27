use crate::{larger, smaller};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub(crate) fn valid(self) -> bool {
        self.width.is_finite() && self.height.is_finite() && self.width > 0.0 && self.height > 0.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub size: Size,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Transform {
    pub m11: f64,
    pub m12: f64,
    pub m21: f64,
    pub m22: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Transform {
    fn finite(self) -> bool {
        [self.m11, self.m12, self.m21, self.m22, self.tx, self.ty].into_iter().all(f64::is_finite)
    }

    fn append(self, scale: f64, x: f64, y: f64) -> Self {
        let map = |a: f64, b: f64| (a * scale + b * 0.0, a * 0.0 + b * scale);
        let (m11, m12) = map(self.m11, self.m12);
        let (m21, m22) = map(self.m21, self.m22);
        let (tx, ty) = map(self.tx, self.ty);
        Self { m11, m12, m21, m22, tx: tx + x, ty: ty + y }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Geometry {
    pub size: Size,
    pub transform: Transform,
}

impl Geometry {
    pub fn new(natural: Size, transform: Transform) -> Option<Self> {
        if !natural.valid() || !transform.finite() {
            return None;
        }
        let t = transform;
        let (w, h) = (natural.width, natural.height);
        let mut left = f64::INFINITY;
        let mut top = f64::INFINITY;
        let mut right = f64::NEG_INFINITY;
        let mut bottom = f64::NEG_INFINITY;
        for (x, y) in [(0.0, 0.0), (w, 0.0), (0.0, h), (w, h)] {
            let u = x * t.m11 + y * t.m21 + t.tx;
            let v = x * t.m12 + y * t.m22 + t.ty;
            if !u.is_finite() || !v.is_finite() {
                return None;
            }
            left = smaller(left, u);
            top = smaller(top, v);
            right = larger(right, u);
            bottom = larger(bottom, v);
        }
        let size = Size { width: right - left, height: bottom - top };
        let determinant = t.m11 * t.m22 - t.m12 * t.m21;
        if !size.valid() || !determinant.is_finite() || determinant == 0.0 {
            return None;
        }
        Some(Self { size, transform: t.append(1.0, -left, -top) })
    }

    pub fn cropped(&self, selection: Rect, view: Size) -> Option<Self> {
        if !view.valid() || !selection.size.valid() || !selection.x.is_finite() || !selection.y.is_finite() {
            return None;
        }
        let sx = self.size.width / view.width;
        let sy = self.size.height / view.height;
        let left = selection.x * sx;
        let top = selection.y * sy;
        let right = left + selection.size.width * sx;
        let bottom = top + selection.size.height * sy;
        if ![left, top, right, bottom].into_iter().all(f64::is_finite) {
            return None;
        }
        let x = larger(0.0, left);
        let y = larger(0.0, top);
        let side = smaller(smaller(right, self.size.width) - x, smaller(bottom, self.size.height) - y);
        if side <= 0.0 {
            return None;
        }
        let output = 16.0_f64.max((side / 16.0).floor() * 16.0);
        let scale = output / side;
        let transform = self.transform.append(1.0, -x, -y).append(scale, 0.0, 0.0);
        if !scale.is_finite() || !transform.finite() {
            return None;
        }
        Some(Self { size: Size { width: output, height: output }, transform })
    }
}
