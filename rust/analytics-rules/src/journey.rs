//! What the journeys of `recording` and `sticker` share: the effects of an event and the shape of an answer.
//!
//! A message is the journey's state (none before it starts and after it ends), an event and its arguments.
//! The answer is the new state and the effects in the order the caller applies them.

use crate::Reader;

pub(crate) const SET: u8 = 1;
pub(crate) const STEP: u8 = 2;
pub(crate) const FINISH: u8 = 3;
pub(crate) const DISCARD: u8 = 4;
pub(crate) const GRANT: u8 = 5;

#[derive(Default)]
pub(crate) struct Effects(pub(crate) Vec<u8>);

impl Effects {
    fn text(&mut self, text: &str) {
        self.0.push(text.len() as u8);
        self.0.extend_from_slice(text.as_bytes());
    }

    pub(crate) fn set_text(&mut self, key: &str, value: &str) {
        self.0.push(SET);
        self.text(key);
        self.0.push(2);
        self.text(value);
    }

    pub(crate) fn set_flag(&mut self, key: &str, value: Option<bool>) {
        self.0.push(SET);
        self.text(key);
        self.0.push(value.map_or(0, |_| 1));
        self.0.extend(value.map(u8::from));
    }

    pub(crate) fn step(&mut self, step: &str) {
        self.0.push(STEP);
        self.text(step);
    }

    pub(crate) fn finish(&mut self, outcome: &str) {
        self.0.push(FINISH);
        self.text(outcome);
    }

    pub(crate) fn end(&mut self, step: &str, outcome: &str) {
        self.step(step);
        self.finish(outcome);
    }
}

/// Frames one event: `apply` takes the state, which is empty for none, and gives the new one.
pub(crate) fn answer(
    mut reader: Reader,
    apply: impl FnOnce(&[u8], u8, &mut Reader, &mut Effects) -> Option<Vec<u8>>,
) -> Option<Vec<u8>> {
    let length = usize::from(reader.byte()?);
    let state = reader.take(length)?;
    let event = reader.byte()?;
    let mut effects = Effects::default();
    let state = apply(state, event, &mut reader, &mut effects)?;
    reader.end()?;
    let mut answer = vec![state.len() as u8];
    answer.extend(state);
    answer.append(&mut effects.0);
    Some(answer)
}

#[cfg(test)]
pub(crate) mod tests;
