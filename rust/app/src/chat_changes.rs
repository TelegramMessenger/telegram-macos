use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::collections::HashSet;
use std::sync::Mutex;
use telegram_chat_changes::{
    HistoryChangeClassifier, HistoryChangeEvent, HistoryChangeLocation, HistoryChangeRow,
    HistoryChangeViewport, HistoryChanges, HistoryEnter, HistoryMotionContext,
    HistoryMotionPlanner, HistoryMotionSuppression, HistoryRowDelivery, HistoryRowDirection,
    HistoryRowKind,
};

const MAX_ITEMS: usize = 1 << 22;

#[derive(Default)]
struct ChangeSession {
    previous: Vec<HistoryChangeRow<u64>>,
    next: Vec<HistoryChangeRow<u64>>,
    visible: HashSet<u64>,
    events: Vec<HistoryChangeEvent<u64>>,
    visible_after: Vec<bool>,
    heights: Vec<f64>,
    output: Vec<u64>,
}

struct Reader<'a> {
    words: &'a [[u8; 8]],
    cursor: usize,
}

impl<'a> Reader<'a> {
    fn new(input: &'a [u8]) -> Option<Self> {
        let (words, []) = input.as_chunks::<8>() else {
            return None;
        };
        Some(Self { words, cursor: 0 })
    }

    fn u64(&mut self) -> Option<u64> {
        let word = *self.words.get(self.cursor)?;
        self.cursor += 1;
        Some(u64::from_ne_bytes(word))
    }

    fn i64(&mut self) -> Option<i64> {
        self.u64().map(|v| v as i64)
    }

    fn f64(&mut self) -> Option<f64> {
        self.u64().map(f64::from_bits)
    }

    fn count(&mut self, stride: usize) -> Option<usize> {
        let count = usize::try_from(self.u64()?).ok()?;
        let remaining = self.words.len().saturating_sub(self.cursor);
        let needed = count.checked_mul(stride)?;
        (count <= MAX_ITEMS && needed <= remaining).then_some(count)
    }

    fn is_empty(&self) -> bool {
        self.cursor == self.words.len()
    }

    fn ids(&mut self, max_id: Option<usize>) -> Option<Vec<u64>> {
        let count = self.count(1)?;
        let mut out = Vec::with_capacity(count);
        for _ in 0..count {
            let id = self.u64()?;
            if let Some(limit) = max_id
                && usize::try_from(id).ok().is_none_or(|idx| idx >= limit)
            {
                return None;
            }
            out.push(id);
        }
        Some(out)
    }

    fn id(&mut self, max_id: usize) -> Option<u64> {
        let id = self.u64()?;
        usize::try_from(id).ok().filter(|&idx| idx < max_id)?;
        Some(id)
    }

    fn rows_into(&mut self, count: usize, dst: &mut Vec<HistoryChangeRow<u64>>) -> Option<()> {
        dst.clear();
        dst.reserve(count);
        for _ in 0..count {
            let id = self.u64()?;
            let packed = self.u64()?;
            let kind = match packed & 0xFF {
                0 => HistoryRowKind::Message,
                1 => HistoryRowKind::Service,
                2 => HistoryRowKind::DateHeader,
                3 => HistoryRowKind::Separator,
                4 => HistoryRowKind::Placeholder,
                5 => HistoryRowKind::Accessory,
                _ => return None,
            };
            let direction = match (packed >> 8) & 0xFF {
                0 => HistoryRowDirection::Incoming,
                1 => HistoryRowDirection::Outgoing,
                2 => HistoryRowDirection::None,
                _ => return None,
            };
            let delivery = match (packed >> 16) & 0xFF {
                0 => HistoryRowDelivery::None,
                1 => HistoryRowDelivery::Sending,
                2 => HistoryRowDelivery::Sent,
                3 => HistoryRowDelivery::Failed,
                _ => return None,
            };
            let has_group = ((packed >> 24) & 1) != 0;
            let has_replaces = ((packed >> 25) & 1) != 0;
            let raw_group = self.i64()?;
            let group_key = has_group.then_some(raw_group);
            let content_revision = self.i64()?;
            let attribute_revision = self.i64()?;
            let height = self.f64()?;
            let replaces = if has_replaces {
                Some(self.u64()?)
            } else {
                None
            };
            dst.push(HistoryChangeRow {
                id,
                kind,
                direction,
                delivery,
                group_key,
                content_revision,
                attribute_revision,
                height,
                replaces,
            });
        }
        Some(())
    }

    fn location(raw: u64) -> Option<HistoryChangeLocation> {
        match raw {
            0 => Some(HistoryChangeLocation::Visible),
            1 => Some(HistoryChangeLocation::Above),
            2 => Some(HistoryChangeLocation::Below),
            _ => None,
        }
    }

    fn event(&mut self, max_id: usize) -> Option<HistoryChangeEvent<u64>> {
        let header = self.u64()?;
        let tag = header & 0xFF;
        let sub = (header >> 8) & 0xFF;
        match tag {
            0 => {
                let dir = match sub {
                    0 => HistoryRowDirection::Incoming,
                    1 => HistoryRowDirection::Outgoing,
                    2 => HistoryRowDirection::None,
                    _ => return None,
                };
                Some(HistoryChangeEvent::AppendedAtBottom(
                    self.ids(Some(max_id))?,
                    dir,
                ))
            }
            1 => Some(HistoryChangeEvent::OwnSendStarted(self.ids(Some(max_id))?)),
            2 => Some(HistoryChangeEvent::OwnSendCompleted(
                self.ids(Some(max_id))?,
            )),
            3 => Some(HistoryChangeEvent::OwnSendFailed(self.ids(Some(max_id))?)),
            4 => Some(HistoryChangeEvent::InsertedAbove(self.ids(Some(max_id))?)),
            5 => Some(HistoryChangeEvent::InsertedBelow(self.ids(Some(max_id))?)),
            6 => Some(HistoryChangeEvent::Inserted(
                self.ids(Some(max_id))?,
                Self::location(sub)?,
            )),
            7 => Some(HistoryChangeEvent::Deleted(
                self.ids(Some(max_id))?,
                Self::location(sub)?,
            )),
            8 => Some(HistoryChangeEvent::Edited(
                self.id(max_id)?,
                Self::location(sub)?,
            )),
            9 => Some(HistoryChangeEvent::Resized(
                self.id(max_id)?,
                Self::location(sub)?,
            )),
            10 => Some(HistoryChangeEvent::AttributesChanged(
                self.id(max_id)?,
                Self::location(sub)?,
            )),
            11 => {
                let removed = self.ids(Some(max_id))?;
                let inserted = self.ids(Some(max_id))?;
                Some(HistoryChangeEvent::Regrouped {
                    removed,
                    inserted,
                    location: Self::location(sub)?,
                })
            }
            12 => {
                let removed = self.ids(Some(max_id))?;
                let inserted = self.ids(Some(max_id))?;
                Some(HistoryChangeEvent::DateHeaderChanged { removed, inserted })
            }
            13 => {
                let old = self.id(max_id)?;
                let new = self.id(max_id)?;
                Some(HistoryChangeEvent::Replaced {
                    old,
                    new,
                    location: Self::location(sub)?,
                })
            }
            14 => Some(HistoryChangeEvent::Moved(self.ids(Some(max_id))?)),
            15 => {
                let removed = usize::try_from(self.u64()?).ok()?;
                let inserted = usize::try_from(self.u64()?).ok()?;
                Some(HistoryChangeEvent::WindowReplaced { removed, inserted })
            }
            _ => None,
        }
    }
}

fn push_ids(out: &mut Vec<u64>, ids: &[u64]) {
    out.push(ids.len() as u64);
    out.extend_from_slice(ids);
}

fn encode_changes(out: &mut Vec<u64>, changes: &HistoryChanges<u64>) {
    out.clear();
    out.push(changes.common_count as u64);
    out.push(changes.arrivals.len() as u64);
    out.push(changes.events.len() as u64);
    out.extend_from_slice(&changes.arrivals);
    for event in &changes.events {
        match event {
            HistoryChangeEvent::AppendedAtBottom(ids, dir) => {
                out.push((*dir as u64) << 8);
                push_ids(out, ids);
            }
            HistoryChangeEvent::OwnSendStarted(ids) => {
                out.push(1);
                push_ids(out, ids);
            }
            HistoryChangeEvent::OwnSendCompleted(ids) => {
                out.push(2);
                push_ids(out, ids);
            }
            HistoryChangeEvent::OwnSendFailed(ids) => {
                out.push(3);
                push_ids(out, ids);
            }
            HistoryChangeEvent::InsertedAbove(ids) => {
                out.push(4);
                push_ids(out, ids);
            }
            HistoryChangeEvent::InsertedBelow(ids) => {
                out.push(5);
                push_ids(out, ids);
            }
            HistoryChangeEvent::Inserted(ids, loc) => {
                out.push(6 | ((*loc as u64) << 8));
                push_ids(out, ids);
            }
            HistoryChangeEvent::Deleted(ids, loc) => {
                out.push(7 | ((*loc as u64) << 8));
                push_ids(out, ids);
            }
            HistoryChangeEvent::Edited(id, loc) => {
                out.push(8 | ((*loc as u64) << 8));
                out.push(*id);
            }
            HistoryChangeEvent::Resized(id, loc) => {
                out.push(9 | ((*loc as u64) << 8));
                out.push(*id);
            }
            HistoryChangeEvent::AttributesChanged(id, loc) => {
                out.push(10 | ((*loc as u64) << 8));
                out.push(*id);
            }
            HistoryChangeEvent::Regrouped {
                removed,
                inserted,
                location,
            } => {
                out.push(11 | ((*location as u64) << 8));
                push_ids(out, removed);
                push_ids(out, inserted);
            }
            HistoryChangeEvent::DateHeaderChanged { removed, inserted } => {
                out.push(12);
                push_ids(out, removed);
                push_ids(out, inserted);
            }
            HistoryChangeEvent::Replaced { old, new, location } => {
                out.push(13 | ((*location as u64) << 8));
                out.push(*old);
                out.push(*new);
            }
            HistoryChangeEvent::Moved(ids) => {
                out.push(14);
                push_ids(out, ids);
            }
            HistoryChangeEvent::WindowReplaced { removed, inserted } => {
                out.push(15);
                out.push(*removed as u64);
                out.push(*inserted as u64);
            }
        }
    }
}

fn flush(words: &mut Vec<u64>, keep_overflow: bool, output: &mut [u8]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let Some((first, rest)) = chunks.split_first_mut() else {
        return false;
    };
    let count = words.len();
    *first = (count as u64).to_ne_bytes();
    if count <= rest.len() {
        for (place, &word) in rest.iter_mut().zip(words.iter()) {
            *place = word.to_ne_bytes();
        }
        words.clear();
    } else if !keep_overflow {
        words.clear();
    }
    true
}

fn run_classify(
    session: &mut ChangeSession,
    input: &[u8],
    keep_overflow: bool,
    output: &mut [u8],
) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(flags) = reader.u64() else {
        return false;
    };
    let Some(raw_anchor) = reader.u64() else {
        return false;
    };
    let Some(prev_count) = reader.count(6) else {
        return false;
    };
    let Some(next_count) = reader.count(6) else {
        return false;
    };
    let Some(visible_count) = reader.count(1) else {
        return false;
    };
    session.visible.clear();
    session.visible.reserve(visible_count);
    for _ in 0..visible_count {
        let Some(id) = reader.u64() else {
            return false;
        };
        session.visible.insert(id);
    }
    if reader
        .rows_into(prev_count, &mut session.previous)
        .is_none()
        || reader.rows_into(next_count, &mut session.next).is_none()
        || !reader.is_empty()
    {
        return false;
    }
    let viewport = HistoryChangeViewport {
        visible: std::mem::take(&mut session.visible),
        anchor: ((flags & 4) != 0).then_some(raw_anchor),
        following: (flags & 1) != 0,
        contains_newest: (flags & 2) != 0,
    };
    let changes = HistoryChangeClassifier::classify(&session.previous, &session.next, &viewport);
    session.visible = viewport.visible;
    encode_changes(&mut session.output, &changes);
    flush(&mut session.output, keep_overflow, output)
}

fn run_plan(
    session: &mut ChangeSession,
    input: &[u8],
    keep_overflow: bool,
    output: &mut [u8],
) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(flags) = reader.u64() else {
        return false;
    };
    let Some(composer_gap) = reader.f64() else {
        return false;
    };
    let Some(id_count) = reader.count(2) else {
        return false;
    };
    let Some(events_count) = reader.count(1) else {
        return false;
    };
    let suppression = match flags & 0xFF {
        0 => HistoryMotionSuppression::None,
        1 => HistoryMotionSuppression::Opening,
        2 => HistoryMotionSuppression::Hidden,
        3 => HistoryMotionSuppression::ReducedMotion,
        4 => HistoryMotionSuppression::Reflow,
        5 => HistoryMotionSuppression::Navigation,
        _ => return false,
    };
    let engine_follows = ((flags >> 8) & 1) != 0;
    let animates_changes = ((flags >> 9) & 1) != 0;
    let following = ((flags >> 10) & 1) != 0;
    let contains_newest = ((flags >> 11) & 1) != 0;

    session.visible.clear();
    session.visible_after.clear();
    session.visible_after.reserve(id_count);
    session.heights.clear();
    session.heights.reserve(id_count);
    for id in 0..id_count {
        let Some(vis) = reader.u64() else {
            return false;
        };
        let Some(height) = reader.f64() else {
            return false;
        };
        session.visible_after.push((vis & 1) != 0);
        if (vis & 2) != 0 {
            session.visible.insert(id as u64);
        }
        session.heights.push(height);
    }

    session.events.clear();
    session.events.reserve(events_count);
    for _ in 0..events_count {
        let Some(event) = reader.event(id_count) else {
            return false;
        };
        session.events.push(event);
    }
    if !reader.is_empty() {
        return false;
    }

    let changes = HistoryChanges {
        events: std::mem::take(&mut session.events),
        arrivals: Vec::new(),
        common_count: 0,
    };
    let viewport = HistoryChangeViewport {
        visible: std::mem::take(&mut session.visible),
        anchor: None,
        following,
        contains_newest,
    };
    let visible_after = &session.visible_after;
    let heights = &session.heights;
    let context = HistoryMotionContext::new(
        suppression,
        engine_follows,
        animates_changes,
        composer_gap,
        |id: &u64| visible_after[*id as usize],
        |id: &u64| heights[*id as usize],
    );
    let plan = HistoryMotionPlanner::plan(&changes, &viewport, &context);
    session.events = changes.events;
    session.visible = viewport.visible;

    let out = &mut session.output;
    out.clear();
    let plan_flags =
        u64::from(plan.slides) | (u64::from(plan.resizes) << 1) | (u64::from(plan.follows) << 2);
    out.push(plan_flags);
    out.push(plan.policies.len() as u64);
    out.push(plan.enter.len() as u64);
    out.push(plan.exit.len() as u64);
    out.push(plan.reshaped.len() as u64);
    out.push(plan.hidden_arrivals.len() as u64);
    for policy in &plan.policies {
        out.push(policy.style as u64);
    }
    for (&id, &enter) in &plan.enter {
        out.push(id);
        match enter {
            HistoryEnter::Slide(distance) => {
                out.push(0);
                out.push(distance.to_bits());
            }
            HistoryEnter::Rise(distance) => {
                out.push(1);
                out.push(distance.to_bits());
            }
            HistoryEnter::Fade => {
                out.push(2);
                out.push(0);
            }
        }
    }
    for &id in &plan.exit {
        out.push(id);
    }
    for &id in &plan.reshaped {
        out.push(id);
    }
    out.extend_from_slice(&plan.hidden_arrivals);
    flush(out, keep_overflow, output)
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            input
                .is_empty()
                .then(|| Mutex::new(ChangeSession::default()))
        },
    )
}

fn classify(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 0 {
        let mut session = ChangeSession::default();
        return run_classify(&mut session, input, false, output);
    }
    let Some(kept) = find::<Mutex<ChangeSession>>(id) else {
        return false;
    };
    let Ok(mut session) = kept.lock() else {
        return false;
    };
    run_classify(&mut session, input, true, output)
}

fn plan(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 0 {
        let mut session = ChangeSession::default();
        return run_plan(&mut session, input, false, output);
    }
    let Some(kept) = find::<Mutex<ChangeSession>>(id) else {
        return false;
    };
    let Ok(mut session) = kept.lock() else {
        return false;
    };
    run_plan(&mut session, input, true, output)
}

fn take(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(kept) = find::<Mutex<ChangeSession>>(id) else {
        return false;
    };
    let Ok(mut session) = kept.lock() else {
        return false;
    };
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != session.output.len() {
        return false;
    }
    for (place, &word) in chunks.iter_mut().zip(session.output.iter()) {
        *place = word.to_ne_bytes();
    }
    session.output.clear();
    true
}

loom_bridge::border! {
    answer telegram_chat_changes_open = open;
}

loom_bridge::border! {
    fill telegram_chat_changes_classify = classify;
    fill telegram_chat_changes_plan = plan;
    fill telegram_chat_changes_take = take;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn kept(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    fn row(id: u64) -> [u64; 6] {
        [id, 0, 0, 1, 1, 44.0f64.to_bits()]
    }

    #[test]
    fn invalid_inputs_and_handles_are_refused() {
        assert!(kept(open(0, &[1])).is_none());
        let id = kept(open(0, &[])).unwrap();
        let mut out = vec![0u8; 512];
        assert!(!classify(u64::MAX, &bytes(&[0, 0, 0, 0, 0]), &mut out));
        assert!(!classify(id, &[1; 7], &mut out));
        assert!(!classify(id, &bytes(&[0, 0, 100, 0, 0]), &mut out));
        assert!(!classify(id, &bytes(&[0, 0, 0, 0, 0]), &mut []));
        assert!(!plan(id, &bytes(&[99, 0, 0, 0]), &mut out));
        assert!(!plan(id, &bytes(&[0, 0, 0, 1, 8, 0]), &mut out));
        assert!(!take(id, &[1], &mut []));
    }

    #[test]
    fn classify_plan_and_overflow_take_round_trip() {
        let id = kept(open(0, &[])).unwrap();
        let mut input = vec![3, 0, 1, 2, 1, 10];
        input.extend_from_slice(&row(10));
        input.extend_from_slice(&row(11));
        input.extend_from_slice(&row(10));
        let mut small = vec![0u8; 8];
        assert!(classify(id, &bytes(&input), &mut small));
        let needed = u64::from_ne_bytes(small[..8].try_into().unwrap()) as usize;
        assert!(needed > 3);
        assert!(!take(id, &[], &mut vec![0u8; (needed - 1) * 8]));
        let mut buf = vec![0u8; needed * 8];
        assert!(take(id, &[], &mut buf));
        let words: Vec<u64> = buf
            .chunks_exact(8)
            .map(|c| u64::from_ne_bytes(c.try_into().unwrap()))
            .collect();
        assert_eq!(words[0], 1);
        assert_eq!(words[1], 1);
        assert_eq!(words[2], 1);
        assert_eq!(words[3], 11);

        let plan_in = vec![
            (1 << 9) | (1 << 10) | (1 << 11),
            12.0f64.to_bits(),
            1,
            1,
            1,
            40.0f64.to_bits(),
            0,
            1,
            0,
        ];
        let mut out = vec![0u8; 256];
        assert!(plan(id, &bytes(&plan_in), &mut out));
        let p: Vec<u64> = out
            .chunks_exact(8)
            .map(|c| u64::from_ne_bytes(c.try_into().unwrap()))
            .collect();
        assert!(p[0] > 0);
        assert_eq!(p[1], 1);
        assert_eq!(p[2], 1);
        assert_eq!(p[3], 1);
        assert_eq!(p[7], 2);
    }
}
