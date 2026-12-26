use crate::anchor::Anchor;
use crate::engine_resolve::InstantSource;
use crate::input::UserInputKind;
use crate::intent::{IntentId, Jump, JumpPlacement};
use crate::mode::HoldReason;
use crate::placement::{FocusRect, Placement};
use crate::rows::RowKey;
use crate::units::PixelScale;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum AwaitedPlacement {
    Jump(Jump),
    Edge { placement: Placement, animated: bool },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum NavigationPhase {
    AwaitingWindow(AwaitedPlacement),
    Gliding,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum LandingMode {
    HeldStrict(HoldReason),
    Pinned,
    Reading,
    Prompt(IntentId),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct NavigationState {
    pub(crate) id: IntentId,
    pub(crate) placement: Placement,
    pub(crate) phase: NavigationPhase,
    pub(crate) landing: LandingMode,
    pub(crate) target_lost: bool,
    pub(crate) progress_shown: bool,
}

impl NavigationState {
    #[inline]
    pub(crate) const fn is_gliding(&self) -> bool {
        matches!(self.phase, NavigationPhase::Gliding)
    }

    #[inline]
    pub(crate) const fn is_awaiting(&self) -> bool {
        !self.is_gliding()
    }

    pub(crate) fn rescale(&mut self, old: PixelScale, new: PixelScale) {
        let scale_rect = |rect: FocusRect| FocusRect::new(old.rescale(rect.min_px, new), old.rescale(rect.max_px, new));
        match self.placement {
            Placement::Top { key, gap_px } => {
                self.placement = Placement::Top { key, gap_px: old.rescale(gap_px, new) };
            }
            Placement::Bottom { key, gap_px } => {
                self.placement = Placement::Bottom { key, gap_px: old.rescale(gap_px, new) };
            }
            Placement::Rect(key, rect) => {
                self.placement = Placement::Rect(key, scale_rect(rect));
            }
            Placement::NewestEdge
            | Placement::OldestEdge
            | Placement::Center(_)
            | Placement::MinimalVisible(_)
            | Placement::Keep(_) => {}
        }
        if let NavigationPhase::AwaitingWindow(AwaitedPlacement::Jump(mut jump)) = self.phase {
            if let JumpPlacement::Top { gap_px } = jump.placement {
                jump.placement = JumpPlacement::Top { gap_px: old.rescale(gap_px, new) };
            }
            jump.rect = jump.rect.map(scale_rect);
            self.phase = NavigationPhase::AwaitingWindow(AwaitedPlacement::Jump(jump));
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct TrackingState {
    pub(crate) kind: UserInputKind,
    pub(crate) serial: u64,
    pub(crate) pinned_newest_key: Option<RowKey>,
    pub(crate) pin_released: bool,
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct TrackedPoints {
    pub(crate) instant_source: InstantSource,
    pub(crate) instant: Option<Anchor>,
    pub(crate) mode: Option<Anchor>,
    pub(crate) viewport: Option<Anchor>,
    pub(crate) navigation_key: Option<RowKey>,
    pub(crate) navigation_lost: bool,
    pub(crate) pin_newest_key: Option<RowKey>,
    pub(crate) mode_handed_over: bool,
    pub(crate) instant_handed_over: bool,
}

impl TrackedPoints {
    #[inline]
    pub(crate) fn new(instant_source: InstantSource, mode: Option<Anchor>) -> Self {
        Self {
            instant_source,
            instant: None,
            mode,
            viewport: None,
            navigation_key: None,
            navigation_lost: false,
            pin_newest_key: None,
            mode_handed_over: false,
            instant_handed_over: false,
        }
    }

    #[inline]
    pub(crate) fn map_anchors(&mut self, mut transform: impl FnMut(Anchor) -> Anchor) {
        self.instant = self.instant.map(&mut transform);
        self.mode = self.mode.map(&mut transform);
        self.viewport = self.viewport.map(&mut transform);
    }
}
