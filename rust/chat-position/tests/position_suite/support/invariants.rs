use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt;

use telegram_chat_position::*;

use super::contract_referee::ReferenceDecision;
use super::curves;
use super::frame_sample::{Discontinuity, FrameSample, RowSample, TransactionRecord};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum InvariantId {
    Instant,
    Anchor,
    Side,
    Pin,
    Rest,
    Presence,
}

impl InvariantId {
    pub fn raw_value(self) -> &'static str {
        match self {
            InvariantId::Instant => "INV-INSTANT",
            InvariantId::Anchor => "INV-ANCHOR",
            InvariantId::Side => "INV-SIDE",
            InvariantId::Pin => "INV-PIN",
            InvariantId::Rest => "INV-REST",
            InvariantId::Presence => "INV-PRESENCE",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Violation {
    pub invariant: InvariantId,
    pub frame: isize,
    pub key: Option<i64>,
    pub detail: String,
}

impl fmt::Display for Violation {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self.key {
            Some(k) => write!(f, "{} f{} key {}: {}", self.invariant.raw_value(), self.frame, k, self.detail),
            None => write!(f, "{} f{}: {}", self.invariant.raw_value(), self.frame, self.detail),
        }
    }
}

#[derive(Clone)]
pub struct ResidualOrigin {
    pub instant: FrameSample,
    pub duration: f64,
}

impl ResidualOrigin {
    pub fn residuals(&self, key: i64) -> Option<(f64, f64)> {
        let row = self.instant.row(key)?;
        if !row.realised {
            return None;
        }
        Some((
            row.presented_top_pt + self.instant.presented_offset_pt - row.model_top_pt - self.instant.model_offset_pt,
            row.presented_height_pt - row.model_height_pt,
        ))
    }
}

pub const TOLERANCE_PT: f64 = 0.5 + 1e-6;
pub const FRAME_DT: f64 = 1.0 / 120.0;
pub const OPACITY_TOLERANCE: f64 = 0.01;
pub const GHOST_FADE: f64 = 0.2;

pub fn curve_slope_bound() -> f64 {
    curves::EASE_OUT_MAX_SLOPE.max(curves::NAVIGATION_MAX_SLOPE)
}

pub fn instant(
    before: &FrameSample,
    after: &FrameSample,
    record: &TransactionRecord,
    reference: Option<ReferenceDecision>,
) -> Option<Vec<Violation>> {
    if reference.and_then(|r| r.allowed_discontinuity).is_some() || !before.is_visible || !after.is_visible {
        return None;
    }
    let deleted: HashSet<i64> = record.deleted.iter().copied().collect();
    let renamed: HashSet<i64> = record.renamed.iter().map(|r| r.from).collect();
    let mut absorbed: HashMap<i64, Vec<&RowSample>> = HashMap::new();
    for rename in &record.renamed {
        if let Some(row) = before.row(rename.from) {
            if row.realised {
                absorbed.entry(rename.to).or_default().push(row);
            }
        }
    }
    let mut evaluated = false;
    let mut violations = Vec::new();
    for row in &before.rows {
        if !row.realised || deleted.contains(&row.key) || renamed.contains(&row.key) {
            continue;
        }
        let Some(next) = after.row(row.key) else { continue };
        if !next.realised || !(before.is_row_visible(row) || after.is_row_visible(next)) {
            continue;
        }
        evaluated = true;
        let mut min_top = row.presented_top_pt;
        if let Some(abs_list) = absorbed.get(&row.key) {
            for r in abs_list {
                if r.presented_top_pt < min_top {
                    min_top = r.presented_top_pt;
                }
            }
        }
        let step = next.presented_top_pt - min_top;
        if step.abs() > TOLERANCE_PT {
            violations.push(Violation {
                invariant: InvariantId::Instant,
                frame: after.frame,
                key: Some(row.key),
                detail: format!("presented top stepped {step} pt"),
            });
        }
    }
    if !before.rows.iter().any(|r| r.realised && before.is_row_visible(r)) {
        return if evaluated { Some(violations) } else { None };
    }
    let inserted: HashSet<i64> = record.inserted.iter().copied().collect();
    let survivors: HashSet<i64> = record.renamed.iter().map(|r| r.to).collect();
    for row in &after.rows {
        if !row.realised || !after.is_row_visible(row) || inserted.contains(&row.key) || survivors.contains(&row.key) {
            continue;
        }
        evaluated = true;
        if before.row(row.key).map_or(true, |r| !r.realised) {
            violations.push(Violation {
                invariant: InvariantId::Instant,
                frame: after.frame,
                key: Some(row.key),
                detail: "popped into view undrawn".into(),
            });
        }
    }
    if evaluated { Some(violations) } else { None }
}

pub fn anchor_at_instant(
    before: &FrameSample,
    after: &FrameSample,
    reference: Option<ReferenceDecision>,
    presented_may_step: bool,
) -> Option<Vec<Violation>> {
    if reference.is_some_and(|r| r.exempts_anchor) || !before.is_visible || !after.is_visible {
        return None;
    }
    let (a, b) = (before.anchor?, after.anchor?);
    let (model_before, model_after) = (a.model_y_pt?, b.model_y_pt?);
    let (presented_before, presented_after) = (a.presented_y_pt?, b.presented_y_pt?);
    let mut violations = Vec::new();
    if (model_after - model_before).abs() > TOLERANCE_PT {
        violations.push(Violation {
            invariant: InvariantId::Anchor,
            frame: after.frame,
            key: Some(b.key),
            detail: format!("anchor model y moved {} pt", model_after - model_before),
        });
    }
    let residual_delta = (presented_after - model_after) - (presented_before - model_before);
    if !presented_may_step && a.row_residual_pt.is_some() && b.row_residual_pt.is_some() && residual_delta.abs() > TOLERANCE_PT {
        violations.push(Violation {
            invariant: InvariantId::Anchor,
            frame: after.frame,
            key: Some(b.key),
            detail: format!("added {residual_delta} pt motion to anchor"),
        });
    }
    Some(violations)
}

pub fn anchor_is_still(sample: &FrameSample) -> bool {
    let Some(a) = sample.anchor else { return false };
    let (Some(presented), Some(model)) = (a.presented_y_pt, a.model_y_pt) else { return false };
    (presented - model).abs() <= TOLERANCE_PT && a.row_residual_pt.unwrap_or(0.0) == 0.0 && !a.morphing
}

pub fn anchor_point_is_still(sample: &FrameSample, earlier: Option<&FrameSample>) -> bool {
    if anchor_is_still(sample) {
        return true;
    }
    let Some(a) = sample.anchor else { return false };
    let (Some(presented), Some(model)) = (a.presented_y_pt, a.model_y_pt) else { return false };
    if !((presented - model).abs() <= TOLERANCE_PT) {
        return false;
    }
    let Some(earlier) = earlier else { return false };
    if !(earlier.time < sample.time) {
        return false;
    }
    let Some(b) = earlier.anchor else { return false };
    if b.key != a.key || !((b.point_pt - a.point_pt).abs() <= 1e-9) {
        return false;
    }
    let Some(previous) = b.presented_y_pt else { return false };
    (previous - presented).abs() <= 1e-6
}

pub fn anchor_holds(instant: &FrameSample, sample: &FrameSample) -> Option<Vec<Violation>> {
    if !sample.is_visible {
        return None;
    }
    let (fixed, current) = (instant.anchor?, sample.anchor?);
    if fixed.key != current.key || fixed.row_residual_pt.is_none() || current.row_residual_pt.is_none() {
        return None;
    }
    if !((fixed.point_pt - current.point_pt).abs() <= 1e-9) {
        return None;
    }
    let (y0, y) = (fixed.presented_y_pt?, current.presented_y_pt?);
    if (y - y0).abs() > TOLERANCE_PT {
        Some(vec![Violation {
            invariant: InvariantId::Anchor,
            frame: sample.frame,
            key: Some(current.key),
            detail: format!("anchor presented y moved {} pt", y - y0),
        }])
    } else {
        Some(Vec::new())
    }
}

pub struct SideClass {
    pub signature: Vec<i64>,
    pub expected_displacement: f64,
    pub below: bool,
}

pub fn renames(record: &TransactionRecord) -> HashMap<i64, i64> {
    let mut m = HashMap::new();
    for r in &record.renamed {
        m.insert(r.from, r.to);
    }
    m
}

pub fn canonical(key: i64, aliases: &HashMap<i64, i64>) -> i64 {
    let mut current = key;
    let mut steps = 0;
    while let Some(&next) = aliases.get(&current) {
        if next == current || steps >= 64 {
            break;
        }
        current = next;
        steps += 1;
    }
    current
}

fn anchor_row_shift(before: &FrameSample, after: &FrameSample, record: &TransactionRecord) -> Option<(f64, f64)> {
    let anchor = after.anchor?;
    let row = after.row(anchor.key)?;
    let previous = before.anchor?;
    let renamed_to = renames(record);
    let deleted: HashSet<i64> = record.deleted.iter().copied().collect();
    let members: Vec<&RowSample> = before
        .rows
        .iter()
        .filter(|r| !deleted.contains(&r.key) && canonical(r.key, &renamed_to) == anchor.key)
        .collect();
    let member_keys: HashSet<i64> = members.iter().map(|r| r.key).collect();
    let held = members.iter().copied().find(|r| r.key == previous.key)?;
    if !(record.changes.iter().any(|c| member_keys.contains(&c.key) || c.key == anchor.key) || members.len() > 1) {
        return None;
    }
    let union_top = members.iter().map(|r| r.model_top_pt).reduce(f64::min)?;
    let point_shift = anchor.point_pt - (held.model_top_pt - union_top + previous.point_pt);
    let sum_h: f64 = members.iter().map(|r| r.model_height_pt).sum();
    Some((point_shift, row.model_height_pt - sum_h - point_shift))
}

pub fn side_classes(before: &FrameSample, after: &FrameSample, record: &TransactionRecord) -> Option<BTreeMap<i64, SideClass>> {
    let anchor = after.anchor?;
    let anchor_row = after.row(anchor.key)?;
    let mut after_index: HashMap<i64, usize> = HashMap::new();
    for r in &after.rows {
        after_index.entry(r.key).or_insert(r.index);
    }
    let mut before_rows: Vec<&RowSample> = before.rows.iter().collect();
    before_rows.sort_by_key(|r| r.index);
    let max_after_idx = after.rows.iter().map(|r| r.index as isize).max().unwrap_or(-1) + 1;
    let boundary = |key: i64| -> Option<usize> {
        let pos = before_rows.iter().position(|r| r.key == key)?;
        for row in &before_rows[(pos + 1)..] {
            if let Some(&idx) = after_index.get(&row.key) {
                return Some(idx);
            }
        }
        Some(max_after_idx as usize)
    };
    let renamed_to = renames(record);
    let mut changes: Vec<(i64, usize, f64, bool)> = Vec::new();
    for change in &record.changes {
        let target = canonical(change.key, &renamed_to);
        match change.location.as_str() {
            "delete" => {
                if let Some(b) = boundary(change.key) {
                    changes.push((change.key, b, change.delta_pt, true));
                }
            }
            "move" => {
                if let Some(b) = boundary(change.key) {
                    changes.push((target, b, -change.delta_pt, true));
                }
                if let Some(&p) = after_index.get(&target) {
                    changes.push((target, p, change.delta_pt, false));
                }
            }
            _ => {
                if let Some(&p) = after_index.get(&target) {
                    changes.push((target, p, change.delta_pt, false));
                } else if record.deleted.contains(&change.key) {
                    if let Some(b) = boundary(change.key) {
                        changes.push((change.key, b, change.delta_pt, true));
                    }
                }
            }
        }
    }
    let anchor_shift = anchor_row_shift(before, after, record);
    let mut excluded: HashSet<i64> = HashSet::new();
    for c in &record.changes {
        excluded.insert(c.key);
    }
    for r in &record.renamed {
        excluded.insert(r.from);
        excluded.insert(r.to);
    }
    for &k in &record.inserted {
        excluded.insert(k);
    }
    for &k in &record.deleted {
        excluded.insert(k);
    }
    let a = anchor_row.index;
    let mut classes = BTreeMap::new();
    for row in &after.rows {
        if row.key == anchor.key || excluded.contains(&row.key) || before.row(row.key).is_none() {
            continue;
        }
        let r = row.index;
        let below = r > a;
        let lower = a.min(r);
        let upper = a.max(r);
        let mut sum = 0.0;
        let mut signature = Vec::new();
        for &(ck, cpos, cdelta, cboundary) in &changes {
            if cpos > lower && (cpos < upper || (cboundary && cpos == upper)) {
                sum += cdelta;
                signature.push(ck);
            }
        }
        if let Some((above_s, below_s)) = anchor_shift {
            let part = if below { below_s } else { above_s };
            if part.abs() > 1e-9 {
                sum += part;
                signature.push(anchor.key);
            }
        }
        signature.sort_unstable();
        classes.insert(row.key, SideClass { signature, expected_displacement: if below { sum } else { -sum }, below });
    }
    Some(classes)
}

pub fn side_at_instant(
    before: &FrameSample,
    after: &FrameSample,
    record: &TransactionRecord,
    reference: Option<ReferenceDecision>,
) -> Option<Vec<Violation>> {
    if reference.is_some_and(|r| r.exempts_anchor) || !before.is_visible || !after.is_visible {
        return None;
    }
    let classes = side_classes(before, after, record)?;
    if classes.is_empty() {
        return None;
    }
    let mut violations = Vec::new();
    for (&key, side) in &classes {
        let (Some(old), Some(new)) = (before.row(key), after.row(key)) else { continue };
        let moved = new.model_top_pt - old.model_top_pt;
        if (moved - side.expected_displacement).abs() > TOLERANCE_PT {
            violations.push(Violation {
                invariant: InvariantId::Side,
                frame: after.frame,
                key: Some(key),
                detail: format!("model moved {moved} pt vs {} pt", side.expected_displacement),
            });
        }
    }
    for (entering, other, seam) in entering_seams(before, after, after, &classes) {
        if seam.abs() > TOLERANCE_PT {
            violations.push(Violation {
                invariant: InvariantId::Side,
                frame: after.frame,
                key: Some(entering),
                detail: format!("enters block {seam} pt from {other}"),
            });
        }
    }
    Some(violations)
}

pub fn entering_seams(
    before: &FrameSample,
    after: &FrameSample,
    sample: &FrameSample,
    classes: &BTreeMap<i64, SideClass>,
) -> Vec<(i64, i64, f64)> {
    let mut drawn: Vec<&RowSample> = after.rows.iter().filter(|r| r.realised).collect();
    drawn.sort_by_key(|r| r.index);
    let mut by_entering: HashMap<i64, Vec<(i64, f64)>> = HashMap::new();
    let mut order: Vec<i64> = Vec::new();
    for pair in drawn.windows(2) {
        let (above, below) = (pair[0], pair[1]);
        if below.index != above.index + 1 {
            continue;
        }
        let (Some(a), Some(b)) = (classes.get(&above.key), classes.get(&below.key)) else { continue };
        if a.below != b.below || a.signature != b.signature {
            continue;
        }
        let entering = if before.row(above.key).map_or(true, |r| !r.realised) {
            above
        } else if before.row(below.key).map_or(true, |r| !r.realised) {
            below
        } else {
            continue;
        };
        let other = if entering.key == above.key { below.key } else { above.key };
        if let Some(r) = before.row(other) {
            if (r.presented_top_pt - r.model_top_pt).abs() > TOLERANCE_PT || (r.presented_height_pt - r.model_height_pt).abs() > TOLERANCE_PT {
                continue;
            }
        }
        let (Some(upper), Some(lower)) = (sample.row(above.key), sample.row(below.key)) else { continue };
        if !upper.realised || !lower.realised {
            continue;
        }
        if let (Some(virt), Some(placed)) = (before.row(entering.key), after.row(entering.key)) {
            if (virt.presented_top_pt - virt.model_top_pt).abs() > TOLERANCE_PT && !((placed.presented_top_pt - virt.presented_top_pt).abs() > TOLERANCE_PT) {
                continue;
            }
        }
        if !by_entering.contains_key(&entering.key) {
            order.push(entering.key);
        }
        by_entering.entry(entering.key).or_default().push((other, lower.presented_top_pt - upper.presented_bottom_pt()));
    }
    let mut result = Vec::new();
    for key in order {
        let seams = &by_entering[&key];
        if seams.len() == 2 {
            if let Some(row) = sample.row(key) {
                let mut sorted: Vec<&RowSample> = seams.iter().filter_map(|&(o, _)| sample.row(o)).collect();
                sorted.sort_by_key(|r| r.index);
                let touch = sorted.len() == 2 && ((sorted[1].presented_top_pt - sorted[0].presented_bottom_pt()) - row.presented_height_pt).abs() <= TOLERANCE_PT;
                if !touch {
                    let best = if seams[0].1.abs() < seams[1].1.abs() { seams[0] } else { seams[1] };
                    result.push((key, best.0, best.1));
                    continue;
                }
            }
        }
        for &(other, seam) in seams {
            result.push((key, other, seam));
        }
    }
    result
}

pub fn side_holds(
    before: &FrameSample,
    after: &FrameSample,
    sample: &FrameSample,
    record: &TransactionRecord,
    reference: Option<ReferenceDecision>,
    anchor_still: bool,
) -> Option<Vec<Violation>> {
    if reference.is_some_and(|r| r.exempts_anchor) || !sample.is_visible {
        return None;
    }
    let classes = side_classes(before, after, record)?;
    let mut evaluated = false;
    let mut groups: BTreeMap<String, Vec<(i64, f64)>> = BTreeMap::new();
    let mut violations = Vec::new();
    for (&key, side) in &classes {
        let (Some(old), Some(inst), Some(cur)) = (before.row(key), after.row(key), sample.row(key)) else { continue };
        if !old.realised || old.is_moving() || !cur.realised {
            continue;
        }
        let displacement = cur.presented_top_pt - inst.presented_top_pt;
        if side.signature.is_empty() {
            if !anchor_still {
                continue;
            }
            evaluated = true;
            if displacement.abs() > TOLERANCE_PT {
                violations.push(Violation {
                    invariant: InvariantId::Side,
                    frame: sample.frame,
                    key: Some(key),
                    detail: format!("row moved {displacement} pt"),
                });
            }
        } else {
            groups.entry(format!("{} {:?}", side.below, side.signature)).or_default().push((key, displacement));
        }
    }
    for members in groups.values() {
        if members.len() <= 1 {
            continue;
        }
        evaluated = true;
        let first = members[0];
        for &m in &members[1..] {
            if (m.1 - first.1).abs() > TOLERANCE_PT {
                violations.push(Violation {
                    invariant: InvariantId::Side,
                    frame: sample.frame,
                    key: Some(m.0),
                    detail: format!("not rigid with {}: {} vs {}", first.0, m.1, first.1),
                });
            }
        }
    }
    for (entering, other, seam) in entering_seams(before, after, sample, &classes) {
        evaluated = true;
        if seam.abs() > TOLERANCE_PT {
            violations.push(Violation {
                invariant: InvariantId::Side,
                frame: sample.frame,
                key: Some(entering),
                detail: format!("leaves {other} by {seam} pt"),
            });
        }
    }
    if evaluated { Some(violations) } else { None }
}

pub fn pin_error(sample: &FrameSample) -> Option<f64> {
    if !sample.is_visible || sample.mode.kind != ModeKind::Pinned || !sample.window.contains_newest || sample.rows.is_empty() {
        return None;
    }
    let mut ordered: Vec<&RowSample> = sample.rows.iter().collect();
    ordered.sort_by_key(|r| r.index);
    let last = *ordered.last()?;
    if last.index + 1 != sample.row_count {
        return None;
    }
    let target = *ordered.iter().rev().find(|r| !r.flags.contains(RowFlags::SPONSORED))?;
    let revealed = (sample.mode.pin.map_or(0, |p| p.revealed_trailing_px) as f64) / (sample.scale.max(1) as f64);
    let newest_error = last.presented_bottom_pt() + sample.bottom_slack_pt - sample.pin_pt;
    let tucks = target.index == last.index || target.model_bottom_pt() + sample.model_offset_pt >= sample.bottom_pt - sample.top_pt;
    Some(if tucks { (target.presented_bottom_pt() - sample.pin_pt + revealed).min(newest_error) } else { newest_error })
}

pub fn pin(previous: Option<&FrameSample>, current: &FrameSample) -> Option<Vec<Violation>> {
    let e = pin_error(current)?;
    if current.is_at_rest() {
        return if e.abs() > TOLERANCE_PT {
            Some(vec![Violation { invariant: InvariantId::Pin, frame: current.frame, key: None, detail: format!("pinned off by {e} pt") }])
        } else {
            Some(Vec::new())
        };
    }
    let before = pin_error(previous?)?;
    if current.has_input {
        return None;
    }
    if (before > TOLERANCE_PT && e < -TOLERANCE_PT) || (before < -TOLERANCE_PT && e > TOLERANCE_PT) {
        return Some(vec![Violation { invariant: InvariantId::Pin, frame: current.frame, key: None, detail: format!("pin overshot: {before} then {e}") }]);
    }
    if e.abs() > before.abs() + TOLERANCE_PT {
        Some(vec![Violation { invariant: InvariantId::Pin, frame: current.frame, key: None, detail: format!("pin diverged: {before} then {e}") }])
    } else {
        Some(Vec::new())
    }
}

pub fn rest(sample: &FrameSample) -> Option<Vec<Violation>> {
    if !sample.is_visible || !sample.is_at_rest() {
        return None;
    }
    let mut violations = Vec::new();
    let mut fail = |key: Option<i64>, detail: String| {
        violations.push(Violation { invariant: InvariantId::Rest, frame: sample.frame, key, detail });
    };
    if (sample.presented_offset_pt - sample.model_offset_pt).abs() > TOLERANCE_PT {
        fail(None, "presented offset differs from model at rest".into());
    }
    let mut ordered: Vec<&RowSample> = sample.rows.iter().filter(|r| r.realised).collect();
    ordered.sort_by_key(|r| r.index);
    for row in &ordered {
        if (row.presented_top_pt - row.model_top_pt).abs() > TOLERANCE_PT || (row.presented_height_pt - row.model_height_pt).abs() > TOLERANCE_PT {
            fail(Some(row.key), "presented differs from model at rest".into());
        }
    }
    for pair in ordered.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        if b.index == a.index + 1 && (b.presented_top_pt - a.presented_bottom_pt()).abs() > TOLERANCE_PT {
            fail(Some(b.key), format!("rows do not touch: {} pt after {}", b.presented_top_pt - a.presented_bottom_pt(), a.key));
        }
    }
    if sample.row_count == 0 {
        return Some(violations);
    }
    let first = ordered.iter().copied().find(|r| r.index == 0);
    let last = ordered.iter().copied().find(|r| r.index + 1 == sample.row_count);
    let mut covered = sample.top_pt;
    for row in &ordered {
        if row.presented_bottom_pt() > covered && row.presented_top_pt < sample.bottom_pt {
            if row.presented_top_pt > covered + TOLERANCE_PT && row.index != 0 {
                fail(Some(row.key), format!("[TOP, BOT] uncovered from {covered} to {}", row.presented_top_pt));
            }
            covered = covered.max(row.presented_bottom_pt());
        }
    }
    if covered < sample.bottom_pt - TOLERANCE_PT && !last.is_some_and(|l| l.presented_bottom_pt() <= covered + TOLERANCE_PT) {
        fail(None, format!("[TOP, BOT] uncovered below {covered}"));
    }
    if let Some(first) = first {
        if first.presented_top_pt > sample.top_pt + TOLERANCE_PT {
            if !sample.window.contains_oldest {
                if !sample.pages_outstanding.contains(&PageDirection::Older) {
                    fail(Some(first.key), "older edge visible without page".into());
                }
            } else if !last.is_some_and(|l| (l.presented_bottom_pt() + sample.bottom_slack_pt - sample.pin_pt).abs() <= TOLERANCE_PT) {
                fail(Some(first.key), "oldest top rests below TOP".into());
            }
        }
    }
    if let Some(last) = last {
        let bottom = last.presented_bottom_pt() + sample.bottom_slack_pt;
        if !sample.window.contains_newest {
            if last.presented_bottom_pt() < sample.bottom_pt - TOLERANCE_PT && !sample.pages_outstanding.contains(&PageDirection::Newer) {
                fail(Some(last.key), "newer edge visible without page".into());
            }
        } else if bottom < sample.pin_pt - TOLERANCE_PT {
            fail(Some(last.key), "newest bottom rests above pin line".into());
        }
    }
    Some(violations)
}

pub fn presence(
    before: &FrameSample,
    after: &FrameSample,
    record: Option<&TransactionRecord>,
    reference: Option<ReferenceDecision>,
    origin: Option<&ResidualOrigin>,
) -> Option<Vec<Violation>> {
    if !before.is_visible || !after.is_visible || reference.and_then(|r| r.allowed_discontinuity) == Some(Discontinuity::Hidden) {
        return None;
    }
    let elapsed = (after.time - before.time).max(0.0);
    let drop = elapsed / GHOST_FADE + OPACITY_TOLERANCE;
    let discontinuity = reference.and_then(|r| r.allowed_discontinuity);
    let without_ghost = discontinuity.is_some_and(|d| d.removes_rows_without_ghost());
    let teleported = discontinuity == Some(Discontinuity::Teleport);
    let keeps_every_visible_row = record.is_some() && discontinuity.is_none();
    let deleted: HashSet<i64> = record.map_or_else(HashSet::new, |r| r.deleted.iter().copied().collect());
    let mut renamed_to: HashMap<i64, i64> = HashMap::new();
    if let Some(rec) = record {
        for r in &rec.renamed {
            renamed_to.entry(r.from).or_insert(r.to);
        }
    }
    let pixel = 1.0 / (after.scale.max(1) as f64);
    let mut evaluated = false;
    let mut violations = Vec::new();
    let slope = curve_slope_bound();
    let must_be_drawn = |row: &RowSample, as_key: i64| -> bool {
        if keeps_every_visible_row {
            return true;
        }
        let (model_top, model_height) = if let Some(next) = after.row(as_key) {
            (next.model_top_pt + after.model_offset_pt - after.presented_offset_pt, next.model_height_pt)
        } else if record.is_none() {
            (row.model_top_pt + before.model_offset_pt - after.presented_offset_pt, row.model_height_pt)
        } else {
            return false;
        };
        let top_res = if teleported { 0.0 } else { row.presented_top_pt + before.presented_offset_pt - row.model_top_pt - before.model_offset_pt };
        let h_res = if teleported { 0.0 } else { row.presented_height_pt - row.model_height_pt };
        let mut top_step_bound = top_res;
        let mut h_step_bound = h_res;
        if let Some(orig) = origin {
            if orig.duration > 0.0 {
                if let Some((st, sh)) = orig.residuals(row.key) {
                    let frac = slope * elapsed / orig.duration;
                    top_step_bound = (if top_res < 0.0 { -1.0 } else { 1.0 }) * top_res.abs().min(st.abs() * frac);
                    h_step_bound = (if h_res < 0.0 { -1.0 } else { 1.0 }) * h_res.abs().min(sh.abs() * frac);
                }
            }
        }
        for ts in [0.0, top_step_bound] {
            for hs in [0.0, h_step_bound] {
                let top = model_top + top_res - ts;
                if (top + model_height + h_res - hs).min(after.bottom_pt) - top.max(after.top_pt) < pixel {
                    return false;
                }
            }
        }
        true
    };

    for row in &before.rows {
        if !row.realised || !(row.opacity > 0.0) || !before.is_row_visible(row) {
            continue;
        }
        evaluated = true;
        if let Some(&target) = renamed_to.get(&row.key) {
            let Some(survivor) = after.row(target).filter(|r| r.realised) else {
                if must_be_drawn(row, target) {
                    violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: format!("renamed into {target}, undrawn") });
                }
                continue;
            };
            let layers: HashSet<i64> = before
                .rows
                .iter()
                .filter(|r| r.key == target || renamed_to.get(&r.key) == Some(&target))
                .map(|r| r.layer)
                .collect();
            if !layers.contains(&survivor.layer) {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: format!("renamed into {target} without keeping layer") });
            }
            if discontinuity.is_none() && (survivor.presented_top_pt > row.presented_top_pt + TOLERANCE_PT || survivor.presented_bottom_pt() < row.presented_bottom_pt() - TOLERANCE_PT) {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: format!("renamed into {target} without covering old rect") });
            }
        } else if deleted.contains(&row.key) {
            if !without_ghost && !after.departing.iter().find(|g| g.key == row.key).is_some_and(|g| g.opacity >= row.opacity - drop) {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: "deleted row left without ghost".into() });
            }
        } else if let Some(next) = after.row(row.key).filter(|r| r.realised) {
            if next.opacity < row.opacity - drop {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: "opacity fell without deletion".into() });
            }
        } else if must_be_drawn(row, row.key) {
            violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(row.key), detail: "visible row not drawn".into() });
        }
    }
    for ghost in &before.departing {
        if ghost.opacity > drop && !without_ghost {
            evaluated = true;
            if !after.departing.iter().find(|g| g.key == ghost.key && g.layer == ghost.layer).is_some_and(|g| g.opacity >= ghost.opacity - drop) {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(ghost.key), detail: "fading row vanished".into() });
            }
        }
    }
    if let Some(rec) = record {
        for &key in &rec.inserted {
            let Some(row) = after.row(key).filter(|r| r.realised) else { continue };
            evaluated = true;
            if !(row.presented_bottom_pt() > 0.0 && row.presented_top_pt < after.height_pt) && row.opacity < 1.0 - OPACITY_TOLERANCE {
                violations.push(Violation { invariant: InvariantId::Presence, frame: after.frame, key: Some(key), detail: "offscreen insert faded in".into() });
            }
        }
    }
    if evaluated { Some(violations) } else { None }
}

pub fn double_draw(sample: &FrameSample, aliases: &HashMap<i64, i64>) -> Option<Vec<Violation>> {
    if !sample.is_visible {
        return None;
    }
    let mut reps: Vec<i64> = sample.rows.iter().filter(|r| r.realised && r.opacity > 0.5).map(|r| r.key).collect();
    reps.extend(sample.departing.iter().filter(|g| g.opacity > 0.5).map(|g| g.key));
    if reps.is_empty() {
        return None;
    }
    let mut seen: HashMap<i64, i64> = HashMap::new();
    let mut violations = Vec::new();
    for key in reps {
        let id = canonical(key, aliases);
        if let Some(&other) = seen.get(&id) {
            violations.push(Violation {
                invariant: InvariantId::Presence,
                frame: sample.frame,
                key: Some(key),
                detail: format!("double draw: {key} and {other}"),
            });
        } else {
            seen.insert(id, key);
        }
    }
    Some(violations)
}
