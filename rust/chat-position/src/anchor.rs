use crate::rows::RowKey;
use crate::units::Px;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Line {
    Top = 0,
    Mid = 1,
    Bottom = 2,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Anchor {
    pub key: RowKey,
    pub point_px: Px,
    pub line: Line,
    pub distance_px: Px,
}

impl Anchor {
    #[inline]
    pub const fn new(key: RowKey, point_px: Px, line: Line, distance_px: Px) -> Self {
        Self { key, point_px, line, distance_px }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct ScreenAnchor {
    pub key: RowKey,
    pub index: usize,
    pub point_px: Px,
    pub screen_y_px: Px,
}

impl ScreenAnchor {
    #[inline]
    pub const fn new(key: RowKey, index: usize, point_px: Px, screen_y_px: Px) -> Self {
        Self { key, index, point_px, screen_y_px }
    }

    #[inline]
    pub const fn row_top_screen_y_px(self) -> Px {
        self.screen_y_px.saturating_sub(self.point_px)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PresentedPoint {
    pub key: RowKey,
    pub point_px: Px,
    pub screen_y_px: Px,
}

impl PresentedPoint {
    #[inline]
    pub const fn new(key: RowKey, point_px: Px, screen_y_px: Px) -> Self {
        Self { key, point_px, screen_y_px }
    }
}
