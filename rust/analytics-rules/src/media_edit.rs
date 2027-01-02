//! The journey of one media edit: what a call of `AnalyticsMediaEditJourney` changes and records, framed as
//! `journey` says.

use crate::Reader;
use crate::journey::{self, DISCARD, Effects, GRANT, bucket};

const EDITING: u8 = 1;
const SUBMITTING: u8 = 2;

const ACTIVE: u8 = 1;
const ALLOWS_RETRY: u8 = 2;
const RETRY_PENDING: u8 = 4;

/// The limit of replacements and of submissions.
const NUMBERS: u16 = 256;

/// An entry and the step that records it.
const ENTRIES: [(&str, &str); 5] = [
    ("clipboard", "paste"),
    ("drop_target", "drop"),
    ("replacement_picker", "open_picker"),
    ("attachment", "attach"),
    ("photo_editor", "open_editor"),
];
const PHOTO_EDITOR: u8 = 5;
const MODES: [&str; 2] = ["media", "file"];

/// Entries and modes are kept as their place in the table, counted from one.
fn entry(name: &str) -> Option<(u8, &'static str)> {
    let index = ENTRIES.iter().position(|entry| entry.0 == name)?;
    Some((index as u8 + 1, ENTRIES[index].1))
}

#[derive(Clone, Copy, Default)]
struct Journey {
    stage: u8,
    bits: u8,
    retries: u8,
    replacements: u16,
    submissions: u16,
    applied: u16,
    /// The number of the replacement being chosen, or zero, with its mode and entry.
    pending: u16,
    mode: u8,
    entry: u8,
}

impl Journey {
    fn has(self, bit: u8) -> bool {
        self.bits & bit != 0
    }

    fn editing(self) -> bool {
        self.stage == EDITING
    }

    fn awaiting(self, before: u8) -> bool {
        self.stage == SUBMITTING && self.submissions == u16::from(before) + 1
    }

    fn chosen(self, token: u16) -> bool {
        self.editing() && self.pending != 0 && self.pending == token
    }

    fn can_retry(self) -> bool {
        self.has(ALLOWS_RETRY) && self.has(ACTIVE)
    }

    fn clear_pending(&mut self) {
        (self.pending, self.mode, self.entry) = (0, 0, 0);
    }

    fn block(&mut self, reason: &str, effects: &mut Effects) {
        self.bits |= RETRY_PENDING;
        effects.set_text("last_blocker", reason);
        effects.step("blocked");
    }

    fn apply(&mut self, event: u8, reader: &mut Reader, effects: &mut Effects) -> Option<()> {
        match event {
            // A replacement is begun in three calls, each of which may record a step of its own.
            1 if self.stage == SUBMITTING && self.can_retry() => {
                self.stage = EDITING;
                self.bits |= RETRY_PENDING;
                effects.step("supersede_submission");
            }
            // The one check for a new replacement: what a call records here is followed by 3 whatever it changed.
            2 if self.editing() => {
                if self.replacements >= NUMBERS {
                    effects.0.push(DISCARD);
                } else {
                    if self.pending != 0 {
                        effects.step("supersede_replacement");
                    }
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            3 => {
                let (number, step) = entry(reader.text()?)?;
                let mode = reader.text()?;
                let mode = MODES.iter().position(|name| *name == mode)? as u8 + 1;
                self.replacements = self.replacements.saturating_add(1);
                (self.pending, self.mode, self.entry) = (self.replacements, mode, number);
                effects.step(step);
            }
            // A replacement refused at once: counted and recorded, then the caller reports the blocker.
            4 => {
                let (_, step) = entry(reader.text()?)?;
                if self.editing() {
                    if self.replacements >= NUMBERS {
                        effects.0.push(DISCARD);
                    } else {
                        self.replacements += 1;
                        effects.step(step);
                        effects.0.extend_from_slice(&[GRANT, 0]);
                    }
                }
            }
            5 => {
                let reason = reader.text()?;
                if self.editing() {
                    self.block(reason, effects);
                }
            }
            6 => {
                let (token, reason) = (number(reader)?, reader.text()?);
                if self.chosen(token) {
                    self.clear_pending();
                    self.block(reason, effects);
                }
            }
            7 => {
                if self.chosen(number(reader)?) {
                    if let Some(mode) = MODES.get(usize::from(self.mode).wrapping_sub(1)) {
                        effects.set_text("media_mode", mode);
                    }
                    self.clear_pending();
                    self.applied = self.applied.saturating_add(1);
                    effects.set_text("replacement_count", bucket(self.applied));
                    effects.step("apply_replacement");
                }
            }
            8 => {
                if self.chosen(number(reader)?) {
                    effects.step(if self.entry == PHOTO_EDITOR { "cancel_editor" } else { "cancel_selection" });
                    self.clear_pending();
                }
            }
            9 => {
                let (scheduled, allows) = (reader.byte()? != 0, reader.byte()? != 0);
                if self.editing() {
                    if self.pending != 0 || self.applied == 0 || self.submissions >= NUMBERS {
                        effects.0.push(DISCARD);
                    } else {
                        self.stage = SUBMITTING;
                        self.submissions += 1;
                        self.bits = (self.bits & !ALLOWS_RETRY) | (u8::from(allows) * ALLOWS_RETRY);
                        if self.has(RETRY_PENDING) {
                            self.bits &= !RETRY_PENDING;
                            effects.retry(&mut self.retries);
                        }
                        effects.set_flag("scheduled", Some(scheduled));
                        effects.step("submit");
                        effects.0.extend_from_slice(&[GRANT, (self.submissions - 1) as u8]);
                    }
                }
            }
            10 => {
                self.bits &= !ACTIVE;
                if self.stage != SUBMITTING {
                    effects.0.push(DISCARD);
                }
            }
            11 if self.stage == SUBMITTING && self.can_retry() => {
                self.stage = EDITING;
                self.bits |= RETRY_PENDING;
                effects.step("cancel_submission");
            }
            12 if self.editing() => effects.end("cancel", "cancelled"),
            // The result is only asked for while one is awaited.
            13 => {
                if self.awaiting(reader.byte()?) {
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            // 0: nothing is known, 1: applied, 2: failed.
            14 => {
                let (before, result) = (reader.byte()?, reader.byte()?);
                let reason = if result == 2 { reader.text()? } else { "" };
                if self.awaiting(before) {
                    match result {
                        1 => effects.end("applied", "success"),
                        2 => {
                            effects.set_text("last_blocker", reason);
                            effects.step("rejected");
                            if self.can_retry() {
                                effects.0.extend_from_slice(&[GRANT, 0]);
                            } else {
                                effects.finish("fail");
                            }
                        }
                        _ => effects.0.push(DISCARD),
                    }
                }
            }
            // The journey that goes on after a rejection is edited again, whatever the steps of 14 led to.
            15 => {
                self.stage = EDITING;
                self.bits |= RETRY_PENDING;
            }
            16 => {
                if self.awaiting(reader.byte()?) {
                    effects.0.push(DISCARD);
                }
            }
            // The numbers of the newest replacement and submission, less one.
            17 if self.replacements > 0 => effects.0.extend_from_slice(&[GRANT, (self.replacements - 1) as u8]),
            18 if self.submissions > 0 => effects.0.extend_from_slice(&[GRANT, (self.submissions - 1) as u8]),
            1..=18 => {}
            _ => return None,
        }
        Some(())
    }

    fn read(state: &[u8]) -> Option<Self> {
        let &[stage @ EDITING..=SUBMITTING, bits, retries, r0, r1, s0, s1, a0, a1, p0, p1, mode, entry] = state else {
            return None;
        };
        let (replacements, submissions) = (u16::from_le_bytes([r0, r1]), u16::from_le_bytes([s0, s1]));
        let (applied, pending) = (u16::from_le_bytes([a0, a1]), u16::from_le_bytes([p0, p1]));
        Some(Journey { stage, bits, retries, replacements, submissions, applied, pending, mode, entry })
    }

    fn write(self) -> Vec<u8> {
        let mut state = vec![self.stage, self.bits, self.retries];
        for number in [self.replacements, self.submissions, self.applied, self.pending] {
            state.extend_from_slice(&number.to_le_bytes());
        }
        state.extend_from_slice(&[self.mode, self.entry]);
        state
    }
}

fn number(reader: &mut Reader) -> Option<u16> {
    Some(u16::from_le_bytes([reader.byte()?, reader.byte()?]))
}

pub(crate) fn answer(reader: Reader) -> Option<Vec<u8>> {
    journey::answer(reader, |state, event, reader, effects| {
        let journey = match state {
            // A journey that hasn't started, or has ended, only starts.
            [] if event == 0 => Journey { stage: EDITING, bits: ACTIVE, ..Journey::default() },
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
