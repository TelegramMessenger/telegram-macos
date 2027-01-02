use super::{Order, Player, Topic, loading::Origin};
use crate::Stats;

/// Below this much ahead the video goes before the other downloads, until it has twice as much.
const HURRY: f64 = 10.0;

#[derive(Clone, Copy, Debug, Default)]
pub(super) struct Times {
    pub started: Option<f64>,
    pub first_load: Option<f64>,
    pub first_load_done: Option<f64>,
    pub first_part: Option<f64>,
    pub first_part_done: Option<f64>,
}

/// What the log tells about one playback.
#[derive(Debug)]
pub(super) struct Report {
    name: i64,
    opened: f64,
    asked_to_play: Option<f64>,
    has_first_frame: bool,
    pub times: Times,
    pub first_segment: Option<(usize, Origin)>,
    pub network_bytes: i64,
    /// The segments that came from the disk.
    pub disk_bytes: i64,
    pub abandons: u32,
    pub stats: Stats,
    pub is_start_requested: bool,
    pub is_play_requested: bool,
    is_moving: bool,
    is_in_hurry: bool,
}

fn ms(seconds: f64) -> i64 {
    (seconds * 1000.0) as i64
}

impl Report {
    pub fn new(name: i64, now: f64) -> Self {
        Self {
            name,
            opened: now,
            asked_to_play: None,
            has_first_frame: false,
            times: Times::default(),
            first_segment: None,
            network_bytes: 0,
            disk_bytes: 0,
            abandons: 0,
            stats: Stats::default(),
            is_start_requested: false,
            is_play_requested: false,
            is_moving: false,
            is_in_hurry: false,
        }
    }

    pub fn since_open(&self, now: f64) -> i64 {
        ms(now - self.opened)
    }

    pub fn play(&mut self, now: f64) {
        self.is_play_requested = true;
        self.asked_to_play.get_or_insert(now);
    }
}

impl Player {
    pub(super) fn status(&mut self, is_buffering: bool, is_play_requested: bool) {
        self.report.is_moving = is_play_requested && !is_buffering;
        self.report.is_play_requested = is_play_requested;
        if self.report.is_moving {
            self.first_frame();
        }
        self.report.stats.status(is_buffering, is_play_requested, self.answer.now);
        self.note_playhead();
    }

    pub(super) fn note_playhead(&mut self) {
        let level = self.buffer.part_at(self.position).map(|part| part.key.level);
        self.report.stats.playhead(level, self.report.is_moving, self.answer.now);
    }

    pub(super) fn hurry(&mut self) {
        let wanted = if self.report.is_in_hurry { HURRY * 2.0 } else { HURRY };
        let is_in_hurry = self.report.is_play_requested && self.buffer.length_from(self.position) < wanted;
        if is_in_hurry != self.report.is_in_hurry {
            self.report.is_in_hurry = is_in_hurry;
            self.order(Order::Hurry(is_in_hurry));
        }
    }

    pub(super) fn first_frame(&mut self) {
        if std::mem::replace(&mut self.report.has_first_frame, true) {
            return;
        }
        let now = self.answer.now;
        self.report.stats.first_frame(now);
        let Report { name, opened, asked_to_play, times, first_segment, .. } = &self.report;
        let since_open = |time: Option<f64>| time.map_or(-1, |time| ms(time - opened));
        let (quality, origin) = match first_segment {
            Some((level, origin)) => (self.levels[*level].key.to_string(), origin.name()),
            None => ("unknown".into(), "unknown"),
        };
        let text = format!(
            "HLSStart file={name} engine=native initToPlayMs={} playToFirstFrameMs={} initToFirstFrameMs={} startQuality={quality} firstSegment={origin} startedMs={} firstLoadMs={} firstLoadDoneMs={} firstAppendMs={} firstAppendDoneMs={}",
            since_open(*asked_to_play),
            asked_to_play.map_or(-1, |asked| ms(now - asked)),
            ms(now - opened),
            since_open(times.started),
            since_open(times.first_load),
            since_open(times.first_load_done),
            since_open(times.first_part),
            since_open(times.first_part_done),
        );
        self.order(Order::Log { topic: Topic::Start, text });
    }

    pub(super) fn log_session(&mut self) {
        let Report { name, network_bytes, disk_bytes, abandons, stats, .. } = &self.report;
        let summary = stats.summary();
        let seconds = |(&level, seconds): (&usize, &f64)| format!("{}:{seconds:.1}", self.levels[level].key);
        let levels: Vec<_> = summary.level_times.iter().map(seconds).collect();
        let levels = if levels.is_empty() { "none".into() } else { levels.join(",") };
        let estimate = self.measured().map_or("none".into(), |known| (known.estimate() as i64).to_string());
        let text = format!(
            "HLSSession file={name} network={} stalls={} stallMs={} seekWaits={} seekWaitMs={} playedMs={} levels={levels} switches={} networkBytes={network_bytes} diskBytes={disk_bytes} abandons={abandons} estimate={estimate}",
            self.store().name(self.network),
            summary.stalls,
            ms(summary.stall_time),
            summary.seek_waits,
            ms(summary.seek_wait_time),
            ms(summary.played_time),
            summary.level_switches,
        );
        self.order(Order::Log { topic: Topic::Session, text });
    }
}
