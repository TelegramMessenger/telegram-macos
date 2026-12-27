use crate::Pair;

#[derive(Default)]
pub struct Tilt {
    value: Pair,
    target: Pair,
}
impl Tilt {
    pub const EVENT_MASK: u64 = (1 << 5) | (1 << 9);
    pub fn point(&mut self, point: Option<Pair>, [w, h]: Pair) {
        let axis = |v: f64, length: f64| {
            let ratio = (v - length * 0.5) / (length * 0.5).max(1.0);
            1.0_f64.min(ratio).max(-1.0) * 0.35
        };
        self.target = match point {
            Some([x, y]) if x >= 0.0 && y >= 0.0 && x < w && y < h => [axis(y, h), axis(x, w)],
            _ => [0.0; 2],
        };
    }

    pub fn value(&self) -> Pair {
        self.value
    }

    pub fn step(&mut self) -> Pair {
        for (v, t) in self.value.iter_mut().zip(self.target) {
            *v += (t - *v) * 0.08;
        }
        self.value
    }
}

#[derive(Default)]
pub struct Drag {
    last: Option<(Pair, f64)>,
    velocity: Pair,
}
impl Drag {
    pub fn move_to(&mut self, translation: Pair, ended: bool, time: f64, pan: &mut Pan) {
        if let Some((last, t)) = self.last {
            let dt = time - t;
            if time > t && !(ended && translation == last && dt < 0.1) {
                self.velocity = std::array::from_fn(|i| (translation[i] - last[i]) / dt);
            }
        } else {
            self.velocity = [0.0; 2];
            pan.begin(time);
        }
        if ended {
            pan.end(translation, self.velocity, time);
            self.last = None;
        } else {
            self.last = Some((translation, time));
            pan.update(translation);
        }
    }
}

pub struct Pan {
    base: Pair,
    translation: Pair,
    velocity: Pair,
    release_stretch: Pair,
    stretch_base: Pair,
    released_at: f64,
    dragging: bool,
}

impl Default for Pan {
    fn default() -> Self {
        Self {
            base: [0.0; 2],
            translation: [0.0; 2],
            velocity: [0.0; 2],
            release_stretch: [0.0; 2],
            stretch_base: [0.0; 2],
            released_at: -10.0,
            dragging: false,
        }
    }
}

impl Pan {
    pub const GLIDE: f64 = 0.35;

    pub fn is_dragging(&self) -> bool {
        self.dragging
    }

    pub fn begin(&mut self, time: f64) {
        if self.dragging {
            return;
        }
        self.base = self.offset(time);
        self.stretch_base = self.stretch(time);
        self.velocity = [0.0; 2];
        self.translation = [0.0; 2];
        self.dragging = true;
    }

    pub fn update(&mut self, translation: Pair) {
        if self.dragging {
            self.translation = translation;
        }
    }

    pub fn end(&mut self, translation: Pair, velocity: Pair, time: f64) {
        if !self.dragging {
            return;
        }
        for (i, t) in translation.into_iter().enumerate() {
            self.base[i] += t;
            self.release_stretch[i] = self.stretch_base[i] + t;
        }
        self.translation = [0.0; 2];
        self.dragging = false;
        self.velocity = velocity.map(|v| v.clamp(-2600.0, 2600.0));
        self.released_at = time;
    }

    pub fn offset(&self, time: f64) -> Pair {
        if self.dragging {
            return std::array::from_fn(|i| self.base[i] + self.translation[i]);
        }
        let k = Self::GLIDE * (1.0 - (-(time - self.released_at).max(0.0) / Self::GLIDE).exp());
        std::array::from_fn(|i| self.base[i] + self.velocity[i] * k)
    }

    pub fn stretch(&self, time: f64) -> Pair {
        if self.dragging {
            return std::array::from_fn(|i| self.stretch_base[i] + self.translation[i]);
        }
        let dt = (time - self.released_at).max(0.0);
        let k = (-dt / 0.22).exp() * (dt * 2.0 * std::f64::consts::PI / 0.85).cos();
        self.release_stretch.map(|v| v * k)
    }

    pub fn is_active(&self, time: f64) -> bool {
        self.dragging || time - self.released_at < 1.6
    }
}
