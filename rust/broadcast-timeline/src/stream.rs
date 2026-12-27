use crate::PART_DURATION_MS;

/// Where each unified part of a stream plays: after the audio of the part before it when it follows
/// directly, and else at its own timestamp.
#[derive(Clone, Copy, Debug, Default)]
pub struct Stream {
    last: Option<(i64, f64, Option<f64>)>,
}

impl Stream {
    pub fn offset(&mut self, timestamp_ms: i64, audio_duration_seconds: Option<f64>) -> f64 {
        let mut offset = timestamp_ms as f64 / 1000.0;
        if let Some((last_ms, last_offset, Some(duration))) = self.last
            && last_ms.checked_add(PART_DURATION_MS) == Some(timestamp_ms)
        {
            offset = last_offset + duration;
        }
        self.last = Some((timestamp_ms, offset, audio_duration_seconds));
        offset
    }
}
