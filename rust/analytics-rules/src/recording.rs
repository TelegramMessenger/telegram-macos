//! The journey of one voice or video recording: what a call of `AnalyticsRecordingJourney` changes and records.
//!
//! The message is the journey's state (none before it starts and after it ends), an event and its arguments.
//! The answer is the new state and the effects in the order the caller applies them.

use crate::Reader;

const ATTEMPT: u8 = 1;
const RECORDING: u8 = 2;
const PAUSED: u8 = 3;
const TRANSCRIBING: u8 = 4;
const PREPARING_MEDIA: u8 = 5;
const PREPARING_TEXT: u8 = 6;
const SUBMITTING_MEDIA: u8 = 7;
const SUBMITTING_TEXT: u8 = 8;

const VOICE: u8 = 1;
const LOCKED: u8 = 2;
const REVIEWED: u8 = 4;
const TRIM_PENDING: u8 = 8;
const ONE_TIME: u8 = 16;

const SET: u8 = 1;
const STEP: u8 = 2;
const FINISH: u8 = 3;
const DISCARD: u8 = 4;
const GRANT: u8 = 5;

const SCHEDULE: [&str; 2] = ["open_schedule", "cancel_schedule"];
const CONFIRMATION: [&str; 2] = ["open_confirmation", "cancel_confirmation"];

#[derive(Default)]
struct Effects(Vec<u8>);

impl Effects {
    fn text(&mut self, text: &str) {
        self.0.push(text.len() as u8);
        self.0.extend_from_slice(text.as_bytes());
    }

    fn set_text(&mut self, key: &str, value: &str) {
        self.0.push(SET);
        self.text(key);
        self.0.push(2);
        self.text(value);
    }

    fn set_flag(&mut self, key: &str, value: Option<bool>) {
        self.0.push(SET);
        self.text(key);
        self.0.push(value.map_or(0, |_| 1));
        self.0.extend(value.map(u8::from));
    }

    fn step(&mut self, step: &str) {
        self.0.push(STEP);
        self.text(step);
    }

    fn finish(&mut self, outcome: &str) {
        self.0.push(FINISH);
        self.text(outcome);
    }

    fn end(&mut self, step: &str, outcome: &str) {
        self.step(step);
        self.finish(outcome);
    }
}

#[derive(Clone, Copy)]
struct Journey {
    stage: u8,
    flags: u8,
}

impl Journey {
    fn has(self, flag: u8) -> bool {
        self.flags & flag != 0
    }

    fn preparing(self) -> bool {
        matches!(self.stage, PREPARING_MEDIA | PREPARING_TEXT)
    }

    fn submitting(self) -> bool {
        matches!(self.stage, SUBMITTING_MEDIA | SUBMITTING_TEXT)
    }

    fn interactive(self) -> bool {
        !self.preparing() && !self.submitting()
    }

    fn reviewing(self) -> bool {
        self.stage == PAUSED && self.has(REVIEWED)
    }

    /// Moves to a stage where the preview and an unfinished trim no longer count.
    fn leave_preview(&mut self, stage: u8) {
        self.stage = stage;
        self.flags &= !(REVIEWED | TRIM_PENDING);
    }

    fn apply(&mut self, event: u8, reader: &mut Reader, effects: &mut Effects) -> Option<()> {
        match event {
            1 => {
                let granted = reader.byte()? != 0;
                if matches!(self.stage, ATTEMPT | TRANSCRIBING) {
                    effects.step(if granted { "permission_granted" } else { "permission_denied" });
                }
            }
            2 if self.stage == ATTEMPT => {
                self.stage = RECORDING;
                effects.step("start");
            }
            3 if self.stage == RECORDING && !self.has(LOCKED) => {
                self.flags |= LOCKED;
                effects.step("lock");
            }
            4 if self.stage == RECORDING => {
                self.leave_preview(PAUSED);
                effects.step("pause");
            }
            5 if self.stage == PAUSED && !self.has(REVIEWED) => {
                self.flags |= REVIEWED;
                effects.step("review");
            }
            // Whether a trim may be recorded, and whether the caller has to ask if anything changed.
            6 if self.reviewing() => {
                effects.0.push(GRANT);
                effects.0.push(u8::from(self.has(TRIM_PENDING)));
            }
            7 => {
                let (changed, committed) = (reader.byte()? != 0, reader.byte()? != 0);
                if self.reviewing() {
                    self.flags &= !TRIM_PENDING;
                    if committed && changed {
                        effects.step("trim");
                    } else if changed {
                        self.flags |= TRIM_PENDING;
                    }
                }
            }
            8 if self.reviewing() => effects.step("trim"),
            9 if self.stage == PAUSED => {
                self.leave_preview(RECORDING);
                effects.step("resume");
            }
            10 => {
                let value = reader.byte()? != 0;
                if matches!(self.stage, RECORDING | PAUSED) && self.has(ONE_TIME) != value {
                    self.flags ^= ONE_TIME;
                    effects.set_flag("one_time", Some(value));
                    effects.step(if value { "one_time_on" } else { "one_time_off" });
                }
            }
            11 if self.has(VOICE) && matches!(self.stage, RECORDING | PAUSED) => {
                self.leave_preview(TRANSCRIBING);
                self.flags &= !ONE_TIME;
                effects.set_flag("one_time", None);
                effects.step("transcribe");
            }
            12 if self.stage == TRANSCRIBING => {
                effects.set_text("result", "draft_inserted");
                effects.end("draft_inserted", "success");
            }
            13 => {
                let step = reader.text()?;
                let schedule = SCHEDULE.contains(&step);
                let delivery = schedule || CONFIRMATION.contains(&step);
                if delivery && self.interactive() && !(self.stage == ATTEMPT && schedule) {
                    effects.step(step);
                }
            }
            14 => {
                let reason = reader.text()?;
                if self.interactive() {
                    effects.set_text("last_blocker", reason);
                    effects.step("blocked");
                }
            }
            15 => {
                let reason = reader.text()?;
                if self.interactive() || self.preparing() {
                    effects.set_text("last_blocker", reason);
                    effects.end("blocked", "fail");
                }
            }
            16 if self.interactive() => effects.end("cancel", "cancelled"),
            17 => {
                let via = reader.text()?;
                let limit = via == "duration_limit" && (self.has(VOICE) || self.stage != RECORDING);
                if matches!(self.stage, RECORDING | PAUSED | TRANSCRIBING) && !limit {
                    let text = self.stage == TRANSCRIBING;
                    self.stage = if text { PREPARING_TEXT } else { PREPARING_MEDIA };
                    self.flags &= !TRIM_PENDING;
                    effects.set_text("submit_via", via);
                    effects.set_flag("one_time", (!text).then(|| self.has(ONE_TIME)));
                    effects.step("prepare_submission");
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            18 => {
                let scheduled = reader.byte()? != 0;
                if self.preparing() {
                    self.stage = if self.stage == PREPARING_TEXT { SUBMITTING_TEXT } else { SUBMITTING_MEDIA };
                    effects.set_flag("scheduled", Some(scheduled));
                    effects.step("submit");
                    effects.0.extend_from_slice(&[GRANT, 0]);
                }
            }
            19 => {
                let step = reader.text()?;
                if self.preparing() && (SCHEDULE.contains(&step) || CONFIRMATION.contains(&step)) {
                    effects.step(step);
                }
            }
            20 if self.preparing() => effects.end("cancel", "cancelled"),
            21 => {
                let reason = reader.text()?;
                if self.preparing() {
                    effects.set_text("last_blocker", reason);
                    effects.end("blocked", "fail");
                }
            }
            22 if self.preparing() => effects.0.push(DISCARD),
            // The result is only asked for while one is awaited; the stage it was asked in comes back.
            23 if self.submitting() => effects.0.extend_from_slice(&[GRANT, self.stage]),
            24 => {
                let (asked, result) = (reader.byte()?, reader.byte()?);
                if self.submitting() && self.stage == asked {
                    self.resolve(result, effects);
                }
            }
            2..=23 => {}
            _ => return None,
        }
        Some(())
    }

    /// 0: nothing is known, 1: accepted, 2: partially accepted, 3: rejected.
    fn resolve(self, result: u8, effects: &mut Effects) {
        let text = self.stage == SUBMITTING_TEXT;
        match result {
            1 => {
                effects.set_text("result", if text { "text_accepted" } else { "media_accepted" });
                effects.end("accepted", "success");
            }
            2 if text => {
                effects.set_text("result", "text_partially_accepted");
                effects.set_text("last_blocker", "enqueue_rejected");
                effects.end("partially_accepted", "fail");
            }
            3 => {
                effects.set_text("result", "rejected");
                effects.set_text("last_blocker", "enqueue_rejected");
                effects.end("rejected", "fail");
            }
            _ => effects.0.push(DISCARD),
        }
    }
}

pub(crate) fn answer(mut reader: Reader) -> Option<Vec<u8>> {
    let length = usize::from(reader.byte()?);
    let state = reader.take(length)?;
    let event = reader.byte()?;
    let mut effects = Effects::default();
    let state = match *state {
        // A journey that hasn't started, or has ended, only starts.
        [] if event == 0 => {
            let (voice, locked) = (reader.byte()? != 0, reader.byte()? != 0);
            Some(Journey { stage: ATTEMPT, flags: (u8::from(voice) * VOICE) | (u8::from(locked) * LOCKED) })
        }
        [] => {
            reader.0 = &[];
            None
        }
        [stage @ ATTEMPT..=SUBMITTING_TEXT, flags] => {
            let mut journey = Journey { stage, flags };
            journey.apply(event, &mut reader, &mut effects)?;
            Some(journey)
        }
        _ => return None,
    };
    reader.end()?;
    let mut answer = match state {
        Some(journey) => vec![2, journey.stage, journey.flags],
        None => vec![0],
    };
    answer.append(&mut effects.0);
    Some(answer)
}

#[cfg(test)]
mod tests;
