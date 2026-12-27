use crate::anchor::ScreenAnchor;
use crate::events::PageDirection;
use crate::intent::{HighlightRequest, HistoryRef, IntentId};
use crate::mode::ModeSummary;
use crate::placement::PinTarget;
use crate::rows::RowKey;
use crate::timers::{TimerKind, TimerRequest};
use crate::transaction::MotionCurve;
use crate::units::{PositionTime, Px};

#[derive(Clone, Debug, PartialEq)]
pub struct Decision {
    pub sequence: u64,
    pub offset_px: Px,
    pub anchor: DecisionAnchor,
    pub motion: Motion,
    pub navigation: NavigationCommand,
    pub ended: Vec<NavigationEnd>,
    pub highlights: Vec<HighlightCommand>,
    pub timers: Vec<TimerRequest>,
    pub cancelled_timers: Vec<TimerKind>,
    pub requests: Vec<AdapterRequest>,
    pub mode: ModeSummary,
    pub bottom_slack_px: Px,
    pub changes_geometry: bool,
    pub applied_intents: Vec<IntentId>,
    pub hold_release: Option<HoldRelease>,
    pub instant_reason: Option<InstantReason>,
    pub pin_follow: Option<PinFollow>,
}

impl Decision {
    pub const fn new(sequence: u64, offset_px: Px) -> Self {
        Self {
            sequence,
            offset_px,
            anchor: DecisionAnchor::None,
            motion: Motion::Instant,
            navigation: NavigationCommand::None,
            ended: Vec::new(),
            highlights: Vec::new(),
            timers: Vec::new(),
            cancelled_timers: Vec::new(),
            requests: Vec::new(),
            mode: ModeSummary::EMPTY,
            bottom_slack_px: 0,
            changes_geometry: false,
            applied_intents: Vec::new(),
            hold_release: None,
            instant_reason: None,
            pin_follow: None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PinFollow {
    pub from_offset_px: Px,
    pub held: ScreenAnchor,
    pub curve: MotionCurve,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HoldRelease {
    UserInput = 0,
    NewerIntent = 1,
    HeldRowDeleted = 2,
    PromptSlackExhausted = 7,
    YieldAtNewestEdge = 8,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum InstantReason {
    OpeningFrameZero = 0,
    InstantPlacement = 1,
    Reflow = 2,
    ViewportHeight = 3,
    Scale = 4,
    Hidden = 5,
    ReducedMotion = 6,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum DecisionAnchor {
    None,
    Edge(PinTarget),
    Point(ScreenAnchor),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Motion {
    Instant,
    Animated(MotionCurve),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum NavigationCommand {
    None,
    Start(NavigationStart),
    Retarget(NavigationRetarget),
    Cancel(IntentId),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NavigationStart {
    pub id: IntentId,
    pub target_offset_px: Px,
    pub style: NavigationStyle,
    pub curve: MotionCurve,
    pub toward_newest_edge: bool,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum NavigationStyle {
    Auto = 0,
    Carousel = 1,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NavigationRetarget {
    pub id: IntentId,
    pub target_offset_px: Px,
    pub minimum_remaining: f64,
    pub toward_newest_edge: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct NavigationEnd {
    pub id: IntentId,
    pub landed: bool,
    pub reason: NavigationEndReason,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum NavigationEndReason {
    Landed = 0,
    NoMotion = 1,
    UserInput = 2,
    Superseded = 3,
    TargetDeleted = 4,
    Missing = 5,
    Cancelled = 6,
    Dropped = 8,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HighlightStart {
    pub key: RowKey,
    pub id: IntentId,
    pub started_at: PositionTime,
    pub request: HighlightRequest,
    pub duration: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum HighlightCommand {
    Start(HighlightStart),
    Moved { from: RowKey, to: RowKey, id: IntentId },
    FadeOut { key: RowKey, id: IntentId, from: PositionTime, duration: f64 },
    Clear { key: RowKey, id: IntentId },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum WindowTarget {
    Around(HistoryRef),
    Newest,
    Oldest,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ToastKind {
    MessageNotFound = 0,
    QuoteNotFound = 1,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum AdapterRequest {
    LoadPage(PageDirection),
    LoadWindow { target: WindowTarget, for_intent: IntentId },
    CancelWindow(IntentId),
    Progress { id: IntentId, visible: bool },
    Toast(ToastKind),
    Flight { key: RowKey, allowed: bool },
}
