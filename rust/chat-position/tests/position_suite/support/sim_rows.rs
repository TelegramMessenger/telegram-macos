use telegram_chat_position::*;

use super::curves;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LocationInverse {
    pub location: ChangeLocation,
    pub old_height_px: Px,
    pub new_height_px: Px,
}

impl LocationInverse {
    pub fn identity(height_px: Px) -> Self {
        Self { location: ChangeLocation::At(0), old_height_px: height_px, new_height_px: height_px }
    }

    pub fn collapses(&self, p: f64) -> bool {
        if self.new_height_px >= self.old_height_px {
            return false;
        }
        if self.location != ChangeLocation::Reflow && p >= (self.new_height_px as f64) - 1.0 {
            return true;
        }
        match self.location {
            ChangeLocation::End | ChangeLocation::Whole => p >= (self.new_height_px as f64) - 1.0,
            ChangeLocation::Start => p <= 1.0,
            ChangeLocation::At(y) => (p - (y as f64)).abs() <= 1.0,
            ChangeLocation::Reflow => false,
        }
    }

    pub fn old_point(&self, p: f64) -> f64 {
        let old_h = self.old_height_px as f64;
        let delta = (self.new_height_px - self.old_height_px) as f64;
        match self.location {
            ChangeLocation::End | ChangeLocation::Whole => p.min(old_h),
            ChangeLocation::Start => p - delta,
            ChangeLocation::At(at) => {
                let y = at as f64;
                if p < y {
                    p
                } else if delta >= 0.0 && p < y + delta {
                    y
                } else {
                    p - delta
                }
            }
            ChangeLocation::Reflow => {
                if self.new_height_px > 0 { p * old_h / (self.new_height_px as f64) } else { 0.0 }
            }
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct MorphStage {
    pub inverse: LocationInverse,
    pub begin: f64,
    pub curve: MotionCurve,
    pub carried: f64,
}

impl MorphStage {
    pub fn remaining(&self, t: f64) -> f64 {
        1.0 - curves::progress(self.curve, t - self.begin)
    }

    pub fn is_finished(&self, t: f64) -> bool {
        t - self.begin >= self.curve.duration()
    }
}

#[derive(Clone, Debug, Default)]
pub struct InnerMorph {
    pub stages: Vec<MorphStage>,
}

impl InnerMorph {
    pub fn add(&mut self, inverse: LocationInverse, t: f64, curve: MotionCurve) {
        if let Some(last) = self.stages.last_mut() {
            last.carried = last.remaining(t);
            if let Some(cut) = self.stages.iter().rposition(|s| s.carried == 0.0) {
                self.stages.drain(0..=cut);
            }
        }
        self.stages.push(MorphStage { inverse, begin: t, curve, carried: 1.0 });
    }

    pub fn presented_point(&self, p: f64, t: f64) -> f64 {
        let Some(newest) = self.stages.last() else { return p };
        let mut coordinates = vec![0.0; self.stages.len() + 1];
        coordinates[self.stages.len()] = p;
        for k in (0..self.stages.len()).rev() {
            coordinates[k] = self.stages[k].inverse.old_point(coordinates[k + 1]);
        }
        let mut presented = coordinates[0];
        for k in 1..self.stages.len() {
            presented = coordinates[k] + (presented - coordinates[k]) * self.stages[k - 1].carried;
        }
        p + (presented - p) * newest.remaining(t)
    }

    pub fn is_finished(&self, t: f64) -> bool {
        self.stages.last().map_or(true, |s| s.is_finished(t))
    }
}
