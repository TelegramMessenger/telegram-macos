use std::collections::HashSet;

use telegram_chat_position::*;

use super::frame_sample::{Discontinuity, FrameSample};
use super::position_sim::PositionSim;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ReferenceDecision {
    pub allowed_discontinuity: Option<Discontinuity>,
    pub exempts_anchor: bool,
}

pub struct ContractReferee {
    high_water: u64,
    unanimated: HashSet<u64>,
    policy: MotionPolicy,
}

impl ContractReferee {
    pub fn new(policy: MotionPolicy) -> Self {
        Self { high_water: 0, unanimated: HashSet::new(), policy }
    }

    fn moving_exempt(sim: &PositionSim) -> bool {
        sim.is_navigating() || sim.is_input_active()
    }

    pub fn apply(&mut self, transaction: &PositionTransaction, sim: &PositionSim) -> ReferenceDecision {
        let mut discontinuity = if !sim.is_visible {
            Some(Discontinuity::Hidden)
        } else if sim.row_count() == 0 {
            Some(Discontinuity::Instant)
        } else {
            None
        };
        let mut exempt = Self::moving_exempt(sim);
        let mut placing = false;
        let allow = |cur: &mut Option<Discontinuity>, v: Discontinuity| {
            if cur.is_none() {
                *cur = Some(v);
            }
        };
        let mut intents = transaction.intents.clone();
        intents.sort_by_key(|i| i.id);
        for intent in intents {
            if intent.id.0 <= self.high_water {
                continue;
            }
            self.high_water = intent.id.0;
            exempt = true;
            match intent.kind {
                IntentKind::Open(_) => allow(&mut discontinuity, Discontinuity::Instant),
                IntentKind::Jump(j) => {
                    placing = true;
                    if !j.animated {
                        allow(&mut discontinuity, Discontinuity::Instant);
                        self.unanimated.insert(intent.id.0);
                    }
                }
                IntentKind::ToNewest(r) => {
                    placing = true;
                    if !r.animated {
                        allow(&mut discontinuity, Discontinuity::Instant);
                    }
                }
                IntentKind::ToOldest { animated } | IntentKind::Reveal { animated, .. } => {
                    placing = true;
                    if !animated {
                        allow(&mut discontinuity, Discontinuity::Instant);
                    }
                }
                IntentKind::GoDown | IntentKind::PromptHold { .. } | IntentKind::OwnSend(_) | IntentKind::Reselect => {
                    placing = true;
                }
                IntentKind::KeepInPlace(_) => {}
            }
        }
        if !transaction.resolutions.is_empty() {
            exempt = true;
            placing = true;
            for resolution in &transaction.resolutions {
                let id = match *resolution {
                    TargetResolution::Found(id, _, _) | TargetResolution::QuoteMissing(id, _) | TargetResolution::Missing(id) => id,
                };
                if self.unanimated.contains(&id.0) {
                    allow(&mut discontinuity, Discontinuity::Instant);
                }
            }
        }
        if transaction.cause == TransactionCause::Width
            || transaction.cause == TransactionCause::Theme
            || transaction.animation == TransactionAnimation::Instant
        {
            allow(&mut discontinuity, Discontinuity::Instant);
        }
        if let Some(lines) = transaction.lines {
            let old = sim.lines;
            if lines.scale != old.scale || lines.viewport_px != old.viewport_px {
                allow(&mut discontinuity, Discontinuity::Instant);
                exempt = true;
            } else if sim.mode.kind == ModeKind::Held
                && (lines.top_px > old.top_px || lines.bottom_px - lines.viewport_px < old.bottom_px - old.viewport_px)
            {
                exempt = true;
            }
        }
        if self.policy == MotionPolicy::Reduced && (placing || transaction.animation != TransactionAnimation::Instant) {
            allow(&mut discontinuity, Discontinuity::Instant);
        }
        if let Some(held) = sim.mode.anchor.map(|a| a.key) {
            if transaction.ops.iter().any(|op| match op {
                RowOp::Delete(keys) => keys.contains(&held),
                RowOp::ReplaceWindow(rows) => !rows.iter().any(|r| r.key == held),
                _ => false,
            }) {
                exempt = true;
            }
        }
        ReferenceDecision { allowed_discontinuity: discontinuity, exempts_anchor: exempt }
    }

    pub fn handle(&mut self, event: PositionEvent, sim: &PositionSim) -> ReferenceDecision {
        let mut exempt = Self::moving_exempt(sim);
        let mut discontinuity = if !sim.is_visible { Some(Discontinuity::Hidden) } else { None };
        match event {
            PositionEvent::Visibility(_) => discontinuity = Some(Discontinuity::Hidden),
            PositionEvent::MotionPolicy(v) => self.policy = v,
            PositionEvent::InputBegan(_)
            | PositionEvent::InputStep { .. }
            | PositionEvent::InputEnded(_)
            | PositionEvent::Frame
            | PositionEvent::NavigationMotionEnded(_) => exempt = true,
            PositionEvent::Timer(req) => {
                if matches!(req.kind, TimerKind::InputIdle(_)) {
                    exempt = true;
                }
            }
            PositionEvent::PageFailed(_) => {}
        }
        ReferenceDecision { allowed_discontinuity: discontinuity, exempts_anchor: exempt }
    }

    pub fn refine(
        &self,
        reference: ReferenceDecision,
        decision: &Decision,
        before: &FrameSample,
        anchor: Option<(RowKey, Px)>,
        sim: &mut PositionSim,
    ) -> ReferenceDecision {
        let mut refined = reference;
        let scale = sim.lines.scale.factor() as f64;
        if let NavigationCommand::Start(start) = decision.navigation {
            let clamped = sim.clamp_to_range(start.target_offset_px) as f64;
            let far = (before.presented_offset_pt * scale - clamped).abs() > sim.lines.viewport_px as f64;
            if far || sim.last_far_start || start.style == NavigationStyle::Carousel {
                if refined.allowed_discontinuity.is_none() {
                    refined.allowed_discontinuity = Some(Discontinuity::Teleport);
                }
            }
        }
        if let (Some((ak, apt)), Some(model_y)) = (anchor, before.anchor.and_then(|a| a.model_y_pt)) {
            if let Some(top) = sim.geometry.top_px_of(ak) {
                let kept = ((top + apt) as f64) - model_y * scale;
                let range = sim.scroll_range();
                let tol = (sim.lines.epsilon_px() as f64) + 1e-6;
                if kept > (*range.end() as f64) + tol || kept < (*range.start() as f64) - tol {
                    refined.exempts_anchor = true;
                }
            }
        }
        refined
    }
}
