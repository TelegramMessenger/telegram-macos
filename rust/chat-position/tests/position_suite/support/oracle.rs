use std::collections::HashMap;

use super::contract_referee::ReferenceDecision;
use super::frame_sample::{FrameSample, SamplePhase, TransactionRecord};
use super::invariants::{self, InvariantId, ResidualOrigin, Violation};

struct OracleWindow {
    record: TransactionRecord,
    reference: Option<ReferenceDecision>,
    before: Option<FrameSample>,
    instant: FrameSample,
    end: f64,
    anchor_still: bool,
    anchor_row_still: bool,
}

#[derive(Default)]
pub struct HistoryPositionOracle {
    pub checks_by_invariant: HashMap<InvariantId, usize>,
    pub violations: Vec<Violation>,
    pub aliases: HashMap<i64, i64>,
    previous: Option<FrameSample>,
    last_frame: Option<FrameSample>,
    origin: Option<ResidualOrigin>,
    pending: Vec<(TransactionRecord, Option<ReferenceDecision>)>,
    window: Option<OracleWindow>,
}

impl HistoryPositionOracle {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn observe_record(&mut self, record: TransactionRecord, reference: Option<ReferenceDecision>) {
        for &key in &record.inserted {
            self.aliases.remove(&key);
        }
        for rename in &record.renamed {
            self.aliases.remove(&rename.to);
        }
        for rename in &record.renamed {
            self.aliases.insert(rename.from, rename.to);
        }
        self.pending.push((record, reference));
    }

    pub fn observe_sample(&mut self, sample: FrameSample) {
        if let Some((rec, ref_dec)) = self.combined_pending() {
            self.pending.clear();
            if let Some(ref before) = self.previous {
                let v1 = invariants::instant(before, &sample, &rec, ref_dec);
                let v2 = invariants::anchor_at_instant(before, &sample, ref_dec, ref_dec.and_then(|r| r.allowed_discontinuity).is_some());
                let v3 = invariants::side_at_instant(before, &sample, &rec, ref_dec);
                let v4 = invariants::presence(before, &sample, Some(&rec), ref_dec, self.origin.as_ref());
                self.record(InvariantId::Instant, v1);
                self.record(InvariantId::Anchor, v2);
                self.record(InvariantId::Side, v3);
                self.record(InvariantId::Presence, v4);
            }
            if rec.animated {
                self.origin = Some(ResidualOrigin { instant: sample.clone(), duration: rec.motion_duration });
            }
            let v = invariants::pin(None, &sample);
            self.record(InvariantId::Pin, v);
            let discontinuous = ref_dec.and_then(|r| r.allowed_discontinuity).is_some();
            let stillness = if discontinuous { Some(&sample) } else { self.previous.as_ref() };
            let anchor_still = stillness.is_some_and(|s| invariants::anchor_point_is_still(s, if discontinuous { None } else { self.last_frame.as_ref() }));
            let anchor_row_still = stillness.is_some_and(invariants::anchor_is_still);
            let end = sample.time + rec.motion_duration + invariants::FRAME_DT + 1e-9;
            self.window = Some(OracleWindow {
                record: rec,
                reference: ref_dec,
                before: self.previous.clone(),
                instant: sample.clone(),
                end,
                anchor_still,
                anchor_row_still,
            });
        } else {
            if let Some(ref before) = self.previous {
                let v = invariants::presence(before, &sample, None, None, self.origin.as_ref());
                self.record(InvariantId::Presence, v);
            }
            let v = invariants::pin(self.previous.as_ref(), &sample);
            self.record(InvariantId::Pin, v);
            let drop_window = if let Some(ref cur) = self.window {
                sample.has_input || (sample.is_navigating && !cur.instant.is_navigating) || sample.time > cur.end
            } else {
                false
            };
            if drop_window {
                self.window = None;
            } else if let Some(ref cur) = self.window {
                let anchor_v = if !cur.reference.is_some_and(|r| r.exempts_anchor) && cur.anchor_still {
                    invariants::anchor_holds(&cur.instant, &sample)
                } else {
                    None
                };
                let side_v = cur.before.as_ref().and_then(|before| {
                    invariants::side_holds(before, &cur.instant, &sample, &cur.record, cur.reference, cur.anchor_row_still)
                });
                self.record(InvariantId::Anchor, anchor_v);
                self.record(InvariantId::Side, side_v);
            }
        }
        let v = invariants::rest(&sample);
        self.record(InvariantId::Rest, v);
        let v = invariants::double_draw(&sample, &self.aliases);
        self.record(InvariantId::Presence, v);
        if sample.phase == SamplePhase::Frame {
            self.last_frame = Some(sample.clone());
        }
        self.previous = Some(sample);
    }

    fn combined_pending(&self) -> Option<(TransactionRecord, Option<ReferenceDecision>)> {
        let mut iter = self.pending.iter();
        let (first_rec, first_ref) = iter.next()?;
        let mut combined_rec = first_rec.clone();
        let mut combined_ref = *first_ref;
        for (next_rec, next_ref) in iter {
            combined_rec.changes.extend(next_rec.changes.iter().cloned());
            combined_rec.deleted.extend(next_rec.deleted.iter().copied());
            combined_rec.inserted.extend(next_rec.inserted.iter().copied());
            combined_rec.renamed.extend(next_rec.renamed.iter().copied());
            combined_rec.animated = combined_rec.animated || next_rec.animated;
            combined_rec.motion_duration = combined_rec.motion_duration.max(next_rec.motion_duration);
            combined_ref = match (combined_ref, *next_ref) {
                (Some(a), Some(b)) => Some(ReferenceDecision {
                    allowed_discontinuity: a.allowed_discontinuity.or(b.allowed_discontinuity),
                    exempts_anchor: a.exempts_anchor || b.exempts_anchor,
                }),
                _ => None,
            };
        }
        Some((combined_rec, combined_ref))
    }

    fn record(&mut self, invariant: InvariantId, found: Option<Vec<Violation>>) {
        let Some(found) = found else { return };
        *self.checks_by_invariant.entry(invariant).or_insert(0) += 1;
        self.violations.extend(found);
    }

    pub fn finish(&mut self) -> Vec<Violation> {
        self.window = None;
        self.violations.clone()
    }
}
