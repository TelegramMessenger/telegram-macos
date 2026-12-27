use crate::anchor::PresentedPoint;
use crate::units::{PositionTime, Px};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Snapshot {
    pub time: PositionTime,
    pub model_offset_px: Px,
    pub presented_offset_px: Px,
    pub top: Option<PresentedPoint>,
    pub is_visible: bool,
}

impl Snapshot {
    #[inline]
    pub const fn new(
        time: PositionTime,
        model_offset_px: Px,
        presented_offset_px: Px,
        top: Option<PresentedPoint>,
        is_visible: bool,
    ) -> Self {
        Self { time, model_offset_px, presented_offset_px, top, is_visible }
    }
}
