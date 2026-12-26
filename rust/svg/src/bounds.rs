#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Bounds {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

impl Bounds {
    pub fn of_curves(points: &[f32]) -> Option<Self> {
        points.windows(8).step_by(6).map(Self::of_curve).reduce(Self::union)
    }

    fn of_curve(curve: &[f32]) -> Self {
        let axis = |offset: usize| {
            let values = [0, 2, 4, 6].map(|index| curve[offset + index]);
            let is_inside = |value: f32| value >= least(values[0], values[3]) && value <= most(values[0], values[3]);
            (values, is_inside(values[1]) && is_inside(values[2]))
        };
        let ((across, is_flat_across), (down, is_flat_down)) = (axis(0), axis(1));
        let reach = if is_flat_across && is_flat_down { chord } else { reach };
        let ((left, right), (top, bottom)) = (reach(across), reach(down));
        Self { left, top, right, bottom }
    }

    pub fn union(self, other: Self) -> Self {
        Self {
            left: least(self.left, other.left),
            top: least(self.top, other.top),
            right: most(self.right, other.right),
            bottom: most(self.bottom, other.bottom),
        }
    }
}

fn least(a: f32, b: f32) -> f32 {
    if a < b { a } else { b }
}

fn most(a: f32, b: f32) -> f32 {
    if a > b { a } else { b }
}

fn chord(points: [f32; 4]) -> (f32, f32) {
    (least(points[0], points[3]), most(points[0], points[3]))
}

fn reach(points: [f32; 4]) -> (f32, f32) {
    const TINY: f64 = 1e-12;
    let p = points.map(f64::from);
    let (mut low, mut high) = chord(points);
    let a = -3.0 * p[0] + 9.0 * p[1] - 9.0 * p[2] + 3.0 * p[3];
    let b = 6.0 * p[0] - 12.0 * p[1] + 6.0 * p[2];
    let c = 3.0 * p[1] - 3.0 * p[0];
    let roots = if a.abs() < TINY {
        [(b.abs() > TINY).then(|| -c / b), None]
    } else {
        let square = b * b - 4.0 * c * a;
        if square > TINY {
            [Some((-b + square.sqrt()) / (2.0 * a)), Some((-b - square.sqrt()) / (2.0 * a))]
        } else {
            [None, None]
        }
    };
    for t in roots.into_iter().flatten() {
        if t > TINY && t < 1.0 - TINY {
            let u = 1.0 - t;
            let value = (u * u * u * p[0] + 3.0 * u * u * t * p[1] + 3.0 * u * t * t * p[2] + t * t * t * p[3]) as f32;
            low = least(low, value);
            high = most(high, value);
        }
    }
    (low, high)
}
