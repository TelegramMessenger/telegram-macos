use super::{Order, Player};
use crate::{
    Key, Part, Timing,
    abr::{FIRST_BYTE, Progress},
    disk::{Disk, count},
    part_range, store,
};
use std::ops::Range;

/// The seconds of played video that stay in the player.
pub(super) const KEPT_BEHIND: f64 = 30.0;
/// After a fetch ended, its bytes are on disk within this time, or they never come.
pub(super) const LATE_BYTES: f64 = 1.0;
/// The last one counts for every later failure.
const RETRY_DELAYS: [f64; 4] = [1.0, 2.0, 4.0, 8.0];
/// After so many failures in a row a level is avoided for a while, each time for twice as long.
const MAX_FAILURES: u32 = 6;
const COOLDOWN: f64 = 30.0;
const MAX_COOLDOWN: f64 = 300.0;
const ABANDON_STEP: f64 = 0.1;
/// A load that ends within this many seconds is not worth a cancel.
const NEARLY_LOADED: f64 = 0.15;

/// A segment and the header of its level, which together make one part. The bytes between the two never belong to it:
/// with a `sidx` among them FFmpeg takes the length of the whole video for the length of the part.
#[derive(Clone, Debug, PartialEq)]
pub(super) struct Request {
    pub key: Key,
    pub init: Range<i64>,
    pub data: Range<i64>,
    pub start: f64,
    pub end: f64,
    pub duration: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Origin {
    Disk,
    Network,
}

#[derive(Debug)]
pub(super) struct Making {
    pub request: Request,
    pub origin: Origin,
    /// The user picked another quality meanwhile.
    pub is_outdated: bool,
}

#[derive(Clone, Copy, Debug)]
enum Purpose {
    Segment(Key),
    Init,
}

/// Bytes on their way to the disk.
#[derive(Debug)]
pub(super) struct Fetch {
    pub level: usize,
    pub range: Range<i64>,
    purpose: Purpose,
    /// What was not on disk when the fetch began.
    missing: Vec<Range<i64>>,
    /// False if the fetch joined another one of the app, whose bytes were on their way already.
    is_measure: bool,
    arrived: i64,
    pub check: Option<u64>,
}

#[derive(Debug)]
pub(super) struct Load {
    pub request: Request,
    /// The segment, or everything from the start of the file when that brings the header too.
    range: Range<i64>,
    origin: Origin,
    fetch: Option<u64>,
    started: f64,
    /// The bytes that the network had to bring, and those that it brought.
    expected: i64,
    arrived: i64,
    link: Option<store::Load>,
    pub is_loaded: bool,
    /// Parts are made in this order.
    pub ready: Option<u64>,
    /// Since when its speed is judged, and the bytes that it had then. A load behind another one waits for the network
    /// until then, which says nothing about its own speed.
    judged: Option<(f64, i64)>,
    is_behind: bool,
}

impl Load {
    pub fn owed(&self) -> i64 {
        (self.expected - self.arrived).max(0)
    }

    pub fn has_bytes(&self) -> bool {
        self.arrived > 0
    }

    fn brings_init(&self) -> bool {
        self.range.start <= self.request.init.start && self.request.init.end <= self.range.end
    }
}

impl Player {
    pub(super) fn load(&self, key: Key) -> Option<&Load> {
        self.loads.iter().find(|load| load.request.key == key)
    }

    fn load_mut(&mut self, key: Key) -> Option<&mut Load> {
        self.loads.iter_mut().find(|load| load.request.key == key)
    }

    fn take_load(&mut self, key: Key) -> Option<Load> {
        let place = self.loads.iter().position(|load| load.request.key == key)?;
        Some(self.loads.remove(place))
    }

    pub(super) fn disk(&self, level: usize) -> &Disk {
        &self.sources[level].disk
    }

    pub(super) fn has_init(&self, request: &Request) -> bool {
        let level = request.key.level;
        self.sources[level].has_init || self.disk(level).holds(&request.init)
    }

    pub(super) fn is_on_disk(&self, request: &Request) -> bool {
        self.has_init(request) && self.disk(request.key.level).holds(&request.data)
    }

    pub(super) fn is_nearly_loaded(&self, load: &Load) -> bool {
        load.has_bytes() && load.owed() as f64 * 8.0 / self.estimator().estimate() <= NEARLY_LOADED
    }

    pub(super) fn on_disk(&mut self, level: usize, ranges: &[Range<i64>]) {
        let was_known = self.sources.iter().all(|source| source.disk.is_known());
        self.sources[level].disk.set(ranges.to_vec());

        let of_level = self.fetches.iter().filter(|(_, fetch)| fetch.level == level);
        for id in of_level.map(|(&id, _)| id).collect::<Vec<_>>() {
            let Some(fetch) = self.fetches.get_mut(&id) else { continue };
            let disk = &self.sources[level].disk;
            let expected = count(&fetch.missing);
            let left: i64 = fetch.missing.iter().map(|range| disk.missing_bytes(range)).sum();
            let arrived = expected - left;
            if left == 0 {
                let (purpose, is_measure) = (fetch.purpose, fetch.is_measure);
                self.end_fetch(id);
                match purpose {
                    Purpose::Segment(key) => self.loaded(key, expected, is_measure),
                    Purpose::Init => self.init_loaded(level, expected),
                }
            } else if arrived > fetch.arrived {
                fetch.arrived = arrived;
                if let Purpose::Segment(key) = fetch.purpose
                    && let Some(load) = self.load_mut(key)
                {
                    load.arrived = arrived;
                    self.schedule();
                }
            }
        }

        if !was_known && self.sources.iter().all(|source| source.disk.is_known()) {
            self.log(format!("disk state known ms={}", self.report.since_open(self.answer.now)));
            self.report.is_start_requested = true;
            self.start_and_schedule();
        }
    }

    fn fetch(&mut self, level: usize, range: Range<i64>, purpose: Purpose) -> u64 {
        let is_alone = !self.fetches.values().any(|fetch| fetch.level == level);
        let id = self.answer.next_id();
        let fetch = Fetch {
            level,
            range: range.clone(),
            purpose,
            missing: self.disk(level).missing(&range),
            is_measure: !(self.sources[level].is_loading && is_alone),
            arrived: 0,
            check: None,
        };
        self.fetches.insert(id, fetch);
        self.order(Order::Fetch { id, level, range });
        id
    }

    fn end_fetch(&mut self, id: u64) -> Option<Fetch> {
        let fetch = self.fetches.remove(&id)?;
        self.order(Order::Cancel { id });
        Some(fetch)
    }

    pub(super) fn fetch_failed(&mut self, id: u64) {
        if let Some(level) = self.sources.iter().position(|source| source.playlist_fetch == Some(id)) {
            self.playlist_failed(level, id);
            return;
        }
        match self.end_fetch(id) {
            Some(Fetch { purpose: Purpose::Segment(key), .. }) => self.load_failed(key),
            Some(Fetch { purpose: Purpose::Init, level, .. }) => self.init_failed(level),
            None => {}
        }
    }

    pub(super) fn start_load(&mut self, request: Request) {
        let (key, init) = (request.key, request.init.clone());
        let has_init = self.has_init(&request);
        let takes_init = key.index == 0 && init.start == 0 && init.end <= request.data.start && !has_init;
        let range = if takes_init { 0..request.data.end } else { request.data.clone() };
        let now = self.answer.now;
        let load = Load {
            range: range.clone(),
            origin: Origin::Network,
            fetch: None,
            started: now,
            expected: self.disk(key.level).missing_bytes(&range),
            arrived: 0,
            link: Some(self.store().begin(self.network, now)),
            is_loaded: false,
            ready: None,
            judged: None,
            is_behind: self.loads.iter().any(|load| !load.is_loaded),
            request,
        };
        self.loads.push(load);
        self.report.times.first_load.get_or_insert(now);
        let id = self.fetch(key.level, range, Purpose::Segment(key));
        if let Some(load) = self.load_mut(key) {
            load.fetch = Some(id);
        }
        self.watch(false);
        if !has_init && !self.is_init_coming(key.level) {
            self.start_init(key.level, init);
        }
    }

    /// The segment is on disk and only the header of its level is not.
    pub(super) fn start_init_load(&mut self, request: Request) {
        let key = request.key;
        self.loads.push(Load {
            range: request.data.clone(),
            origin: Origin::Disk,
            fetch: None,
            started: self.answer.now,
            expected: 0,
            arrived: 0,
            link: None,
            is_loaded: true,
            ready: None,
            judged: None,
            is_behind: false,
            request,
        });
        self.proceed(key);
    }

    /// Whether a running load brings the header of the level, so that the others wait for it.
    fn is_init_coming(&self, level: usize) -> bool {
        self.loads.iter().any(|load| load.request.key.level == level && !load.is_loaded && load.brings_init())
    }

    fn start_init(&mut self, level: usize, range: Range<i64>) {
        if self.sources[level].init_fetch.is_none() {
            self.sources[level].init_fetch = Some(self.fetch(level, range, Purpose::Init));
        }
    }

    /// Loads that waited for a header go on, or fetch it themselves.
    fn wake(&mut self, level: usize) {
        let waits = |load: &&Load| load.request.key.level == level && load.is_loaded && load.ready.is_none();
        for key in self.loads.iter().filter(waits).map(|load| load.request.key).collect::<Vec<_>>() {
            self.proceed(key);
        }
    }

    fn init_loaded(&mut self, level: usize, bytes: i64) {
        self.sources[level].init_fetch = None;
        self.report.network_bytes += bytes;
        self.sources[level].has_init = true;
        self.wake(level);
        self.schedule();
    }

    /// The segments that wait for the header fail with it.
    fn init_failed(&mut self, level: usize) {
        self.sources[level].init_fetch = None;
        self.log(format!("init load failed level={}", self.levels[level].key));
        let waits = |load: &&Load| load.request.key.level == level && load.ready.is_none() && !load.brings_init();
        let waiting: Vec<_> = self.loads.iter().filter(waits).map(|load| load.request.key).collect();
        for &key in &waiting {
            self.cancel_load(key);
        }
        if let Some(&key) = waiting.first() {
            self.failed(key);
        }
    }

    fn loaded(&mut self, key: Key, bytes: i64, is_measure: bool) {
        let Some(load) = self.load_mut(key) else { return };
        (load.is_loaded, load.fetch, load.arrived) = (true, None, bytes);
        let (brings_init, link) = (load.brings_init(), load.link.take());
        self.watch(false);
        let now = self.answer.now;
        self.report.network_bytes += bytes;
        self.report.times.first_load_done.get_or_insert(now);
        self.sources[key.level].has_init |= brings_init;
        if let Some(link) = link {
            if is_measure {
                let duration = self.store().end(link, now) * 1000.0;
                let estimator = self.store().sample(self.network, duration, bytes, self.default_estimate, now);
                let estimate = estimator.estimate() as i64;
                self.log(format!("sample bytes={bytes} ms={duration:?} estimate={estimate}"));
            } else {
                self.store().cancel(link, now);
            }
        }
        self.proceed(key);
        if brings_init {
            self.wake(key.level);
        }
        self.schedule();
    }

    fn load_failed(&mut self, key: Key) {
        let Some(mut load) = self.take_load(key) else { return };
        self.watch(false);
        self.release_link(&mut load);
        if load.brings_init() {
            self.wake(key.level);
        }
        self.failed(key);
    }

    /// A load is ready once the segment and the header are on disk.
    fn proceed(&mut self, key: Key) {
        let Some(load) = self.load(key) else { return };
        if !self.has_init(&load.request) {
            let init = load.request.init.clone();
            if !self.is_init_coming(key.level) {
                self.start_init(key.level, init);
            }
            return;
        }
        if load.ready.is_none() {
            self.last_ready += 1;
            let ready = Some(self.last_ready);
            if let Some(load) = self.load_mut(key) {
                load.ready = ready;
            }
        }
        self.make_next();
    }

    /// Parts are made one at a time.
    fn make_next(&mut self) {
        if self.making.is_some() {
            return;
        }
        let next = self.loads.iter().filter(|load| load.ready.is_some()).min_by_key(|load| load.ready);
        if let Some(load) = next.map(|load| load.request.key).and_then(|key| self.take_load(key)) {
            self.make(load.request, load.origin);
        }
    }

    pub(super) fn make(&mut self, request: Request, origin: Origin) {
        self.report.times.first_part.get_or_insert(self.answer.now);
        self.order(Order::Make { key: request.key, init: request.init.clone(), data: request.data.clone() });
        self.making = Some(Making { request, origin, is_outdated: false });
    }

    pub(super) fn made(&mut self, key: Key, timing: Option<Timing>) {
        let Some(making) = self.making.take_if(|making| making.request.key == key) else { return };
        let times = timing.and_then(|timing| part_range(timing.audio, timing.video));
        let Some((start, end)) = times.filter(|(start, end)| start.is_finite() && end.is_finite()) else {
            // The bytes may be gone from the disk, the header too.
            self.sources[key.level].has_init = false;
            self.order(Order::Remove { keys: vec![key] });
            self.order(Order::Look { level: key.level });
            self.log(format!("append failed level={} index={}", self.levels[key.level].key, key.index));
            self.failed(key);
            return self.make_next();
        };
        self.report.times.first_part_done.get_or_insert(self.answer.now);
        if making.origin == Origin::Disk {
            self.report.disk_bytes += making.request.data.end - making.request.data.start;
        }
        self.buffer.insert(Part { key, start, end });
        self.last_level = Some(key.level);
        self.last_duration = Some(making.request.duration);
        self.segment_failures.remove(&key);
        (self.sources[key.level].failures, self.sources[key.level].trips) = (0, 0);
        if self.report.first_segment.is_none() {
            self.report.first_segment = Some((key.level, making.origin));
            let origin = making.origin.name();
            let quality = self.levels[key.level].key;
            self.log(format!("first segment level={quality} index={} source={origin}", key.index));
        }
        if making.is_outdated {
            self.drop_ahead();
        }
        self.playhead_moved();
        self.watch(false);
        self.make_next();
        self.schedule();
        // Only now, because the time to start at depends on the load that was just chosen.
        if !making.is_outdated {
            self.show();
        }
    }

    fn release_link(&self, load: &mut Load) {
        if let Some(link) = load.link.take() {
            self.store().cancel(link, self.answer.now);
        }
    }

    pub(super) fn release_links(&mut self) {
        let now = self.answer.now;
        for link in self.loads.iter_mut().filter_map(|load| load.link.take()).collect::<Vec<_>>() {
            self.store().cancel(link, now);
        }
    }

    fn detach(&mut self, load: &mut Load) {
        if let Some(id) = load.fetch.take() {
            self.end_fetch(id);
        }
        self.release_link(load);
    }

    pub(super) fn cancel_load(&mut self, key: Key) {
        let Some(mut load) = self.take_load(key) else { return };
        self.detach(&mut load);
        if !load.is_loaded && load.brings_init() {
            self.wake(key.level);
        }
        self.watch(false);
    }

    pub(super) fn cancel_loads(&mut self) {
        for mut load in std::mem::take(&mut self.loads) {
            self.detach(&mut load);
        }
        self.watch(false);
    }

    fn failed(&mut self, key: Key) {
        let count = self.segment_failures.entry(key).or_default();
        *count += 1;
        let count = *count;
        let quality = self.levels[key.level].key;
        let source = &mut self.sources[key.level];
        source.failures += 1;
        if source.failures >= MAX_FAILURES && self.errors[key.level] == 0 {
            let failures = source.failures;
            source.trips += 1;
            let cooldown = (COOLDOWN * 2.0_f64.powi(source.trips - 1)).min(MAX_COOLDOWN);
            self.errors[key.level] = failures;
            self.log(format!("level {quality} errored after {failures} failures, tried again in {cooldown:?} s"));
            self.sources[key.level].cooldown = Some(self.start_timer(cooldown));
            self.schedule();
            return;
        }
        let delay = RETRY_DELAYS[RETRY_DELAYS.len().min(count as usize) - 1];
        self.log(format!("failure level={quality} index={} count={count} retry in {delay:?} s", key.index));
        self.retry = Some(self.start_timer(delay));
    }

    /// One more failure avoids the level again, for longer. A load that arrives forgets both.
    pub(super) fn cooled_down(&mut self, level: usize) {
        self.sources[level].cooldown = None;
        if self.is_rejected(level) {
            return;
        }
        self.errors[level] = 0;
        self.sources[level].failures = MAX_FAILURES - 1;
        self.log(format!("level {} tried again", self.levels[level].key));
        self.schedule();
    }

    /// Watches the oldest running load, in Auto only and not before the first part: it may have to give way to a lower
    /// level.
    pub(super) fn watch(&mut self, is_changed: bool) {
        let oldest = self.loads.iter().find(|load| !load.is_loaded).map(|load| load.request.key);
        let is_checked = self.is_playing && self.rate != 0.0 && self.is_online;
        if !is_changed && oldest.is_some() && oldest == self.watched && self.abandon_check.is_some() == is_checked {
            return;
        }
        (self.watched, self.abandon_check) = (None, None);
        let Some(key) = oldest.filter(|key| key.level > 0) else { return };
        if self.manual.is_some() || self.last_level.is_none() {
            return;
        }
        self.watched = Some(key);
        let now = self.answer.now;
        if let Some(load) = self.load_mut(key) {
            let judged = if load.is_behind { (now, load.arrived) } else { (load.started, 0) };
            load.judged.get_or_insert(judged);
        }
        if is_checked {
            self.wait_to_check(key);
        }
    }

    fn wait_to_check(&mut self, key: Key) {
        let Some(load) = self.load(key) else { return };
        let (start, now) = (load.judged.map_or(load.started, |(start, _)| start), self.answer.now);
        let patience = FIRST_BYTE.max(load.request.duration / (self.rate.abs() * 2.0));
        let delay = if now - start <= patience {
            ABANDON_STEP.max(start + ((patience / ABANDON_STEP).floor() + 1.0) * ABANDON_STEP - now)
        } else {
            ABANDON_STEP
        };
        self.abandon_check = Some(self.answer.wait(delay));
    }

    pub(super) fn check_abandon(&mut self) {
        let Some((key, load)) = self.watched.and_then(|key| Some((key, self.load(key)?))) else { return };
        if self.manual.is_some() {
            return self.wait_to_check(key);
        }
        let (start, before) = load.judged.unwrap_or((load.started, 0));
        let (arrived, expected) = (load.arrived, load.expected);
        let progress = Progress {
            level: key.level,
            duration: load.request.duration,
            expected_bytes: expected - before,
            loaded_bytes: arrived - before,
            elapsed_ms: (self.answer.now - start) * 1000.0,
            playback_rate: self.rate,
        };
        let Some(abandon) = self.conditions(self.starvation()).abandon(&progress, &self.estimator()) else {
            return self.wait_to_check(key);
        };
        self.report.abandons += 1;
        // The load behind it was chosen with the estimate that just proved wrong.
        self.cancel_loads();
        if progress.loaded_bytes > 0 || abandon.reset.is_some() {
            self.store().replace(self.network, abandon.estimator, self.answer.now);
        }
        let end = self.buffer.end_from(self.position).unwrap_or(self.position);
        let stored = self.highest_stored_level(key.level - 1, end);
        let level = stored.unwrap_or_else(|| {
            self.avoiding_errors(self.level_with_playlist(abandon.level).unwrap_or(abandon.level), end)
        });
        self.forced = Some(level);
        let [from, to] = [key.level, level].map(|level| self.levels[level].key);
        let (is_stored, estimate) = (stored.is_some(), self.estimator().estimate() as i64);
        self.log(format!(
            "abandon level={from} index={} loaded={arrived}/{expected} to level={to} fromDisk={is_stored} estimate={estimate}",
            key.index
        ));
        self.schedule();
    }
}

impl Origin {
    pub(super) fn name(self) -> &'static str {
        match self {
            Self::Disk => "disk",
            Self::Network => "network",
        }
    }
}
