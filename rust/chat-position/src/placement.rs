use std::ops::RangeInclusive;

use crate::anchor::{Anchor, Line};
use crate::row_geometry::{RowGeometry, RowHit};
use crate::rows::{RowFlags, RowKey};
use crate::units::{Lines, Px, clamp_i128, floor_div_2_sum};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PinTarget {
    pub revealed_trailing_px: Px,
}

impl PinTarget {
    pub const TUCKED: PinTarget = PinTarget { revealed_trailing_px: 0 };

    #[inline]
    pub const fn new(revealed_trailing_px: Px) -> Self {
        Self { revealed_trailing_px }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct FocusRect {
    pub min_px: Px,
    pub max_px: Px,
}

impl FocusRect {
    #[inline]
    pub const fn new(min_px: Px, max_px: Px) -> Self {
        Self { min_px, max_px }
    }

    #[inline]
    pub const fn mid_px(self) -> Px {
        floor_div_2_sum(self.min_px, self.max_px)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Placement {
    NewestEdge,
    OldestEdge,
    Top { key: RowKey, gap_px: Px },
    Bottom { key: RowKey, gap_px: Px },
    Center(RowKey),
    Rect(RowKey, FocusRect),
    MinimalVisible(RowKey),
    Keep(RowKey),
}

impl Placement {
    #[inline]
    pub const fn key(self) -> Option<RowKey> {
        match self {
            Placement::NewestEdge | Placement::OldestEdge => None,
            Placement::Top { key, .. }
            | Placement::Bottom { key, .. }
            | Placement::Center(key)
            | Placement::Rect(key, _)
            | Placement::MinimalVisible(key)
            | Placement::Keep(key) => Some(key),
        }
    }

    #[inline]
    pub const fn replacing_key(self, key: RowKey) -> Self {
        match self {
            Placement::NewestEdge | Placement::OldestEdge => self,
            Placement::Top { gap_px, .. } => Placement::Top { key, gap_px },
            Placement::Bottom { gap_px, .. } => Placement::Bottom { key, gap_px },
            Placement::Center(_) => Placement::Center(key),
            Placement::Rect(_, rect) => Placement::Rect(key, rect),
            Placement::MinimalVisible(_) => Placement::MinimalVisible(key),
            Placement::Keep(_) => Placement::Keep(key),
        }
    }
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum EdgeClamp {
    Newest = 0,
    Oldest = 1,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PlacementFrame {
    pub lines: Lines,
    pub offset_px: Px,
    pub bottom_slack_px: Px,
    pub pin: PinTarget,
    pub scan_limit: usize,
}

impl PlacementFrame {
    #[inline]
    pub const fn new(lines: Lines, offset_px: Px, bottom_slack_px: Px, pin: PinTarget, scan_limit: usize) -> Self {
        Self { lines, offset_px, bottom_slack_px, pin, scan_limit }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct PlacementResult {
    pub offset_px: Px,
    pub landing: Option<Anchor>,
    pub clamp: Option<EdgeClamp>,
}

impl PlacementResult {
    #[inline]
    pub const fn new(offset_px: Px, landing: Option<Anchor>, clamp: Option<EdgeClamp>) -> Self {
        Self { offset_px, landing, clamp }
    }
}

impl RowGeometry {
    #[inline]
    pub fn scroll_range(&self, frame: PlacementFrame) -> RangeInclusive<Px> {
        let newest = clamp_i128(
            (self.total_px() as i128) + (frame.bottom_slack_px as i128) - (frame.lines.pin_line_px() as i128),
        );
        let oldest = clamp_i128(-(frame.lines.top_px as i128)).min(newest);
        oldest..=newest
    }

    #[inline]
    pub fn pin_offset(&self, frame: PlacementFrame) -> Px {
        let newest = *self.scroll_range(frame).end();
        let Some(pin_row) = self.last_pin_target(frame.scan_limit) else {
            return newest;
        };
        let has_trailing_sponsored = pin_row.index() + 1 < self.count();
        if has_trailing_sponsored && pin_row.bottom_px() < frame.lines.readable_px() {
            return newest;
        }
        let candidate = clamp_i128(
            (pin_row.bottom_px() as i128) - (frame.lines.pin_line_px() as i128)
                + (frame.pin.revealed_trailing_px as i128),
        );
        candidate.min(newest)
    }

    #[inline]
    pub fn top_clearance(&self, hit: &RowHit, lines: Lines) -> Px {
        if hit.flags().is_disjoint(RowFlags::CLEARANCE_EXEMPT) { lines.top_clearance_px } else { 0 }
    }

    #[inline]
    pub fn solve(&self, anchor: Anchor, lines: Lines) -> Option<Px> {
        let top = self.top_px(anchor.key)?;
        Some(clamp_i128(
            (top as i128) + (anchor.point_px as i128) - (lines.y(anchor.line) as i128) - (anchor.distance_px as i128),
        ))
    }

    #[inline]
    pub fn rebase(&self, anchor: Anchor, offset: Px, lines: Lines) -> Anchor {
        let Some(top) = self.top_px(anchor.key) else {
            return anchor;
        };
        let mut rebased = anchor;
        rebased.distance_px =
            clamp_i128((top as i128) + (anchor.point_px as i128) - (offset as i128) - (lines.y(anchor.line) as i128));
        rebased
    }

    pub fn place(&self, placement: Placement, frame: PlacementFrame) -> Option<PlacementResult> {
        let lines = frame.lines;
        let (raw_offset, raw_landing) = match placement {
            Placement::NewestEdge => (self.pin_offset(frame), None),
            Placement::OldestEdge => {
                (clamp_i128(-(lines.top_px as i128)), self.first().map(|h| Anchor::new(h.key(), 0, Line::Top, 0)))
            }
            Placement::Top { key, gap_px } => {
                let hit = self.hit(key)?;
                self.top_placement(&hit, gap_px.max(self.top_clearance(&hit, lines)), lines)
            }
            Placement::Bottom { key, gap_px } => {
                let hit = self.hit(key)?;
                let off = clamp_i128((hit.bottom_px() as i128) - ((lines.bottom_px as i128) - (gap_px as i128)));
                (off, Some(Anchor::new(key, hit.height_px(), Line::Bottom, clamp_i128(-(gap_px as i128)))))
            }
            Placement::Center(key) => {
                let hit = self.hit(key)?;
                self.center_placement(&hit, lines)
            }
            Placement::Rect(key, rect) => {
                let hit = self.hit(key)?;
                if hit.height_px() <= lines.readable_px() {
                    self.center_placement(&hit, lines)
                } else {
                    let mid = rect.mid_px();
                    let wanted = clamp_i128((hit.top_px() as i128) + (mid as i128) - (lines.mid_px() as i128));
                    let lowest = clamp_i128(
                        (hit.top_px() as i128) - ((lines.top_px as i128) + (self.top_clearance(&hit, lines) as i128)),
                    );
                    let highest = clamp_i128((hit.bottom_px() as i128) - (lines.bottom_px as i128));
                    let offset = lowest.max(wanted.min(highest));
                    let dist = clamp_i128(
                        (hit.top_px() as i128) + (mid as i128) - (offset as i128) - (lines.mid_px() as i128),
                    );
                    (offset, Some(Anchor::new(key, mid, Line::Mid, dist)))
                }
            }
            Placement::MinimalVisible(key) => {
                let hit = self.hit(key)?;
                let current = frame.offset_px;
                let screen_top = clamp_i128((hit.top_px() as i128) - (current as i128));
                let screen_bottom = clamp_i128((screen_top as i128) + (hit.height_px() as i128));
                let offset = if lines.is_fully_visible(screen_top, screen_bottom) {
                    current
                } else if hit.height_px() > lines.readable_px() || screen_top < lines.top_px {
                    clamp_i128((hit.top_px() as i128) - (lines.top_px as i128))
                } else {
                    clamp_i128((hit.bottom_px() as i128) - (lines.bottom_px as i128))
                };
                let dist = clamp_i128((hit.top_px() as i128) - (offset as i128) - (lines.top_px as i128));
                (offset, Some(Anchor::new(key, 0, Line::Top, dist)))
            }
            Placement::Keep(key) => {
                let hit = self.hit(key)?;
                let dist = clamp_i128((hit.top_px() as i128) - (frame.offset_px as i128) - (lines.top_px as i128));
                (frame.offset_px, Some(Anchor::new(key, 0, Line::Top, dist)))
            }
        };
        let range = self.scroll_range(frame);
        let offset = raw_offset.max(*range.start()).min(*range.end());
        if offset == raw_offset {
            return Some(PlacementResult { offset_px: offset, landing: raw_landing, clamp: None });
        }
        let clamp = if raw_offset > offset { EdgeClamp::Newest } else { EdgeClamp::Oldest };
        Some(PlacementResult {
            offset_px: offset,
            landing: raw_landing.map(|a| self.rebase(a, offset, lines)),
            clamp: Some(clamp),
        })
    }

    #[inline]
    fn top_placement(&self, hit: &RowHit, gap: Px, lines: Lines) -> (Px, Option<Anchor>) {
        let off = clamp_i128((hit.top_px() as i128) - ((lines.top_px as i128) + (gap as i128)));
        (off, Some(Anchor::new(hit.key(), 0, Line::Top, gap)))
    }

    #[inline]
    fn center_placement(&self, hit: &RowHit, lines: Lines) -> (Px, Option<Anchor>) {
        if hit.height_px() > lines.readable_px() {
            return self.top_placement(hit, self.top_clearance(hit, lines), lines);
        }
        let point = hit.height_px() / 2;
        let off = clamp_i128((hit.top_px() as i128) + (point as i128) - (lines.mid_px() as i128));
        (off, Some(Anchor::new(hit.key(), point, Line::Mid, 0)))
    }
}
