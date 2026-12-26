use telegram_chat_position::*;

use super::curves;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RowResidualKind {
    Top,
    Height,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ContentResidualKind {
    Navigation,
    PinFollow,
    Compensation,
}

#[derive(Clone, Copy, Debug)]
pub struct SimResidual<K> {
    pub amount: f64,
    pub begin: f64,
    pub curve: MotionCurve,
    pub kind: K,
}

impl<K> SimResidual<K> {
    pub fn remaining(&self, t: f64) -> f64 {
        self.amount * (1.0 - curves::progress(self.curve, t - self.begin))
    }

    pub fn is_finished(&self, t: f64) -> bool {
        t - self.begin >= self.curve.duration()
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct RowResidualAmounts {
    pub top: f64,
    pub height: f64,
}

#[derive(Clone, Debug, Default)]
pub struct SimRowMotion {
    pub parts: Vec<SimResidual<RowResidualKind>>,
}

impl SimRowMotion {
    pub const NEGLIGIBLE: f64 = 0.001;

    pub fn is_empty(&self) -> bool {
        self.parts.is_empty()
    }

    pub fn amounts(&self, t: f64) -> RowResidualAmounts {
        let mut top = 0.0;
        let mut height = 0.0;
        for part in &self.parts {
            if part.kind == RowResidualKind::Top {
                top += part.remaining(t);
            } else {
                height += part.remaining(t);
            }
        }
        RowResidualAmounts { top, height }
    }

    pub fn restart(&mut self, top: f64, height: f64, t: f64, curve: MotionCurve) {
        let left = self.amounts(t);
        self.parts.clear();
        let next_top = top + left.top;
        let next_height = height + left.height;
        if next_top.abs() > Self::NEGLIGIBLE {
            self.parts.push(SimResidual { amount: next_top, begin: t, curve, kind: RowResidualKind::Top });
        }
        if next_height.abs() > Self::NEGLIGIBLE {
            self.parts.push(SimResidual { amount: next_height, begin: t, curve, kind: RowResidualKind::Height });
        }
    }

    pub fn prune(&mut self, t: f64) {
        self.parts.retain(|p| !p.is_finished(t));
    }

    pub fn following_edge(&self, bottom: bool) -> Self {
        let parts = self
            .parts
            .iter()
            .filter_map(|p| {
                if p.kind == RowResidualKind::Top {
                    Some(*p)
                } else if bottom {
                    Some(SimResidual { amount: p.amount, begin: p.begin, curve: p.curve, kind: RowResidualKind::Top })
                } else {
                    None
                }
            })
            .collect();
        Self { parts }
    }
}

#[derive(Clone, Debug, Default)]
pub struct SimContentMotion {
    pub residuals: Vec<SimResidual<ContentResidualKind>>,
}

impl SimContentMotion {
    pub fn is_empty(&self) -> bool {
        self.residuals.is_empty()
    }

    pub fn has_navigation(&self) -> bool {
        self.residuals.iter().any(|r| r.kind == ContentResidualKind::Navigation)
    }

    pub fn amount(&self, t: f64) -> f64 {
        self.residuals.iter().fold(0.0, |acc, r| acc + r.remaining(t))
    }

    pub fn add(&mut self, residual: SimResidual<ContentResidualKind>) {
        if residual.amount.abs() > SimRowMotion::NEGLIGIBLE {
            self.residuals.push(residual);
        }
    }

    pub fn restart(&mut self, amount: f64, t: f64, curve: MotionCurve) {
        let mut folded = amount;
        for r in &self.residuals {
            if r.kind != ContentResidualKind::Navigation {
                folded += r.remaining(t);
            }
        }
        self.residuals.retain(|r| r.kind == ContentResidualKind::Navigation);
        self.add(SimResidual { amount: folded, begin: t, curve, kind: ContentResidualKind::PinFollow });
    }

    pub fn remove_all(&mut self) {
        self.residuals.clear();
    }

    pub fn prune(&mut self, t: f64) {
        self.residuals.retain(|r| !r.is_finished(t));
    }
}
