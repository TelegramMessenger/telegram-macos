use crate::placement::FocusRect;
use crate::rows::{HistoryOrder, RowKey};
use crate::units::Px;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct IntentId(pub u64);

impl IntentId {
    #[inline]
    pub const fn new(raw: u64) -> Self {
        Self(raw)
    }

    #[inline]
    pub const fn raw(self) -> u64 {
        self.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Intent {
    pub id: IntentId,
    pub kind: IntentKind,
}

impl Intent {
    #[inline]
    pub const fn new(id: IntentId, kind: IntentKind) -> Self {
        Self { id, kind }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum IntentKind {
    Open(Opening),
    Jump(Jump),
    GoDown,
    ToNewest(ToNewest),
    ToOldest { animated: bool },
    KeepInPlace(RowKey),
    Reveal { key: RowKey, animated: bool },
    PromptHold { key: RowKey, gap_px: Px },
    OwnSend(RowKey),
    Reselect,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Opening {
    pub placement: OpeningPlacement,
    pub highlight: Option<HighlightRequest>,
}

impl Opening {
    #[inline]
    pub const fn new(placement: OpeningPlacement, highlight: Option<HighlightRequest>) -> Self {
        Self { placement, highlight }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum OpeningPlacement {
    Newest,
    Unread { divider: RowKey },
    Saved { key: RowKey, distance_px: Px, order: HistoryOrder },
    Focus(RowKey, Option<FocusRect>),
    AnchorOnly(RowKey),
    Oldest,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Jump {
    pub target: JumpTarget,
    pub placement: JumpPlacement,
    pub rect: Option<FocusRect>,
    pub animated: bool,
    pub highlight: Option<HighlightRequest>,
    pub skips_when_fully_visible: bool,
}

impl Jump {
    #[inline]
    pub const fn new(
        target: JumpTarget,
        placement: JumpPlacement,
        rect: Option<FocusRect>,
        animated: bool,
        highlight: Option<HighlightRequest>,
        skips_when_fully_visible: bool,
    ) -> Self {
        Self { target, placement, rect, animated, highlight, skips_when_fully_visible }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum JumpTarget {
    Loaded(RowKey),
    Unloaded(HistoryRef),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct HistoryRef(pub u64);

impl HistoryRef {
    #[inline]
    pub const fn new(raw: u64) -> Self {
        Self(raw)
    }

    #[inline]
    pub const fn raw(self) -> u64 {
        self.0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum JumpPlacement {
    Center,
    Top { gap_px: Px },
    MinimalVisible,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct ToNewest {
    pub animated: bool,
    pub reason: ToNewestReason,
}

impl ToNewest {
    #[inline]
    pub const fn new(animated: bool, reason: ToNewestReason) -> Self {
        Self { animated, reason }
    }
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ToNewestReason {
    GoDown = 0,
    Send = 1,
    Reselect = 2,
    Other = 3,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct HighlightRequest {
    pub kind: HighlightKind,
    pub payload: u64,
}

impl HighlightRequest {
    #[inline]
    pub const fn new(kind: HighlightKind, payload: u64) -> Self {
        Self { kind, payload }
    }
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HighlightKind {
    Message = 0,
    Quote = 1,
    Inner = 2,
}
