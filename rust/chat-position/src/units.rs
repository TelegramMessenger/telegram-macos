use crate::anchor::Line;
use crate::rows::RowSpec;

pub type Px = i64;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PixelScale {
    factor: i64,
}

impl PixelScale {
    pub const FACTOR_MIN: i64 = 1;
    pub const FACTOR_MAX: i64 = 64;
    pub const LIMIT_PX: Px = 1 << 53;
    pub const TWO: PixelScale = PixelScale { factor: 2 };

    #[inline]
    pub const fn new(factor: i64) -> Self {
        let clamped = if factor < Self::FACTOR_MIN {
            Self::FACTOR_MIN
        } else if factor > Self::FACTOR_MAX {
            Self::FACTOR_MAX
        } else {
            factor
        };
        Self { factor: clamped }
    }

    #[inline]
    pub fn from_backing_scale(backing_scale: f64) -> Self {
        let rounded = if backing_scale.is_finite() { backing_scale.round() } else { 1.0 };
        let bounded = rounded.max(Self::FACTOR_MIN as f64).min(Self::FACTOR_MAX as f64);
        Self::new(bounded as i64)
    }

    #[inline]
    pub const fn try_from_factor(factor: i64) -> Option<Self> {
        if factor >= Self::FACTOR_MIN && factor <= Self::FACTOR_MAX { Some(Self { factor }) } else { None }
    }

    #[inline]
    pub const fn factor(self) -> i64 {
        self.factor
    }

    #[inline]
    pub fn px(self, points: f64) -> Px {
        if !points.is_finite() {
            return 0;
        }
        let scaled = (points * (self.factor as f64)).round();
        let limit = Self::LIMIT_PX as f64;
        scaled.max(-limit).min(limit) as Px
    }

    #[inline]
    pub fn height_px(self, points: f64) -> Px {
        if !points.is_finite() {
            return self.factor;
        }
        let scaled = (points * (self.factor as f64)).ceil();
        scaled.max(0.0).min(RowSpec::MAX_HEIGHT_PX as f64) as Px
    }

    #[inline]
    pub fn points(self, px: Px) -> f64 {
        (px as f64) / (self.factor as f64)
    }

    #[inline]
    pub const fn rescale(self, px: Px, to: PixelScale) -> Px {
        let numerator = (px as i128) * (to.factor as i128);
        let half = (self.factor / 2) as i128;
        let adjusted = if numerator >= 0 { numerator + half } else { numerator - half };
        let res = adjusted / (self.factor as i128);
        if res < i64::MIN as i128 {
            i64::MIN
        } else if res > i64::MAX as i128 {
            i64::MAX
        } else {
            res as Px
        }
    }

    #[inline]
    pub const fn epsilon_px(self) -> Px {
        self.factor / 2
    }
}

#[derive(Clone, Copy, Debug, PartialEq, PartialOrd)]
pub struct PositionTime {
    pub seconds: f64,
}

impl PositionTime {
    #[inline]
    pub const fn new(seconds: f64) -> Self {
        Self { seconds }
    }

    #[inline]
    pub fn adding(self, interval: f64) -> Self {
        Self { seconds: self.seconds + interval }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Lines {
    pub viewport_px: Px,
    pub top_px: Px,
    pub bottom_px: Px,
    pub rest_gap_px: Px,
    pub top_clearance_px: Px,
    pub scale: PixelScale,
}

impl Lines {
    #[inline]
    pub const fn new(
        viewport_px: Px,
        top_px: Px,
        bottom_px: Px,
        rest_gap_px: Px,
        top_clearance_px: Px,
        scale: PixelScale,
    ) -> Self {
        Self { viewport_px, top_px, bottom_px, rest_gap_px, top_clearance_px, scale }
    }

    #[inline]
    pub const fn mid_px(self) -> Px {
        floor_div_2_sum(self.top_px, self.bottom_px)
    }

    #[inline]
    pub const fn readable_px(self) -> Px {
        self.bottom_px.saturating_sub(self.top_px)
    }

    #[inline]
    pub const fn pin_line_px(self) -> Px {
        self.bottom_px.saturating_sub(self.rest_gap_px)
    }

    #[inline]
    pub const fn epsilon_px(self) -> Px {
        self.scale.epsilon_px()
    }

    #[inline]
    pub const fn y(self, line: Line) -> Px {
        match line {
            Line::Top => self.top_px,
            Line::Mid => self.mid_px(),
            Line::Bottom => self.bottom_px,
        }
    }

    #[inline]
    pub fn visible_px(self, screen_top: Px, screen_bottom: Px) -> Px {
        let top = screen_top.max(self.top_px) as i128;
        let bottom = screen_bottom.min(self.bottom_px) as i128;
        let diff = bottom - top;
        if diff <= 0 {
            0
        } else if diff > i64::MAX as i128 {
            i64::MAX
        } else {
            diff as Px
        }
    }

    #[inline]
    pub fn is_visible(self, screen_top: Px, screen_bottom: Px) -> bool {
        self.visible_px(screen_top, screen_bottom) > 0
    }

    #[inline]
    pub const fn is_fully_visible(self, screen_top: Px, screen_bottom: Px) -> bool {
        screen_top >= self.top_px && screen_bottom <= self.bottom_px
    }
}

#[inline(always)]
pub(crate) const fn floor_div_2_sum(a: Px, b: Px) -> Px {
    (((a as i128) + (b as i128)) >> 1) as Px
}

#[inline(always)]
pub(crate) const fn clamp_i128(v: i128) -> Px {
    if v < i64::MIN as i128 {
        i64::MIN
    } else if v > i64::MAX as i128 {
        i64::MAX
    } else {
        v as Px
    }
}

#[inline(always)]
pub(crate) const fn within_epsilon(a: Px, b: Px, epsilon: Px) -> bool {
    if epsilon < 0 { false } else { a.abs_diff(b) <= epsilon as u64 }
}
