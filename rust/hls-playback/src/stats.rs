use std::collections::BTreeMap;

/// What one playback was like, for the log.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Summary {
    pub stalls: u32,
    pub stall_time: f64,
    pub seek_waits: u32,
    pub seek_wait_time: f64,
    pub played_time: f64,
    pub level_times: BTreeMap<usize, f64>,
    pub level_switches: u32,
}

#[derive(Clone, Copy, Debug)]
enum Wait {
    Stall(f64),
    Seek(f64),
}

/// Waiting for data after the first frame is a stall, unless a seek came after the last moment of playing. Waiting
/// during a pause is nothing.
#[derive(Clone, Debug, Default)]
pub struct Stats {
    closed: Summary,
    has_first_frame: bool,
    is_seeking: bool,
    wait: Option<Wait>,
    last_event: f64,
    last_level: Option<usize>,
    playhead: Option<(Option<usize>, f64)>,
}

fn add(summary: &mut Summary, wait: Option<Wait>, now: f64) {
    match wait {
        Some(Wait::Stall(start)) => summary.stall_time += (now - start).max(0.0),
        Some(Wait::Seek(start)) => summary.seek_wait_time += (now - start).max(0.0),
        None => {}
    }
}

impl Stats {
    pub fn first_frame(&mut self, now: f64) {
        self.has_first_frame = true;
        self.last_event = now;
    }

    pub fn seek(&mut self, now: f64) {
        self.is_seeking = true;
        if matches!(self.wait, Some(Wait::Stall(_))) {
            self.close(now);
            self.open(now);
        }
        self.last_event = now;
    }

    pub fn status(&mut self, is_buffering: bool, is_play_requested: bool, now: f64) {
        if is_buffering && is_play_requested {
            if self.has_first_frame && self.wait.is_none() {
                self.open(now);
            }
        } else {
            self.close(now);
            self.is_seeking &= !is_play_requested || is_buffering;
        }
        self.last_event = now;
    }

    pub fn playhead(&mut self, level: Option<usize>, is_playing: bool, now: f64) {
        if let Some((level, since)) = self.playhead
            && now > since
        {
            self.closed.played_time += now - since;
            if let Some(level) = level {
                *self.closed.level_times.entry(level).or_default() += now - since;
            }
        }
        if level.is_some() {
            self.closed.level_switches += u32::from(self.last_level.is_some() && self.last_level != level);
            self.last_level = level;
        }
        self.playhead = is_playing.then_some((level, now));
        self.last_event = now;
    }

    /// Counts a wait that still goes on up to the last event.
    pub fn summary(&self) -> Summary {
        let mut result = self.closed.clone();
        add(&mut result, self.wait, self.last_event);
        result
    }

    fn open(&mut self, now: f64) {
        if self.is_seeking {
            self.wait = Some(Wait::Seek(now));
            self.closed.seek_waits += 1;
        } else {
            self.wait = Some(Wait::Stall(now));
            self.closed.stalls += 1;
        }
    }

    fn close(&mut self, now: f64) {
        add(&mut self.closed, self.wait.take(), now);
    }
}
