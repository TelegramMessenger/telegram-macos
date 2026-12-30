#![forbid(unsafe_code)]

pub mod anchor;
pub mod change_location;
pub mod configuration;
pub mod decision;
pub mod engine;
mod engine_input;
mod engine_intents;
mod engine_ops;
mod engine_resolve;
pub mod events;
mod height_tree;
mod highlight;
pub mod input;
pub mod intent;
pub mod intent_ledger;
mod key_map;
pub mod mode;
mod navigation;
mod pages;
pub mod placement;
pub mod row_geometry;
pub mod row_plan;
pub mod rows;
pub mod scroll_target;
pub mod snapshot;
pub mod timers;
pub mod transaction;
pub mod units;

pub use anchor::{Anchor, Line, PresentedPoint, ScreenAnchor};
pub use change_location::ChangeLocation;
pub use configuration::{MotionPolicy, PositionConfiguration};
pub use decision::{
    AdapterRequest, Decision, DecisionAnchor, HighlightCommand, HighlightStart, HoldRelease, InstantReason, Motion,
    NavigationCommand, NavigationEnd, NavigationEndReason, NavigationRetarget, NavigationStart, NavigationStyle,
    PinFollow, ToastKind, WindowTarget,
};
pub use engine::PositionEngine;
pub use events::{PageDirection, PositionEvent};
pub use input::{InputPhase, UserInputKind};
pub use intent::{
    HighlightKind, HighlightRequest, HistoryRef, Intent, IntentId, IntentKind, Jump, JumpPlacement, JumpTarget,
    Opening, OpeningPlacement, ToNewest, ToNewestReason,
};
pub use intent_ledger::IntentLedger;
pub use mode::{HoldKind, ModeKind, ModeSummary};
pub use placement::{EdgeClamp, FocusRect, PinTarget, Placement, PlacementFrame, PlacementResult};
pub use row_geometry::{RowGeometry, RowHit};
pub use rows::{HistoryOrder, RowFlags, RowKey, RowSpec};
pub use scroll_target::{
    AskedPosition, MessageKey, MessageOrder, ResolvedScroll, ScrollAnchor, ScrollTarget, ViewRow, resolve_scroll,
};
pub use snapshot::Snapshot;
pub use timers::{TimerKind, TimerRequest};
pub use transaction::{
    InsertPoint, MotionCurve, PositionTransaction, RowOp, TargetResolution, TransactionAnimation, TransactionCause,
    WindowEdges,
};
pub use units::{Lines, PixelScale, PositionTime, Px};
