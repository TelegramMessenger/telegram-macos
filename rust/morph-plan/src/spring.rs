use crate::{MAXIMUM_DURATION, STEP, smaller};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Spring {
    pub omega: f64,
    pub damping: f64,
}

impl Spring {
    pub const POSITION: Self = Self { omega: 21.0, damping: 0.84 };
    pub const WIDTH: Self = Self { omega: 22.5, damping: 0.74 };
    pub const HEIGHT: Self = Self { omega: 19.0, damping: 0.76 };
    pub const ROUNDNESS: Self = Self { omega: 15.0, damping: 0.92 };
    pub const OPENNESS: Self = Self { omega: 21.0, damping: 1.0 };
    pub const COLLAPSE: Self = Self { omega: 23.56, damping: 1.0 };

    pub fn solve(&self, t: f64, x0: f64, v0: f64) -> (f64, f64) {
        if t.is_nan() || t <= 0.0 {
            return (x0, v0);
        }
        let (w, z) = (self.omega, self.damping);
        if z < 1.0 - 1e-6 {
            let wd = w * (1.0 - z * z).sqrt();
            let e = (-z * w * t).exp();
            let b = (v0 + z * w * x0) / wd;
            let c = (wd * t).cos();
            let s = (wd * t).sin();
            return (e * (x0 * c + b * s), e * ((b * wd - z * w * x0) * c - (x0 * wd + z * w * b) * s));
        } else if z > 1.0 + 1e-6 {
            let r = w * (z * z - 1.0).sqrt();
            let (r1, r2) = (-z * w + r, -z * w - r);
            let c2 = (v0 - r1 * x0) / (r2 - r1);
            let c1 = x0 - c2;
            let (e1, e2) = ((r1 * t).exp(), (r2 * t).exp());
            return (c1 * e1 + c2 * e2, c1 * r1 * e1 + c2 * r2 * e2);
        }
        let e = (-w * t).exp();
        let b = v0 + w * x0;
        ((x0 + b * t) * e, (b - w * (x0 + b * t)) * e)
    }

    pub fn settling_time(&self, x0: f64, v0: f64, tolerance: f64) -> f64 {
        if x0 == 0.0 && v0 == 0.0 {
            return 0.0;
        }
        let step = STEP / 4.0;
        let (mut last_outside, mut t) = (0.0, 0.0);
        while t <= MAXIMUM_DURATION {
            if self.solve(t, x0, v0).0.abs() > tolerance {
                last_outside = t;
            }
            t += step;
        }
        if last_outside == 0.0 && x0.abs() <= tolerance { 0.0 } else { smaller(MAXIMUM_DURATION, last_outside + step) }
    }
}
