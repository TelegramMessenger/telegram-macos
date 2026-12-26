use crate::intent::IntentId;
use crate::units::PositionTime;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TimerKind {
    HighlightEnd(IntentId),
    HighlightFadeEnd(IntentId),
    ShowProgress(IntentId),
    InputIdle(u64),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TimerRequest {
    pub kind: TimerKind,
    pub at: PositionTime,
}

impl TimerRequest {
    #[inline]
    pub const fn new(kind: TimerKind, at: PositionTime) -> Self {
        Self { kind, at }
    }
}
