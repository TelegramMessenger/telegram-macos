use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;
use telegram_chat_changes::{
    HistoryChangeClassifier, HistoryChangeRow, HistoryChangeViewport, HistoryChanges, HistoryEnter,
    HistoryMotionContext, HistoryMotionPlanner, HistoryMotionSuppression, HistoryRowDelivery,
    HistoryRowDirection, HistoryRowKind,
};

const MAX_ITEMS: usize = 1 << 22;
const EMPTY_MOTION: u64 = 2;

#[derive(Default)]
struct ChangeSession {
    previous: Vec<HistoryChangeRow<u64>>,
    next: Vec<HistoryChangeRow<u64>>,
    pending: Option<(HistoryChanges<u64>, HistoryChangeViewport<u64>)>,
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

    fn id(&mut self, limit: usize) -> Option<u64> {
        let id = self.u64()?;
        (id < limit as u64).then_some(id)
    }

    fn ids(&mut self, limit: usize) -> Option<HashSet<u64>> {
        let count = self.count(1)?;
        (0..count).map(|_| self.id(limit)).collect()
    }

    fn rows_into(
        &mut self,
        count: usize,
        limit: usize,
        dst: &mut Vec<HistoryChangeRow<u64>>,
    ) -> Option<()> {
        dst.clear();
        dst.reserve(count);
        for _ in 0..count {
            let id = self.id(limit)?;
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
            if packed >> 25 != 0 {
                return None;
            }
            let group = self.i64()?;
            dst.push(HistoryChangeRow {
                id,
                kind,
                direction,
                delivery,
                group_key: (packed & (1 << 24) != 0).then_some(group),
                content_revision: self.i64()?,
                attribute_revision: self.i64()?,
                height: self.f64()?,
                replaces: None,
            });
        }
        Some(())
    }
}

impl ChangeSession {
    fn classify(&mut self, input: &[u8], output: &mut [u8]) -> Option<()> {
        self.pending = None;
        let mut reader = Reader::new(input)?;
        let flags = reader.u64()?;
        if flags > 3 || output.len() != 8 {
            return None;
        }
        let previous = reader.count(6)?;
        let next = reader.count(6)?;
        reader.rows_into(previous, previous, &mut self.previous)?;
        let visible = reader.ids(previous)?;
        if reader.words.len() - reader.cursor != next * 6 {
            return None;
        }
        reader.rows_into(next, previous + next, &mut self.next)?;
        let viewport = HistoryChangeViewport::new(visible, None, flags & 1 != 0, flags & 2 != 0);
        let changes = HistoryChangeClassifier::classify(&self.previous, &self.next, &viewport);
        if changes.events.is_empty() {
            output.copy_from_slice(&EMPTY_MOTION.to_ne_bytes());
        } else {
            output.copy_from_slice(&u64::from(changes.has_live_edge_arrivals()).to_ne_bytes());
            self.pending = Some((changes, viewport));
        }
        Some(())
    }

    fn plan(&mut self, input: &[u8], output: &mut [u8]) -> Option<()> {
        let (changes, viewport) = self.pending.take()?;
        let limit = self.previous.len() + self.next.len();
        let mut reader = Reader::new(input)?;
        let flags = reader.u64()?;
        if flags > 15 {
            return None;
        }
        let inset = reader.f64()?;
        let travel = reader.f64()?;
        let visible = reader.ids(limit)?;
        let ghosts = reader.ids(limit)?;
        let count = reader.count(2)?;
        if count > self.next.len() || reader.words.len() - reader.cursor != count * 2 {
            return None;
        }
        let mut heights = HashMap::with_capacity(count);
        for _ in 0..count {
            heights.insert(reader.id(limit)?, reader.f64()?);
        }
        let context = HistoryMotionContext::new(
            if flags & 1 == 0 {
                HistoryMotionSuppression::None
            } else {
                HistoryMotionSuppression::Reflow
            },
            flags & 2 != 0,
            flags & 4 != 0,
            if inset > 48.0 { 48.0 } else { inset },
            |id: &u64| visible.contains(id),
            |id: &u64| heights.get(id).copied().unwrap_or_default(),
        );
        let motion = HistoryMotionPlanner::presentation(
            &changes,
            &viewport,
            &context,
            &ghosts,
            travel,
            flags & 8 != 0,
        );
        let (words, []) = output.as_chunks_mut::<8>() else {
            return None;
        };
        let fades = motion
            .enter
            .values()
            .filter(|enter| matches!(enter, HistoryEnter::Fade))
            .count();
        let offsets = motion.enter.len() - fades;
        let needed = 4 + offsets * 2 + fades + motion.exit.len();
        let words = words.get_mut(..needed)?;
        let flags = u64::from(motion.slides)
            | (u64::from(motion.resizes) << 1)
            | (u64::from(motion.follows) << 2);
        words[0] = flags.to_ne_bytes();
        words[1] = (offsets as u64).to_ne_bytes();
        words[2] = (fades as u64).to_ne_bytes();
        words[3] = (motion.exit.len() as u64).to_ne_bytes();
        let mut offset = 4;
        let mut fade = offset + offsets * 2;
        for (id, enter) in motion.enter {
            match enter {
                HistoryEnter::Fade => {
                    words[fade] = id.to_ne_bytes();
                    fade += 1;
                }
                HistoryEnter::Rise(distance) | HistoryEnter::Slide(distance) => {
                    words[offset] = id.to_ne_bytes();
                    words[offset + 1] = distance.to_bits().to_ne_bytes();
                    offset += 2;
                }
            }
        }
        for (word, id) in words[fade..].iter_mut().zip(motion.exit) {
            *word = id.to_ne_bytes();
        }
        Some(())
    }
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
    let Some(kept) = find::<Mutex<ChangeSession>>(id) else {
        return false;
    };
    let Ok(mut session) = kept.lock() else {
        return false;
    };
    session.classify(input, output).is_some()
}

fn plan(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<ChangeSession>>(id) else {
        return false;
    };
    let Ok(mut session) = kept.lock() else {
        return false;
    };
    session.plan(input, output).is_some()
}

loom_bridge::border! {
    answer telegram_chat_changes_open = open;
}

loom_bridge::border! {
    fill telegram_chat_changes_classify = classify;
    fill telegram_chat_changes_plan = plan;
}

#[cfg(test)]
mod tests;
