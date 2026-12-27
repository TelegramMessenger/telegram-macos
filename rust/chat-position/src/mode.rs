use crate::anchor::Anchor;
use crate::input::UserInputKind;
use crate::intent::IntentId;
use crate::placement::{PinTarget, Placement};
use crate::units::Px;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(crate) enum Mode {
    Empty,
    Pinned(PinTarget),
    Held(Hold),
    Reading(Anchor),
}

impl Mode {
    #[inline]
    pub(crate) const fn reading_or_empty(anchor: Option<Anchor>) -> Self {
        match anchor {
            Some(a) => Mode::Reading(a),
            None => Mode::Empty,
        }
    }

    #[inline]
    pub(crate) fn mapping_anchor(self, transform: impl FnOnce(Anchor) -> Anchor) -> Self {
        match self {
            Mode::Reading(anchor) => Mode::Reading(transform(anchor)),
            Mode::Held(mut hold) => {
                hold.anchor = transform(hold.anchor);
                Mode::Held(hold)
            }
            Mode::Empty | Mode::Pinned(_) => self,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(crate) struct Hold {
    pub(crate) anchor: Anchor,
    pub(crate) reason: HoldReason,
    pub(crate) yields_at_newest_edge: bool,
    pub(crate) allows_bottom_slack: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(crate) enum HoldReason {
    Opening(IntentId, OpeningKind),
    Jump(IntentId),
    Prompt(IntentId),
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub(crate) enum OpeningKind {
    Unread = 0,
    Saved = 1,
    Focus = 2,
    AnchorOnly = 3,
    Oldest = 4,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ModeKind {
    Empty = 0,
    Pinned = 1,
    Held = 2,
    Reading = 3,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HoldKind {
    OpeningUnread = 0,
    OpeningSaved = 1,
    OpeningFocus = 2,
    OpeningAnchorOnly = 3,
    OpeningOldest = 4,
    Jump = 5,
    Prompt = 7,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct ModeSummary {
    pub kind: ModeKind,
    pub anchor: Option<Anchor>,
    pub hold: Option<HoldKind>,
    pub pin: Option<PinTarget>,
    pub navigating: Option<IntentId>,
    pub navigation_placement: Option<Placement>,
    pub awaiting_window: bool,
    pub tracking: Option<UserInputKind>,
    pub bottom_slack_px: Px,
}

impl ModeSummary {
    pub const EMPTY: ModeSummary = ModeSummary {
        kind: ModeKind::Empty,
        anchor: None,
        hold: None,
        pin: None,
        navigating: None,
        navigation_placement: None,
        awaiting_window: false,
        tracking: None,
        bottom_slack_px: 0,
    };
}

impl Default for ModeSummary {
    fn default() -> Self {
        Self::EMPTY
    }
}
