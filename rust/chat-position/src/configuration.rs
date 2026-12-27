use crate::transaction::MotionCurve;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum MotionPolicy {
    Standard = 0,
    Reduced = 1,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PositionConfiguration {
    pub navigation_curve: MotionCurve,
    pub row_curve: MotionCurve,
    pub settle_curve: MotionCurve,
    pub motion: MotionPolicy,
    pub resume_minimum: f64,
    pub highlight_duration: f64,
    pub supersede_fade: f64,
    pub interrupted_visible_points: f64,
    pub page_ahead_viewports: i64,
    pub progress_delay: f64,
    pub anchor_scan_limit: usize,
    pub records_first_key: bool,
}

impl PositionConfiguration {
    pub const fn new() -> Self {
        Self {
            navigation_curve: MotionCurve::NAVIGATION,
            row_curve: MotionCurve::ROWS,
            settle_curve: MotionCurve::EaseOut { duration: 0.2 },
            motion: MotionPolicy::Standard,
            resume_minimum: 0.15,
            highlight_duration: 1.0,
            supersede_fade: 0.15,
            interrupted_visible_points: 10.0,
            page_ahead_viewports: 2,
            progress_delay: 0.05,
            anchor_scan_limit: 64,
            records_first_key: true,
        }
    }
}

impl Default for PositionConfiguration {
    fn default() -> Self {
        Self::new()
    }
}
