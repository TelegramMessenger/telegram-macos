//! The journey of one sticker: what a call of `AnalyticsStickerJourney` changes and records, framed as
//! `journey` says.

use crate::Reader;
use crate::journey::{self, DISCARD, Effects, GRANT};

const NONE: u8 = 0;
const ACQUIRING_IMAGE: u8 = 1;
const ACQUIRING_STICKER: u8 = 2;
const PREPARING: u8 = 3;
const EDITING: u8 = 4;
const READY: u8 = 5;
const NAMING: u8 = 6;
const PREPARING_SEND: u8 = 7;
const SUBMITTING: u8 = 8;

const COMPOSER_CREATE: u8 = 1;
const PACK_ADD_IMAGE: u8 = 2;
const PACK_ADD_EXISTING: u8 = 3;
const PACK_REPLACE: u8 = 4;
const PACK_RENAME: u8 = 5;

/// In the order of their numbers, which start at one.
const ENTRIES: [&str; 5] = ["composer_create", "pack_add_image", "pack_add_existing", "pack_replace", "pack_rename"];
const DESTINATIONS: [&str; 6] = ["send", "favorites", "new_pack", "existing_pack", "replacement", "rename"];

const SEND: u8 = 1;
const NEW_PACK: u8 = 3;
const EXISTING_PACK: u8 = 4;
const REPLACEMENT: u8 = 5;
const RENAME: u8 = 6;

const RETRY_PENDING: u8 = 1;
const SUBMITTED: u8 = 2;

const ATTEMPTS: u16 = 256;

const DELIVERY: [&str; 4] = ["open_schedule", "cancel_schedule", "open_confirmation", "cancel_confirmation"];

fn number(table: &[&str], name: &str) -> Option<u8> {
    table.iter().position(|entry| *entry == name).map(|index| index as u8 + 1)
}

#[derive(Clone, Copy)]
struct Journey {
    stage: u8,
    entry: u8,
    destination: u8,
    retries: u8,
    bits: u8,
    /// One less than the number of the last submission, once `SUBMITTED` is set.
    last: u8,
}

impl Journey {
    fn started(entry: u8, effects: &mut Effects) -> Option<Self> {
        let (destination, stage, step) = match entry {
            COMPOSER_CREATE => (NONE, ACQUIRING_IMAGE, "open_image_picker"),
            PACK_ADD_IMAGE => (EXISTING_PACK, ACQUIRING_IMAGE, "open_image_picker"),
            PACK_ADD_EXISTING => (EXISTING_PACK, ACQUIRING_STICKER, "open_sticker_picker"),
            PACK_REPLACE => (REPLACEMENT, ACQUIRING_IMAGE, "open_image_picker"),
            PACK_RENAME => (RENAME, NAMING, "open_name"),
            _ => return None,
        };
        let journey = Journey { stage, entry, destination, retries: 0, bits: 0, last: 0 };
        effects.step(step);
        journey.record_destination(effects);
        Some(journey)
    }

    fn record_destination(self, effects: &mut Effects) {
        match self.destination.checked_sub(1).and_then(|index| DESTINATIONS.get(usize::from(index))) {
            Some(name) => effects.set_text("destination", name),
            None => effects.set_flag("destination", None),
        }
    }

    fn can_edit(self) -> bool {
        !matches!(self.entry, PACK_ADD_EXISTING | PACK_RENAME)
    }

    fn submissions(self) -> u16 {
        if self.bits & SUBMITTED != 0 { u16::from(self.last) + 1 } else { 0 }
    }

    /// The send that was prepared as submission number `before + 1` is still the one being prepared.
    fn sending(self, before: u8) -> bool {
        self.stage == PREPARING_SEND && self.submissions() == u16::from(before)
    }

    /// Submission number `before + 1` is the one being awaited.
    fn awaiting(self, before: u8) -> bool {
        self.stage == SUBMITTING && self.submissions() == u16::from(before) + 1
    }

    fn advance(&mut self, stage: u8, step: &str, effects: &mut Effects) {
        self.stage = stage;
        effects.step(step);
    }

    fn submit(&mut self, effects: &mut Effects) {
        if self.destination == NONE {
            return;
        }
        let Ok(last) = u8::try_from(self.submissions()) else {
            effects.0.push(DISCARD);
            return;
        };
        self.last = last;
        self.bits |= SUBMITTED;
        self.stage = SUBMITTING;
        if self.bits & RETRY_PENDING != 0 {
            self.bits &= !RETRY_PENDING;
            self.retries = (self.retries + 1).min(4);
            effects.set_text(
                "retry_count",
                match self.retries {
                    1 => "1",
                    2 | 3 => "2_3",
                    _ => "4_plus",
                },
            );
            effects.step("retry");
        }
        effects.step("submit");
        effects.0.extend_from_slice(&[GRANT, 0]);
    }

    fn apply(&mut self, event: u8, reader: &mut Reader, effects: &mut Effects) -> Option<()> {
        match event {
            1 if self.stage == ACQUIRING_IMAGE => self.advance(PREPARING, "image_selected", effects),
            2 if self.stage == PREPARING || (self.stage == READY && self.can_edit()) => {
                self.advance(EDITING, "open_editor", effects);
            }
            3 => {
                let mode = reader.text()?;
                if self.stage == EDITING || (self.stage == READY && self.can_edit()) {
                    self.stage = READY;
                    effects.set_text("image_mode", mode);
                    effects.step("apply_editor");
                }
            }
            4 if self.stage == ACQUIRING_STICKER => self.advance(READY, "sticker_selected", effects),
            // A destination is chosen in two calls: the caller checks the scope before a name is asked for.
            5 => {
                let chosen = number(&DESTINATIONS, reader.text()?)?;
                if self.stage == READY && self.entry == COMPOSER_CREATE && chosen <= EXISTING_PACK {
                    if self.destination != chosen {
                        self.destination = chosen;
                        self.record_destination(effects);
                        effects.step("choose_destination");
                    }
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            6 => {
                let chosen = number(&DESTINATIONS, reader.text()?)?;
                if self.stage == READY && chosen == NEW_PACK {
                    self.advance(NAMING, "open_name", effects);
                }
            }
            7 if self.stage == NAMING => self.advance(READY, "accept_name", effects),
            8 if self.stage == NAMING => {
                if self.entry == PACK_RENAME {
                    effects.end("cancel", "cancelled");
                } else {
                    self.stage = READY;
                    self.destination = NONE;
                    self.record_destination(effects);
                    effects.step("cancel_name");
                }
            }
            9 => {
                let reason = reader.text()?;
                if self.stage != SUBMITTING {
                    effects.set_text("last_blocker", reason);
                    effects.step("blocked");
                }
            }
            10 => {
                let reason = reader.text()?;
                if self.stage != SUBMITTING {
                    effects.set_text("last_blocker", reason);
                    effects.end("blocked", "fail");
                }
            }
            11 if self.stage == READY && self.destination == SEND => {
                if self.submissions() < ATTEMPTS {
                    self.advance(PREPARING_SEND, "prepare_send", effects);
                    effects.0.extend_from_slice(&[GRANT, 0]);
                } else {
                    effects.0.push(DISCARD);
                }
            }
            // Asked after the step of 11: how many submissions there were before the prepared send.
            12 if self.stage == PREPARING_SEND => {
                effects.0.extend_from_slice(&[GRANT, u8::try_from(self.submissions()).ok()?]);
            }
            13 => {
                let (before, step) = (reader.byte()?, reader.text()?);
                if DELIVERY.contains(&step) && self.sending(before) {
                    effects.step(step);
                }
            }
            14 => {
                let before = reader.byte()?;
                let (scheduled, silent) = (reader.byte()? != 0, reader.byte()? != 0);
                if self.sending(before) {
                    effects.set_flag("scheduled", Some(scheduled));
                    effects.set_flag("silent", Some(silent));
                    self.submit(effects);
                }
            }
            15 if self.stage == READY && self.destination != SEND => self.submit(effects),
            // Asked after the steps of 14 and 15: one less than the number of the awaited submission.
            16 if self.stage == SUBMITTING => effects.0.extend_from_slice(&[GRANT, self.last]),
            17 => {
                if self.sending(reader.byte()?) {
                    effects.end("cancel", "cancelled");
                }
            }
            18 => {
                let (before, reason) = (reader.byte()?, reader.text()?);
                if self.sending(before) {
                    effects.set_text("last_blocker", reason);
                    effects.end("blocked", "fail");
                }
            }
            19 => {
                if self.sending(reader.byte()?) {
                    effects.0.push(DISCARD);
                }
            }
            // Whether the send request of that number still speaks for the journey.
            20 => {
                let before = reader.byte()?;
                if self.sending(before) || self.awaiting(before) {
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            // The result is only asked for while one is awaited.
            21 => {
                if self.awaiting(reader.byte()?) {
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            // 0: nothing is known, 1: accepted, 2: to be tried again, 3: rejected for good.
            22 => {
                let (before, result) = (reader.byte()?, reader.byte()?);
                let reason = if matches!(result, 2 | 3) { reader.text()? } else { "" };
                if self.awaiting(before) {
                    match result {
                        1 => effects.end("accepted", "success"),
                        2 => {
                            self.stage = READY;
                            self.bits |= RETRY_PENDING;
                            effects.set_text("last_blocker", reason);
                            effects.step("rejected");
                        }
                        3 => {
                            effects.set_text("last_blocker", reason);
                            effects.end("rejected", "fail");
                        }
                        _ => effects.0.push(DISCARD),
                    }
                }
            }
            23 => {
                if self.awaiting(reader.byte()?) {
                    effects.0.push(DISCARD);
                }
            }
            24 if self.stage != SUBMITTING => effects.end("cancel", "cancelled"),
            25 if !matches!(self.stage, SUBMITTING | PREPARING_SEND) => effects.0.push(DISCARD),
            26 if !matches!(self.stage, NAMING | SUBMITTING | PREPARING_SEND) => effects.0.push(DISCARD),
            1..=26 => {}
            _ => return None,
        }
        Some(())
    }
}

pub(crate) fn answer(reader: Reader) -> Option<Vec<u8>> {
    journey::answer(reader, |state, event, reader, effects| {
        let journey = match *state {
            // A journey that hasn't started, or has ended, only starts.
            [] if event == 0 => Journey::started(number(&ENTRIES, reader.text()?)?, effects)?,
            [] => {
                reader.0 = &[];
                return Some(Vec::new());
            }
            [stage @ ACQUIRING_IMAGE..=SUBMITTING, entry, destination, retries, bits, last] => {
                let mut journey = Journey { stage, entry, destination, retries, bits, last };
                journey.apply(event, reader, effects)?;
                journey
            }
            _ => return None,
        };
        let Journey { stage, entry, destination, retries, bits, last } = journey;
        Some(vec![stage, entry, destination, retries, bits, last])
    })
}

#[cfg(test)]
mod tests;
