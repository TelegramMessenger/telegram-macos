//! The journey of media being sent: what a call of `AnalyticsMediaJourney` changes and records, framed as
//! `journey` says.

use crate::Reader;
use crate::journey::{self, DISCARD, Effects, GRANT};

const ACQUIRING: u8 = 1;
const PREPARING: u8 = 2;
const READY: u8 = 3;
const SUBMITTING: u8 = 4;

/// The limit of parts of one submission.
const PARTS: u16 = 256;

/// The steps a caller records by name.
const STEPS: [&str; 26] = [
    "add_paste",
    "add_drop",
    "add_picker",
    "add_paste_unchanged",
    "add_drop_unchanged",
    "remove_media",
    "reorder_media",
    "open_cover_picker",
    "cancel_cover_picker",
    "apply_cover",
    "remove_cover",
    "open_price",
    "apply_price",
    "cancel_price",
    "remove_price",
    "open_effect_premium",
    "open_editor",
    "apply_editor",
    "cancel_editor",
    "select_grouped",
    "select_ungrouped",
    "toggle_spoiler",
    "open_schedule",
    "cancel_schedule",
    "open_confirmation",
    "cancel_confirmation",
];
/// The steps that also say which mode was chosen.
const MODES: [(&str, &str); 3] = [("select_media", "media"), ("select_file", "file"), ("select_archive", "archive")];

/// What the parts that were not skipped ended with.
const ACCEPTED: u8 = 1;
const PARTIALLY: u8 = 2;
const REJECTED: u8 = 4;

#[derive(Default)]
struct Journey {
    stage: u8,
    retry_pending: bool,
    retries: u8,
    has_attachments: bool,
    expected: u16,
    resolved: u16,
    outcomes: u8,
    /// A bit for every part that has its result.
    parts: Vec<u8>,
}

impl Journey {
    fn editable(&self) -> bool {
        self.stage != SUBMITTING
    }

    fn awaits(&self, part: u16) -> bool {
        self.parts.get(usize::from(part / 8)).is_some_and(|bits| bits & (1 << (part % 8)) == 0)
    }

    fn block(&mut self, reason: &str, effects: &mut Effects) {
        effects.set_text("last_blocker", reason);
        effects.step("blocked");
    }

    fn retry(&mut self, effects: &mut Effects) {
        self.retry_pending = false;
        effects.retry(&mut self.retries);
    }

    fn resolve(&mut self, part: u16, result: &str, effects: &mut Effects) -> Option<()> {
        if self.stage != SUBMITTING {
            return Some(());
        }
        if part >= self.expected {
            effects.0.push(DISCARD);
            return Some(());
        }
        if !self.awaits(part) {
            return Some(());
        }
        let outcome = match result {
            "accepted" => ACCEPTED,
            "partially_accepted" => PARTIALLY,
            "rejected" => REJECTED,
            "skipped" => 0,
            // A part whose result nobody knows.
            "" => {
                effects.0.push(DISCARD);
                return Some(());
            }
            _ => return None,
        };
        self.parts[usize::from(part / 8)] |= 1 << (part % 8);
        self.resolved += 1;
        self.outcomes |= outcome;
        if self.resolved == self.expected {
            let result = match self.outcomes {
                0 => {
                    effects.0.push(DISCARD);
                    return Some(());
                }
                ACCEPTED => "accepted",
                REJECTED => "rejected",
                _ => "partially_accepted",
            };
            effects.set_text("submission_result", result);
            if self.outcomes == ACCEPTED {
                effects.end(result, "success");
            } else {
                effects.set_text("last_blocker", "enqueue_rejected");
                effects.end(result, "fail");
            }
        }
        Some(())
    }

    fn apply(&mut self, event: u8, reader: &mut Reader, effects: &mut Effects) -> Option<()> {
        match event {
            1 => {
                let (negative, count, mode) = (reader.byte()? != 0, reader.byte()?, reader.text()?);
                if self.editable() {
                    if negative {
                        effects.0.push(DISCARD);
                    } else {
                        self.has_attachments = count > 0;
                        effects.set_text("attachment_count", attachments(count));
                        effects.set_text("media_mode", mode);
                        if count > 0 {
                            effects.step("acquired");
                            effects.0.extend_from_slice(&[GRANT, 0]);
                        }
                    }
                }
            }
            2 => {
                if self.editable() {
                    self.stage = PREPARING;
                    effects.step("prepare");
                }
            }
            3 => {
                if self.editable() && self.has_attachments {
                    self.stage = READY;
                    effects.step("preview");
                }
            }
            4 => {
                let step = reader.text()?;
                if self.editable() {
                    if let Some((_, mode)) = MODES.iter().find(|mode| mode.0 == step) {
                        effects.set_text("media_mode", mode);
                        effects.step(step);
                    } else if STEPS.contains(&step) {
                        effects.step(step);
                    }
                }
            }
            5 => {
                let reason = reader.text()?;
                if self.editable() {
                    self.block(reason, effects);
                }
            }
            6 => {
                if self.editable() {
                    self.retry(effects);
                }
            }
            7 => {
                let reason = reader.text()?;
                if self.editable() {
                    self.retry_pending = true;
                    self.block(reason, effects);
                }
            }
            // A submission takes back the pending retry, so one is only pending while the media are edited.
            8 => {
                if self.retry_pending {
                    self.retry(effects);
                }
            }
            9 => {
                let (scheduled, silent) = (reader.byte()? != 0, reader.byte()? != 0);
                let parts = u16::from_le_bytes([reader.byte()?, reader.byte()?]);
                let via = reader.text()?;
                if self.stage == READY && self.has_attachments {
                    if !(1..=PARTS).contains(&parts) {
                        effects.0.push(DISCARD);
                    } else {
                        self.stage = SUBMITTING;
                        self.retry_pending = false;
                        self.expected = parts;
                        // A selection that outlasted a submission may submit again: what has a result keeps it.
                        self.parts.resize(self.parts.len().max(usize::from(parts.div_ceil(8))), 0);
                        effects.set_text("submit_via", via);
                        effects.set_flag("scheduled", Some(scheduled));
                        effects.set_flag("silent", Some(silent));
                        effects.step("submit");
                        effects.0.extend_from_slice(&[GRANT, 0]);
                    }
                }
            }
            10 => {
                if self.editable() {
                    effects.end("cancel", "cancelled");
                }
            }
            11 => {
                let reason = reader.text()?;
                if self.editable() {
                    effects.set_text("last_blocker", reason);
                    effects.end("blocked", "fail");
                }
            }
            12 => {
                if self.stage == SUBMITTING {
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            // Whether a group of messages is collected for a part; an empty one is skipped at once.
            13 => {
                let part = u16::from_le_bytes([reader.byte()?, reader.byte()?]);
                let count = reader.byte()?;
                if self.stage == SUBMITTING && part < self.expected && self.awaits(part) {
                    match count {
                        0 => self.resolve(part, "skipped", effects)?,
                        1 | 2 => effects.0.extend_from_slice(&[GRANT, 0]),
                        _ => effects.0.push(DISCARD),
                    }
                }
            }
            14 => {
                let part = u16::from_le_bytes([reader.byte()?, reader.byte()?]);
                let result = reader.text()?;
                self.resolve(part, result, effects)?;
            }
            // The selection is ready once its steps are recorded, whatever they led to.
            15 => self.stage = READY,
            _ => return None,
        }
        Some(())
    }

    fn read(state: &[u8]) -> Option<Self> {
        let &[stage @ ACQUIRING..=SUBMITTING, pending, retries, has, e0, e1, r0, r1, outcomes, ref parts @ ..] = state
        else {
            return None;
        };
        let (expected, resolved) = (u16::from_le_bytes([e0, e1]), u16::from_le_bytes([r0, r1]));
        (parts.len() >= usize::from(expected.div_ceil(8))).then(|| Journey {
            stage,
            retry_pending: pending != 0,
            retries,
            has_attachments: has != 0,
            expected,
            resolved,
            outcomes,
            parts: parts.to_vec(),
        })
    }

    /// The caller counts what is retained from the second, third and fifth to eighth bytes.
    fn write(self) -> Vec<u8> {
        let mut state = vec![self.stage, u8::from(self.retry_pending), self.retries, u8::from(self.has_attachments)];
        state.extend_from_slice(&self.expected.to_le_bytes());
        state.extend_from_slice(&self.resolved.to_le_bytes());
        state.push(self.outcomes);
        state.extend(self.parts);
        state
    }
}

/// How many attachments were chosen, as far as an event tells.
fn attachments(count: u8) -> &'static str {
    match count {
        0 => "0",
        1 => "1",
        2..=5 => "2_5",
        6..=20 => "6_20",
        21..=100 => "21_100",
        _ => "101_plus",
    }
}

pub(crate) fn answer(reader: Reader) -> Option<Vec<u8>> {
    journey::answer(reader, |state, event, reader, effects| {
        let journey = match state {
            // A journey that hasn't started, or has ended, only starts.
            [] if event == 0 => Journey { stage: ACQUIRING, ..Journey::default() },
            [] => {
                reader.0 = &[];
                return Some(Vec::new());
            }
            _ => {
                let mut journey = Journey::read(state)?;
                journey.apply(event, reader, effects)?;
                journey
            }
        };
        Some(journey.write())
    })
}

#[cfg(test)]
mod tests;
