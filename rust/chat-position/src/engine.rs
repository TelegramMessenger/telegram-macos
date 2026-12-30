use std::ops::Range;

use crate::anchor::Anchor;
use crate::configuration::PositionConfiguration;
use crate::decision::{Decision, DecisionAnchor, HoldRelease, NavigationCommand};
use crate::events::PositionEvent;
use crate::highlight::HighlightMachine;
use crate::intent::IntentId;
use crate::intent_ledger::IntentLedger;
use crate::mode::{HoldKind, HoldReason, Mode, ModeKind, ModeSummary, OpeningKind};
use crate::navigation::{NavigationState, TrackingState};
use crate::pages::PageRequests;
use crate::row_geometry::{RowGeometry, RowHit};
use crate::rows::RowKey;
use crate::snapshot::Snapshot;
use crate::transaction::{PositionTransaction, TargetResolution, TransactionCause, WindowEdges};
use crate::units::{Lines, Px, clamp_i128};

pub(crate) struct DecisionBuilder {
    pub(crate) decision: Decision,
    pub(crate) instant_placement: bool,
    pub(crate) opening_frame_zero: bool,
    pub(crate) settle: bool,
    pub(crate) lines_move_content: bool,
    pub(crate) anchor_set: bool,
    pub(crate) superseded_glide: Option<IntentId>,
    pub(crate) suspended: bool,
    pub(crate) freeze_anchor: Option<Anchor>,
    pub(crate) resolution: Option<TargetResolution>,
}

impl DecisionBuilder {
    #[inline]
    pub(crate) const fn new(sequence: u64) -> Self {
        Self {
            decision: Decision::new(sequence, 0),
            instant_placement: false,
            opening_frame_zero: false,
            settle: false,
            lines_move_content: false,
            anchor_set: false,
            superseded_glide: None,
            suspended: false,
            freeze_anchor: None,
            resolution: None,
        }
    }

    #[inline]
    pub(crate) fn set_anchor(&mut self, anchor: DecisionAnchor) {
        self.decision.anchor = anchor;
        self.anchor_set = true;
    }

    #[inline]
    pub(crate) fn release(&mut self, reason: HoldRelease) {
        if self.decision.hold_release.is_none() {
            self.decision.hold_release = Some(reason);
        }
    }
}

pub struct PositionEngine {
    pub(crate) configuration: PositionConfiguration,
    pub(crate) geometry: RowGeometry,
    pub(crate) current_lines: Lines,
    pub(crate) offset: Px,
    pub(crate) short_of_start: Px,
    pub(crate) slack: Px,
    pub(crate) mode: Mode,
    pub(crate) edges: WindowEdges,
    pub(crate) navigation: Option<NavigationState>,
    pub(crate) tracking: Option<TrackingState>,
    pub(crate) highlight: HighlightMachine,
    pub(crate) pages: PageRequests,
    pub(crate) ledger: IntentLedger,
    pub(crate) visible: bool,
    pub(crate) sequence: u64,
    pub(crate) input_serial: u64,
    pub(crate) last_presented_offset: Px,
    pub(crate) travel_direction: i32,
    pub(crate) require_older_page: bool,
    pub(crate) require_newer_page: bool,
    pub(crate) arrivals: Vec<RowKey>,
}

impl PositionEngine {
    pub fn new(lines: Lines, configuration: PositionConfiguration, expected_rows: usize) -> Self {
        let mut highlight = HighlightMachine::default();
        highlight.duration = configuration.highlight_duration;
        highlight.supersede_fade = configuration.supersede_fade;
        Self {
            configuration,
            geometry: RowGeometry::with_capacity(expected_rows.max(16)),
            current_lines: lines,
            offset: 0,
            short_of_start: 0,
            slack: 0,
            mode: Mode::Empty,
            edges: WindowEdges::WHOLE,
            navigation: None,
            tracking: None,
            highlight,
            pages: PageRequests::default(),
            ledger: IntentLedger::new(),
            visible: true,
            sequence: 0,
            input_serial: 0,
            last_presented_offset: 0,
            travel_direction: 0,
            require_older_page: false,
            require_newer_page: false,
            arrivals: Vec::with_capacity(16),
        }
    }

    #[inline]
    pub fn configuration(&self) -> &PositionConfiguration {
        &self.configuration
    }

    #[inline]
    pub fn geometry(&self) -> &RowGeometry {
        &self.geometry
    }

    #[inline]
    pub fn mint_intent_id(&mut self) -> IntentId {
        self.ledger.mint_intent()
    }

    #[inline]
    pub fn summary(&self) -> ModeSummary {
        self.make_summary()
    }

    #[inline]
    pub const fn offset_px(&self) -> Px {
        self.offset
    }

    #[inline]
    pub const fn lines(&self) -> Lines {
        self.current_lines
    }

    #[inline]
    pub fn row_count(&self) -> usize {
        self.geometry.count()
    }

    #[inline]
    pub fn top_px(&self, key: RowKey) -> Option<Px> {
        self.geometry.top_px(key)
    }

    #[inline]
    pub fn key_at_screen_y(&self, y: Px) -> Option<RowKey> {
        let query = clamp_i128((y as i128) + (self.offset as i128));
        self.geometry.key_at(query)
    }

    pub fn first_row(&self, screen_range: Range<Px>, mut accepts: impl FnMut(RowHit) -> bool) -> Option<RowHit> {
        if screen_range.is_empty() {
            return None;
        }
        let start = clamp_i128((screen_range.start as i128) + (self.offset as i128)).max(0);
        let mut hit = self.geometry.row_at(start)?;
        let end = clamp_i128((screen_range.end as i128) + (self.offset as i128));
        while hit.top_px() < end {
            if accepts(hit) {
                return Some(hit);
            }
            hit = self.geometry.next(&hit)?;
        }
        None
    }

    pub(crate) fn skips_rows(&self, transaction: &PositionTransaction) -> bool {
        transaction.cause == TransactionCause::Loading && self.geometry.count() > 0 && transaction.intents.is_empty()
    }

    pub fn apply(&mut self, transaction: &PositionTransaction, snapshot: Snapshot) -> Decision {
        let mut out = self.begin(snapshot);
        let offset_before = self.offset;
        if self.skips_rows(transaction) {
            return self.finish(&mut out, snapshot, offset_before, true);
        }
        let mut s = snapshot;
        self.apply_transaction(transaction, &mut s, &mut out);
        self.finish(&mut out, s, offset_before, true)
    }

    pub fn handle(&mut self, event: PositionEvent, snapshot: Snapshot) -> Decision {
        let mut out = self.begin(snapshot);
        let offset_before = self.offset;
        self.handle_event(event, snapshot, &mut out);
        self.finish(&mut out, snapshot, offset_before, false)
    }

    fn begin(&mut self, s: Snapshot) -> DecisionBuilder {
        self.sequence = self.sequence.saturating_add(1);
        let was_visible = self.visible;
        self.visible = s.is_visible;
        if self.tracking.is_some() {
            if s.model_offset_px != self.offset {
                self.short_of_start = 0;
            }
            self.offset = s.model_offset_px;
        }
        let mut out = DecisionBuilder::new(self.sequence);
        if self.visible && !was_visible {
            self.highlight.became_visible(s.time, &mut out.decision);
        }
        out
    }

    fn finish(&mut self, out: &mut DecisionBuilder, s: Snapshot, offset_before: Px, transaction: bool) -> Decision {
        self.tail(out, s, transaction);
        self.build(out, offset_before)
    }

    pub(crate) fn make_summary(&self) -> ModeSummary {
        let mut summary = ModeSummary::EMPTY;
        match self.mode {
            Mode::Empty => {
                summary.kind = ModeKind::Empty;
            }
            Mode::Pinned(pin) => {
                summary.kind = ModeKind::Pinned;
                summary.pin = Some(pin);
            }
            Mode::Held(hold) => {
                summary.kind = ModeKind::Held;
                summary.anchor = Some(hold.anchor);
                summary.hold = Some(Self::hold_kind(hold.reason));
            }
            Mode::Reading(anchor) => {
                summary.kind = ModeKind::Reading;
                summary.anchor = Some(anchor);
            }
        }
        if let Some(nav) = self.navigation {
            summary.navigating = Some(nav.id);
            summary.navigation_placement = if nav.is_gliding() { Some(nav.placement) } else { None };
            summary.awaiting_window = nav.is_awaiting();
        }
        summary.tracking = self.tracking.map(|t| t.kind);
        summary.bottom_slack_px = self.slack;
        summary
    }

    pub(crate) const fn hold_kind(reason: HoldReason) -> HoldKind {
        match reason {
            HoldReason::Opening(_, kind) => match kind {
                OpeningKind::Unread => HoldKind::OpeningUnread,
                OpeningKind::Saved => HoldKind::OpeningSaved,
                OpeningKind::Focus => HoldKind::OpeningFocus,
                OpeningKind::AnchorOnly => HoldKind::OpeningAnchorOnly,
                OpeningKind::Oldest => HoldKind::OpeningOldest,
            },
            HoldReason::Jump(_) => HoldKind::Jump,
            HoldReason::Prompt(_) => HoldKind::Prompt,
        }
    }

    fn build(&self, out: &mut DecisionBuilder, offset_before: Px) -> Decision {
        let mut decision = std::mem::replace(&mut out.decision, Decision::new(0, 0));
        decision.offset_px = self.offset;
        decision.mode = self.make_summary();
        decision.bottom_slack_px = self.slack;
        decision.changes_geometry = decision.changes_geometry || self.offset != offset_before;
        if matches!(decision.navigation, NavigationCommand::None) {
            if let Some(superseded) = out.superseded_glide {
                decision.navigation = NavigationCommand::Cancel(superseded);
            }
        }
        decision
    }
}
