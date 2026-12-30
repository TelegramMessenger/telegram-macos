use crate::PART_DURATION_MS;

#[derive(Clone, Copy, Debug, Default)]
pub struct Placed {
    pub timestamp_ms: i64,
    pub offset: f64,
    pub audio_duration: Option<f64>,
}

impl Placed {
    pub fn next_offset(&self, timestamp_ms: i64) -> f64 {
        match self.audio_duration {
            Some(duration) if self.timestamp_ms.checked_add(PART_DURATION_MS) == Some(timestamp_ms) => {
                self.offset + duration
            }
            _ => timestamp_ms as f64 / 1000.0,
        }
    }
}
