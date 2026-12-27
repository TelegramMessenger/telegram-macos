#![forbid(unsafe_code)]

pub mod classifier;
pub mod event;
mod fx_hash;
pub mod motion_planner;
pub mod row;
pub mod view_patch;

pub use classifier::HistoryChangeClassifier;
pub use event::{HistoryChangeEvent, HistoryChangeLocation, HistoryChanges};
pub use motion_planner::{
    HistoryEnter, HistoryMotionContext, HistoryMotionPlan, HistoryMotionPlanner, HistoryMotionPolicy,
    HistoryMotionStyle, HistoryMotionSuppression,
};
pub use row::{HistoryChangeRow, HistoryChangeViewport, HistoryRowDelivery, HistoryRowDirection, HistoryRowKind};
pub use view_patch::{PatchCandidates, PatchEntry, PatchMessageId, PatchView, appended_count, patch_candidates};
