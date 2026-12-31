use crate::change_location::ChangeLocation;
use crate::intent::{Intent, IntentId};
use crate::placement::FocusRect;
use crate::rows::{HistoryOrder, RowFlags, RowKey, RowSpec};
use crate::units::{Lines, Px};

#[derive(Clone, Debug, PartialEq)]
pub struct PositionTransaction {
    pub ops: Vec<RowOp>,
    pub window: Option<WindowEdges>,
    pub lines: Option<Lines>,
    pub lines_curve: Option<MotionCurve>,
    pub intents: Vec<Intent>,
    pub resolutions: Vec<TargetResolution>,
    pub animation: TransactionAnimation,
    pub cause: TransactionCause,
}

impl Default for PositionTransaction {
    fn default() -> Self {
        Self::new()
    }
}

impl PositionTransaction {
    pub const fn new() -> Self {
        Self {
            ops: Vec::new(),
            window: None,
            lines: None,
            lines_curve: None,
            intents: Vec::new(),
            resolutions: Vec::new(),
            animation: TransactionAnimation::Structural,
            cause: TransactionCause::History,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct WindowEdges {
    pub contains_oldest: bool,
    pub contains_newest: bool,
}

impl WindowEdges {
    pub const WHOLE: WindowEdges = WindowEdges { contains_oldest: true, contains_newest: true };

    #[inline]
    pub const fn new(contains_oldest: bool, contains_newest: bool) -> Self {
        Self { contains_oldest, contains_newest }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum RowOp {
    Insert { rows: Vec<RowSpec>, at: InsertPoint },
    Delete(Vec<RowKey>),
    Update { key: RowKey, height_px: Px, order: Option<HistoryOrder>, location: ChangeLocation, by_user: bool },
    Rename { key: RowKey, to: RowKey },
    Regroup { members: Vec<RowKey>, into: RowSpec, location: ChangeLocation },
    ReplaceWindow(Vec<RowSpec>),
    SetFlags(RowKey, RowFlags),
    Move { key: RowKey, to: InsertPoint, order: Option<HistoryOrder> },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum InsertPoint {
    Start,
    End,
    Index(isize),
    After(RowKey),
    Before(RowKey),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TargetResolution {
    Found(IntentId, RowKey, Option<FocusRect>),
    QuoteMissing(IntentId, RowKey),
    Missing(IntentId),
}

impl TargetResolution {
    #[inline]
    pub const fn intent_id(self) -> IntentId {
        match self {
            TargetResolution::Found(id, _, _)
            | TargetResolution::QuoteMissing(id, _)
            | TargetResolution::Missing(id) => id,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TransactionAnimation {
    Structural,
    Instant,
    Curve(MotionCurve),
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TransactionCause {
    History = 0,
    Opening = 1,
    Remainder = 2,
    PageOlder = 3,
    PageNewer = 4,
    Theme = 5,
    Width = 6,
    Scale = 7,
    Insets = 8,
    Loading = 9,
    Send = 10,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum MotionCurve {
    EaseOut { duration: f64 },
    Bezier { x1: f64, y1: f64, x2: f64, y2: f64, duration: f64 },
    Spring { mass: f64, stiffness: f64, damping: f64, duration: f64, delay: f64 },
}

impl MotionCurve {
    pub const ROWS: MotionCurve = MotionCurve::EaseOut { duration: 0.2 };
    pub const NAVIGATION: MotionCurve = Self::navigation(0.35);

    #[inline]
    pub const fn navigation(duration: f64) -> Self {
        let overshoot: f32 = 1.0_f32 + 0.4_f32 / 3.0_f32;
        MotionCurve::Bezier { x1: 0.5, y1: overshoot as f64, x2: 1.0, y2: 1.0, duration }
    }

    #[inline]
    pub fn duration(self) -> f64 {
        match self {
            MotionCurve::EaseOut { duration } | MotionCurve::Bezier { duration, .. } => duration,
            MotionCurve::Spring { duration, delay, .. } => duration + delay,
        }
    }
}
