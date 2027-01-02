use super::{
    Player, Segments,
    loading::{Load, Origin, Request},
};
use crate::{
    Key, MAX_HOLE, Part,
    abr::{FIRST_BYTE, Limits, MAX_STARVATION, prefer_disk},
    start_level,
};

const MAX_BUFFER_AHEAD: f64 = 60.0;
const MAX_LOADS: usize = 2;
/// The next load begins while the newest one still owes at most this, so that the connection never runs dry.
const PIPELINE_BYTES: i64 = 786_432;
/// At the start the measured network picks a level only above this quality. Below it the quality that the chat loads
/// ahead is better.
const MEASURED_START: i64 = 480;
/// The player needs this much ahead to play.
const PLAYER_BUFFER: f64 = 1.0;
/// So near the start of a part the whole part counts as being ahead.
const START_OF_PART: f64 = 0.5;

impl Player {
    /// The next segment of a level that is neither in the player nor on its way. One that reaches less than `MAX_HOLE`
    /// over `end` counts as played.
    fn next_segment(&self, level: usize, end: f64) -> Option<Request> {
        let playlist = self.segments(level)?;
        let first = playlist.index_at(end + MAX_HOLE).or_else(|| playlist.index_at(end))?;
        let index = (first..playlist.segments.len()).find(|&index| {
            let key = Key { level, index };
            !self.buffer.contains(key) && self.pending().all(|request| request.key != key)
        })?;
        let segment = &playlist.segments[index];
        Some(Request {
            key: Key { level, index },
            init: playlist.init.clone(),
            data: segment.bytes.clone(),
            start: segment.start,
            end: segment.end(),
            duration: segment.duration,
        })
    }

    fn is_next_on_disk(&self, level: usize, end: f64) -> bool {
        self.next_segment(level, end).is_some_and(|request| self.is_on_disk(&request))
    }

    /// The part that is being made, unless it leaves the player at once.
    fn pending_part(&self) -> Option<&Request> {
        self.making.as_ref().filter(|making| !making.is_outdated).map(|making| &making.request)
    }

    pub(super) fn pending(&self) -> impl Iterator<Item = &Request> {
        self.loads.iter().map(|load| &load.request).chain(self.pending_part())
    }

    /// A level that can never play gives way to the nearest one that can.
    pub(super) fn playable(&mut self, level: usize) -> usize {
        let Some(playable) = self.level_with_playlist(level).filter(|_| self.is_rejected(level)) else {
            return level;
        };
        let [picked, plays] = [level, playable].map(|level| self.levels[level].key);
        self.log(format!("manual level={picked} plays level={plays}"));
        playable
    }

    /// The level itself, else the nearest lower one, else the nearest higher one.
    pub(super) fn level_with_playlist(&self, level: usize) -> Option<usize> {
        let mut nearest = (0..=level).rev().chain(level + 1..self.levels.len());
        nearest.find(|&level| self.segments(level).is_some())
    }

    pub(super) fn highest_stored_level(&self, top: usize, end: f64) -> Option<usize> {
        (0..=top).rev().find(|&level| self.errors[level] == 0 && self.is_next_on_disk(level, end))
    }

    /// Instead of a level that keeps failing: one on disk, else the nearest lower one, else the nearest higher one.
    pub(super) fn avoiding_errors(&self, level: usize, end: f64) -> usize {
        if self.errors[level] == 0 {
            return level;
        }
        let mut nearest = (0..level).rev().chain(level + 1..self.levels.len());
        self.highest_stored_level(self.top(), end)
            .or_else(|| nearest.find(|&level| self.errors[level] == 0 && self.segments(level).is_some()))
            .unwrap_or(level)
    }

    pub(super) fn start_and_schedule(&mut self) {
        self.start();
        self.schedule();
    }

    /// Waits until each playlist is read or known to be missing: an opening on disk is found through its playlist, and
    /// one that comes late must not lose the start. The playlist of the level that should play first may be fetched, but
    /// a fetch can hang, so that wait has an end.
    fn start(&mut self) {
        if !self.report.is_start_requested || self.report.times.started.is_some() {
            return;
        }
        if self.sources.iter().any(|source| matches!(source.segments, Segments::Waiting)) {
            return;
        }
        if matches!(self.sources[self.preload].segments, Segments::Missing) && !self.is_playlist_wait_over {
            if self.playlist_wait.is_none() && self.durations.iter().any(Option::is_some) {
                self.playlist_wait = Some(self.start_timer(super::PLAYLIST_WAIT));
            }
            return;
        }
        self.playlist_wait = None;
        self.report.times.started = Some(self.answer.now);
    }

    /// Judged again for each segment until the first part is there, so a seek before that counts.
    fn first_level(&mut self, position: f64) -> usize {
        let measured = self.measured().and_then(|estimator| {
            let limits = Limits::exact(estimator.estimate(), self.top(), MAX_STARVATION);
            self.conditions(0.0).best_level(limits).filter(|&level| self.levels[level].key > MEASURED_START)
        });
        let is_on_disk = |level| self.is_next_on_disk(level, position);
        let level = start_level(self.top(), measured.unwrap_or(self.preload), is_on_disk);
        if self.start_level != Some(level) {
            let reason = if is_on_disk(level) {
                "cached opening"
            } else if measured.is_some() {
                "estimate"
            } else {
                "preload"
            };
            self.start_level = Some(level);
            self.log(format!("start level={} reason={reason} position={position:?}", self.levels[level].key));
        }
        level
    }

    /// How long the buffer lasts once the running loads have arrived.
    fn starvation_after_loads(&self, end: f64) -> f64 {
        let mut running = self.loads.iter().filter(|load| !load.is_loaded).peekable();
        if running.peek().is_none() && self.making.is_none() {
            return self.starvation();
        }
        let owed: i64 = running.map(Load::owed).sum();
        let seconds = owed as f64 * 8.0 / self.estimator().estimate();
        (end - self.position - seconds).max(0.0) / self.playback_rate()
    }

    fn can_load_more(&self) -> bool {
        let loading: Vec<_> = self.loads.iter().filter(|load| load.ready.is_none()).collect();
        let is_first = self.last_level.is_none() || self.measured().is_none();
        loading.len() < MAX_LOADS
            && !(is_first && self.pending().next().is_some())
            && loading.last().is_none_or(|load| load.is_loaded || load.owed() <= PIPELINE_BYTES)
    }

    pub(super) fn schedule(&mut self) {
        while self.schedule_one() {}
    }

    /// Starts one load or makes one part. Another load may follow at once.
    fn schedule_one(&mut self) -> bool {
        if self.report.times.started.is_none() || self.retry.is_some() || !self.can_load_more() {
            return false;
        }
        let position = self.position;
        let mut planned = self.buffer.clone();
        for request in self.pending_part().into_iter().chain(self.loads.iter().map(|load| &load.request)) {
            planned.insert(Part { key: request.key, start: request.start, end: request.end });
        }
        let planned_end = planned.end_from(position);
        let end = planned_end.unwrap_or(position);
        let last = planned_end.and_then(|end| planned.part_at(position.max(end - 0.001))).map(|part| part.key);
        let is_last =
            |key: Key| self.segments(key.level).is_some_and(|playlist| key.index + 1 == playlist.segments.len());
        if end - position >= MAX_BUFFER_AHEAD || last.is_some_and(is_last) {
            return false;
        }

        let Some(request) = self.next_level(end).and_then(|level| self.next_segment(level, end)) else {
            return false;
        };
        if request.start > end + MAX_HOLE {
            let ahead = |run: std::ops::Range<f64>| (run.end.min(request.start) - run.start.max(position)).max(0.0);
            if self.buffer.runs().map(ahead).sum::<f64>() >= MAX_BUFFER_AHEAD {
                return false;
            }
        }
        if self.is_on_disk(&request) {
            if self.making.is_none() && self.loads.iter().all(|load| load.ready.is_none()) {
                self.make(request, Origin::Disk);
            }
            return false;
        }
        if self.disk(request.key.level).holds(&request.data) {
            self.start_init_load(request);
        } else {
            self.start_load(request);
        }
        true
    }

    fn next_level(&mut self, end: f64) -> Option<usize> {
        if let Some(manual) = self.manual {
            let level = self.playable(manual);
            self.manual = Some(level);
            return Some(level);
        }
        if self.last_level.is_none() {
            let first = self.first_level(end);
            let level = self.avoiding_errors(first, end);
            return Some(self.level_with_playlist(level).unwrap_or(level));
        }
        if let Some(forced) = self.forced.take() {
            return Some(self.avoiding_errors(forced, end));
        }
        let mut conditions = self.conditions(self.starvation_after_loads(end));
        // Whether a level goes up or stays is judged from the one chosen last. Judged from the older one on screen, an
        // estimate between the two limits would change the quality with every segment.
        let chosen = self.loads.last().map(|load| load.request.key).or(self.pending_part().map(|request| request.key));
        conditions.last_level = chosen.map(|key| key.level).or(self.last_level);
        let measured = self.measured();
        let target = conditions.target_level(measured.as_ref(), self.preload);
        let playable = self.level_with_playlist(target)?;
        let (wanted, is_stored) = prefer_disk(playable, self.top(), |level| self.is_next_on_disk(level, end));
        let level = self.avoiding_errors(wanted, end);
        if self.logged_level != Some(level) {
            self.logged_level = Some(level);
            let [level, target] = [level, target].map(|level| self.levels[level].key);
            let estimate = measured.map_or("none".into(), |known| (known.estimate() as i64).to_string());
            self.log(format!(
                "level {level} target={target} fromDisk={is_stored} estimate={estimate} bufferEnd={end:?}"
            ));
        }
        Some(level)
    }

    /// When the clock may start after an opening or a seek into the middle of a part. Only the rest of that part is
    /// ahead then, so a clock that starts at once would stop again before the next part lands. Nothing if it need not
    /// wait.
    pub(super) fn not_before(&self) -> Option<f64> {
        let estimate = self.measured()?.estimate();
        let part = self.buffer.part_at(self.position)?;
        let end = self.buffer.end_from(self.position)?;
        if estimate <= 0.0 || self.position - part.start <= START_OF_PART || end > part.end + 0.001 {
            return None;
        }
        let now = self.answer.now;
        let next = end + MAX_HOLE;
        let running = self.loads.iter().find(|load| load.request.start <= next && load.request.end > next);
        let landing = match running {
            Some(load) if load.is_loaded => now,
            Some(load) => {
                let first_byte = if load.has_bytes() { 0.0 } else { FIRST_BYTE };
                now + first_byte + load.owed() as f64 * 8.0 / estimate
            }
            None => {
                let request = self.next_segment(part.key.level, end).filter(|request| request.start <= next)?;
                now + FIRST_BYTE + (request.data.end - request.data.start) as f64 * 8.0 / estimate
            }
        };
        let not_before = landing - (end - self.position - PLAYER_BUFFER);
        (not_before > now).then_some(not_before)
    }
}
