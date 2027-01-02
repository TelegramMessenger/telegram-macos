// Ported with the Swift from hls.js v1.7.3 (src/controller/stream-controller.ts,
// src/controller/base-stream-controller.ts, src/controller/fragment-tracker.ts, src/controller/error-controller.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

mod choice;
mod loading;
mod report;

use crate::{
    Buffer, Estimator, Key, Level, NetworkClass, Playlist, PlaylistError, Store, Timing,
    abr::{Conditions, FIRST_BYTE},
    disk::Disk,
};
use loading::{Fetch, Load, Making};
use report::Report;
use std::{
    collections::{BTreeMap, HashMap},
    ops::Range,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

/// Once the playlist of another level is there, how long the start waits for the one that should play first.
const PLAYLIST_WAIT: f64 = 5.0;
const PLAYLIST_RETRY: f64 = 2.0;
const MAX_PLAYLIST_RETRY: f64 = 30.0;

/// The speed of the networks, one for every player of the app.
pub type Links = Arc<Mutex<Store>>;

/// A quality as the message describes it.
#[derive(Clone, Copy, Debug)]
pub struct Quality {
    pub level: Level,
    /// The file that its playlist has to name.
    pub file: i64,
    pub size: i64,
}

impl Quality {
    /// A file of a video. Without a known length its speed is a guess.
    pub fn new(key: i64, height: i64, file: i64, size: i64, seconds: Option<f64>) -> Self {
        let bandwidth = seconds
            .filter(|&seconds| seconds > 0.0)
            .map_or(1_000_000, |seconds| ((size as f64 / seconds) as i64).saturating_mul(8));
        Self { level: Level { key, height, bandwidth }, file, size }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Event<'a> {
    /// The bytes of a level that are on disk, as pairs of a start and an end.
    OnDisk {
        level: usize,
        ranges: &'a [Range<i64>],
    },
    /// Whether anybody in the app loads the file of a level.
    Loading {
        level: usize,
        is_loading: bool,
    },
    /// The playlist of a level, or nothing while it is not on disk.
    Playlist {
        level: usize,
        text: Option<&'a [u8]>,
    },
    /// A fetch ended. That says nothing about its bytes, because the app turns an error of a part into an end.
    Fetched {
        id: u64,
    },
    FetchFailed {
        id: u64,
    },
    /// A timer that an order asked for.
    Timer {
        id: u64,
    },
    /// The times of a part that an order asked for, or nothing if there is no such part.
    Made {
        key: Key,
        timing: Option<Timing>,
    },
    /// The kind of the network, and what the other downloads of the account measured on it.
    Network {
        name: &'a str,
        speed: Option<f64>,
    },
    Online(bool),
    /// The quality that the user picked. Nothing is Auto.
    Pick(Option<usize>),
    Playhead {
        position: f64,
        is_playing: bool,
        rate: f64,
    },
    Seek {
        position: f64,
    },
    /// What the player shows.
    Status {
        is_buffering: bool,
        is_play_requested: bool,
    },
    FirstFrame,
    /// The user asked for a seek, for play or for a pause. The player follows later.
    WillSeek,
    Play,
    Pause,
    Close,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Order {
    /// Brings bytes of a level to the disk.
    Fetch {
        id: u64,
        level: usize,
        range: Range<i64>,
    },
    FetchPlaylist {
        id: u64,
        level: usize,
    },
    /// Ends a fetch of either kind.
    Cancel {
        id: u64,
    },
    Timer {
        id: u64,
        delay: f64,
    },
    /// Makes a part for the player out of the header of a level and a segment.
    Make {
        key: Key,
        init: Range<i64>,
        data: Range<i64>,
    },
    Remove {
        keys: Vec<Key>,
    },
    /// What the player has now. It starts to play at `not_before` at the earliest.
    Show {
        parts: Vec<crate::Part>,
        duration: Option<f64>,
        not_before: Option<f64>,
    },
    /// Asks again for the bytes of a level on disk.
    Look {
        level: usize,
    },
    /// Puts the video before the other downloads of the app.
    Hurry(bool),
    Log {
        topic: Topic,
        text: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Topic {
    Steps,
    Start,
    Session,
}

/// What the current step gives back.
#[derive(Debug, Default)]
struct Answer {
    now: f64,
    last_id: u64,
    orders: Vec<Order>,
}

impl Answer {
    fn next_id(&mut self) -> u64 {
        self.last_id += 1;
        self.last_id
    }

    fn wait(&mut self, delay: f64) -> u64 {
        let id = self.next_id();
        self.orders.push(Order::Timer { id, delay });
        id
    }
}

/// A timer that runs only while the network is there.
#[derive(Clone, Copy, Debug)]
struct Timer {
    left: f64,
    /// The running timer and when it is due.
    due: Option<(u64, f64)>,
}

impl Timer {
    fn is(timer: Option<Self>, id: u64) -> bool {
        timer.and_then(|timer| timer.due).is_some_and(|(running, _)| running == id)
    }

    fn set_running(&mut self, is_running: bool, answer: &mut Answer) {
        match self.due {
            None if is_running => self.due = Some((answer.wait(self.left), answer.now + self.left)),
            Some((_, due)) if !is_running => *self = Self { left: (due - answer.now).max(0.0), due: None },
            _ => {}
        }
    }
}

#[derive(Debug, Default)]
enum Segments {
    /// Nobody said yet whether the playlist is on disk.
    #[default]
    Waiting,
    /// It has to be fetched, so the start does not wait for it.
    Missing,
    Known(Playlist),
    /// It does not fit its file. The level never plays.
    Rejected,
}

#[derive(Debug)]
struct Source {
    file: i64,
    size: i64,
    segments: Segments,
    playlist_fetch: Option<u64>,
    playlist_retry: Option<u64>,
    playlist_failures: u32,
    disk: Disk,
    is_loading: bool,
    /// A load brought the header. This is trusted more than `disk`, which may be late.
    has_init: bool,
    init_fetch: Option<u64>,
    /// Failures in a row.
    failures: u32,
    /// How often the level was avoided since it last loaded.
    trips: i32,
    cooldown: Option<Timer>,
}

/// One playing video. It decides which segment of which quality the player gets next and where that comes from: the
/// disk first, the network otherwise.
///
/// The app tells it what happened and does what it answers, in order. It never waits for a load that receives nothing,
/// and it never gives up for good: a failed segment is tried again, and so is a level that failed often.
#[derive(Debug)]
pub struct Player {
    levels: Vec<Level>,
    sources: Vec<Source>,
    /// The mean length of the segments of each level whose playlist is known.
    durations: Vec<Option<f64>>,
    /// Not zero while a level is avoided.
    errors: Vec<u32>,
    preload: usize,
    manual: Option<usize>,
    links: Links,
    network: NetworkClass,
    default_estimate: f64,

    position: f64,
    is_playing: bool,
    rate: f64,
    is_online: bool,
    playlist_wait: Option<Timer>,
    is_playlist_wait_over: bool,
    is_closed: bool,

    buffer: Buffer,
    on_screen: Option<Key>,
    last_level: Option<usize>,
    last_duration: Option<f64>,
    start_level: Option<usize>,
    logged_level: Option<usize>,
    /// The level of the next segment after a load was given up.
    forced: Option<usize>,

    fetches: BTreeMap<u64, Fetch>,
    /// The oldest first.
    loads: Vec<Load>,
    last_ready: u64,
    making: Option<Making>,
    segment_failures: HashMap<Key, u32>,
    retry: Option<Timer>,
    watched: Option<Key>,
    abandon_check: Option<u64>,

    report: Report,
    answer: Answer,
}

impl Player {
    /// `start` is the key of the quality that the chat loads ahead. `name` is the file in the log.
    pub fn new(name: i64, mut qualities: Vec<Quality>, start: i64, links: Links, now: f64) -> Self {
        qualities.sort_by_key(|quality| (quality.level.height, quality.level.bandwidth));
        let levels: Vec<_> = qualities.iter().map(|quality| quality.level).collect();
        let top_bandwidth = levels.last().map_or(0.0, |level| level.bandwidth as f64);
        let network = lock(&links).class("unknown");
        let source = |quality: &Quality| Source {
            file: quality.file,
            size: quality.size,
            segments: Segments::Waiting,
            playlist_fetch: None,
            playlist_retry: None,
            playlist_failures: 0,
            disk: Disk::default(),
            is_loading: false,
            has_init: false,
            init_fetch: None,
            failures: 0,
            trips: 0,
            cooldown: None,
        };
        Self {
            sources: qualities.iter().map(source).collect(),
            durations: vec![None; levels.len()],
            errors: vec![0; levels.len()],
            preload: levels.iter().position(|level| level.key == start).unwrap_or(0),
            levels,
            manual: None,
            links,
            network,
            default_estimate: top_bandwidth.clamp(500_000.0, 5_000_000.0),
            position: 0.0,
            is_playing: false,
            rate: 1.0,
            is_online: true,
            playlist_wait: None,
            is_playlist_wait_over: false,
            is_closed: false,
            buffer: Buffer::default(),
            on_screen: None,
            last_level: None,
            last_duration: None,
            start_level: None,
            logged_level: None,
            forced: None,
            fetches: BTreeMap::new(),
            loads: Vec::new(),
            last_ready: 0,
            making: None,
            segment_failures: HashMap::new(),
            retry: None,
            watched: None,
            abandon_check: None,
            report: Report::new(name, now),
            answer: Answer::default(),
        }
    }

    pub fn levels(&self) -> &[Level] {
        &self.levels
    }

    /// The quality on screen, or the one that will be there first.
    pub fn shown_level(&self) -> usize {
        self.buffer.part_at(self.position).map(|part| part.key.level).or(self.start_level).unwrap_or(self.preload)
    }

    /// The qualities to offer: without those that can never play, unless that leaves none.
    pub fn offered_levels(&self) -> Vec<usize> {
        let all = 0..self.levels.len();
        let playable: Vec<_> = all.clone().filter(|&level| !self.is_rejected(level)).collect();
        if playable.is_empty() { all.collect() } else { playable }
    }

    pub fn step(&mut self, event: Event, now: f64) -> Vec<Order> {
        let is_known = match event {
            Event::OnDisk { level, .. } | Event::Loading { level, .. } | Event::Playlist { level, .. } => {
                level < self.levels.len()
            }
            _ => true,
        };
        if self.is_closed || !is_known {
            return Vec::new();
        }
        self.answer.now = now;
        match event {
            Event::OnDisk { level, ranges } => self.on_disk(level, ranges),
            Event::Loading { level, is_loading } => self.sources[level].is_loading = is_loading,
            Event::Playlist { level, text } => self.playlist(level, text),
            Event::Fetched { id } => {
                if let Some(fetch) = self.fetches.get_mut(&id) {
                    fetch.check = Some(self.answer.wait(loading::LATE_BYTES));
                }
            }
            Event::FetchFailed { id } => self.fetch_failed(id),
            Event::Timer { id } => self.timer(id),
            Event::Made { key, timing } => self.made(key, timing),
            Event::Network { name, speed } => self.network(name, speed),
            Event::Online(is_online) => self.online(is_online),
            Event::Pick(level) => self.pick(level),
            Event::Playhead { position, is_playing, rate } => self.playhead(position, is_playing, rate),
            Event::Seek { position } => self.seek(position),
            Event::Status { is_buffering, is_play_requested } => self.status(is_buffering, is_play_requested),
            Event::FirstFrame => self.first_frame(),
            Event::WillSeek => self.report.stats.seek(now),
            Event::Play => self.report.play(now),
            Event::Pause => self.report.is_play_requested = false,
            Event::Close => self.close(),
        }
        if !self.is_closed {
            self.hurry();
        }
        std::mem::take(&mut self.answer.orders)
    }

    fn store(&self) -> MutexGuard<'_, Store> {
        lock(&self.links)
    }

    /// What was measured on this kind of network, or what giving up a load put in its place.
    fn measured(&self) -> Option<Estimator> {
        self.store().estimator(self.network).copied()
    }

    fn estimator(&self) -> Estimator {
        self.measured().unwrap_or_else(|| Estimator::new(self.default_estimate))
    }

    fn order(&mut self, order: Order) {
        self.answer.orders.push(order);
    }

    fn log(&mut self, text: String) {
        self.order(Order::Log { topic: Topic::Steps, text });
    }

    fn segments(&self, level: usize) -> Option<&Playlist> {
        match &self.sources[level].segments {
            Segments::Known(playlist) => Some(playlist),
            _ => None,
        }
    }

    fn is_rejected(&self, level: usize) -> bool {
        matches!(self.sources[level].segments, Segments::Rejected)
    }

    fn top(&self) -> usize {
        self.levels.len() - 1
    }

    fn playback_rate(&self) -> f64 {
        if self.rate == 0.0 { 1.0 } else { self.rate.abs() }
    }

    fn conditions(&self, starvation: f64) -> Conditions<'_> {
        Conditions {
            levels: &self.levels,
            durations: &self.durations,
            errors: &self.errors,
            bottom: 0,
            top: self.top(),
            last_level: self.last_level,
            last_duration: self.last_duration,
            starvation,
            first_byte: FIRST_BYTE,
            playlist_seconds: 0.0,
        }
    }

    fn starvation(&self) -> f64 {
        self.buffer.length_from(self.position) / self.playback_rate()
    }

    fn start_timer(&mut self, delay: f64) -> Timer {
        let mut timer = Timer { left: delay, due: None };
        timer.set_running(self.is_online, &mut self.answer);
        timer
    }

    fn timer(&mut self, id: u64) {
        if Timer::is(self.retry, id) {
            self.retry = None;
            self.schedule();
        } else if Timer::is(self.playlist_wait, id) {
            self.playlist_wait = None;
            self.is_playlist_wait_over = true;
            self.log(format!("start without the preload playlist level={}", self.levels[self.preload].key));
            self.start_and_schedule();
        } else if self.abandon_check == Some(id) {
            self.abandon_check = None;
            self.check_abandon();
        } else if let Some(level) = self.sources.iter().position(|source| Timer::is(source.cooldown, id)) {
            self.cooled_down(level);
        } else if let Some(level) = self.sources.iter().position(|source| source.playlist_retry == Some(id)) {
            self.sources[level].playlist_retry = None;
            self.fetch_playlist(level);
        } else if let Some((&id, fetch)) = self.fetches.iter().find(|(_, fetch)| fetch.check == Some(id))
            && !self.sources[fetch.level].disk.holds(&fetch.range)
        {
            self.fetch_failed(id);
        }
    }

    fn playlist(&mut self, level: usize, text: Option<&[u8]>) {
        let source = &mut self.sources[level];
        if matches!(source.segments, Segments::Known(_) | Segments::Rejected) {
            return;
        }
        let Some(text) = text else {
            if matches!(source.segments, Segments::Waiting) {
                source.segments = Segments::Missing;
                self.start_and_schedule();
            }
            self.fetch_playlist(level);
            return;
        };
        if let Some(id) = source.playlist_fetch.take() {
            self.answer.orders.push(Order::Cancel { id });
        }
        let key = self.levels[level].key;
        let problem = match Playlist::of_file(text, source.file, source.size) {
            Err(PlaylistError::AnotherFile(uri)) => format!("playlist names another file level={key} uri={uri}"),
            Err(PlaylistError::PastEndOfFile) => format!("playlist ranges exceed the file level={key}"),
            Err(error) => format!("playlist rejected level={key} error={error:?}"),
            Ok(playlist) => {
                self.durations[level] = Some(playlist.mean_duration());
                source.segments = Segments::Known(playlist);
                let text = format!("playlist level={key} ms={}", self.report.since_open(self.answer.now));
                self.log(text);
                return self.start_and_schedule();
            }
        };
        source.segments = Segments::Rejected;
        self.errors[level] = self.errors[level].max(1);
        self.log(problem);
        self.start_and_schedule();
    }

    fn fetch_playlist(&mut self, level: usize) {
        let source = &mut self.sources[level];
        let is_wanted = matches!(source.segments, Segments::Waiting | Segments::Missing);
        if is_wanted && source.playlist_fetch.is_none() && source.playlist_retry.is_none() {
            let id = self.answer.next_id();
            source.playlist_fetch = Some(id);
            self.order(Order::FetchPlaylist { id, level });
        }
    }

    fn playlist_failed(&mut self, level: usize, id: u64) {
        let source = &mut self.sources[level];
        source.playlist_fetch = None;
        source.playlist_failures += 1;
        let delay = (PLAYLIST_RETRY * f64::from(source.playlist_failures)).min(MAX_PLAYLIST_RETRY);
        self.order(Order::Cancel { id });
        self.log(format!("playlist fetch failed level={}, fetching again in {delay} s", self.levels[level].key));
        self.sources[level].playlist_retry = Some(self.answer.wait(delay));
    }

    fn network(&mut self, name: &str, speed: Option<f64>) {
        let network = {
            let mut store = lock(&self.links);
            let network = store.class(name);
            if let Some(speed) = speed {
                store.seed(network, speed);
            }
            network
        };
        if network == self.network {
            return;
        }
        // The loads began on the other network, so they measure neither.
        self.release_links();
        self.network = network;
        self.logged_level = None;
        self.log(format!("network class={name}"));
        self.schedule();
    }

    fn online(&mut self, is_online: bool) {
        if is_online == self.is_online {
            return;
        }
        self.is_online = is_online;
        let cooldowns = self.sources.iter_mut().filter_map(|source| source.cooldown.as_mut());
        for timer in self.retry.iter_mut().chain(&mut self.playlist_wait).chain(cooldowns) {
            timer.set_running(is_online, &mut self.answer);
        }
        self.watch(false);
    }

    /// A picked level ends the loads, drops what is ahead and goes on from the playhead. Auto changes nothing that
    /// already runs.
    fn pick(&mut self, level: Option<usize>) {
        let manual = level.filter(|&level| level < self.levels.len()).map(|level| self.playable(level));
        if manual == self.manual {
            return;
        }
        self.manual = manual;
        self.forced = None;
        if let Some(level) = manual {
            self.log(format!("manual level={}", self.levels[level].key));
            self.retry = None;
            if !self.is_all_ahead_at(level) {
                self.cancel_loads();
                if let Some(making) = &mut self.making {
                    making.is_outdated = true;
                }
                self.drop_ahead();
            }
        } else {
            self.log("manual level=auto".into());
            // The running loads began without the check that loads in Auto get.
            self.watch(false);
        }
        self.schedule();
    }

    fn playhead(&mut self, position: f64, is_playing: bool, rate: f64) {
        let is_changed = is_playing != self.is_playing || rate != self.rate;
        (self.position, self.is_playing, self.rate) = (position, is_playing, rate);
        self.playhead_moved();
        if is_changed {
            self.watch(true);
        }
        self.schedule();
        self.note_playhead();
    }

    fn seek(&mut self, position: f64) {
        self.position = position;
        self.retry = None;
        if let Some(level) = self.manual {
            let keys = self.buffer.remove(|part| part.end > position && part.key.level != level);
            if !keys.is_empty() {
                self.order(Order::Remove { keys });
                self.show();
            }
        }
        let run = self.buffer.run_at(position);
        for key in self.loads.iter().map(|load| load.request.key).collect::<Vec<_>>() {
            let Some(load) = self.load(key) else { continue };
            let (start, end) = (load.request.start - 0.001, load.request.end + 0.001);
            let is_joined = run.as_ref().is_some_and(|run| end >= run.start && start <= run.end + crate::MAX_HOLE);
            if !is_joined && (position > end || position < start && !self.is_nearly_loaded(load)) {
                let quality = self.levels[key.level].key;
                self.log(format!("seek to {position:?} cancels level={quality} index={}", key.index));
                self.cancel_load(key);
            }
        }
        self.playhead_moved();
        self.schedule();
    }

    fn close(&mut self) {
        self.log_session();
        self.release_links();
        self.is_closed = true;
    }

    fn is_all_ahead_at(&self, level: usize) -> bool {
        let is_here = |key: Key| key.level == level;
        self.buffer.parts().iter().all(|part| part.end <= self.position || is_here(part.key))
            && self.pending().all(|request| is_here(request.key))
    }

    fn drop_ahead(&mut self) {
        let keys = self.buffer.remove_ahead(self.position);
        if !keys.is_empty() {
            self.order(Order::Remove { keys });
        }
        self.on_screen = None;
        self.show();
    }

    /// Removes what was played long ago, when another part comes on screen.
    fn playhead_moved(&mut self) {
        let key = self.buffer.part_at(self.position).map(|part| part.key);
        if key == self.on_screen {
            return;
        }
        self.on_screen = key;
        let Some(duration) = key.and_then(|key| self.durations[key.level]) else { return };
        let keys = self.buffer.trim(self.position, duration, loading::KEPT_BEHIND);
        if !keys.is_empty() {
            self.order(Order::Remove { keys });
            self.show();
        }
    }

    fn show(&mut self) {
        let duration = self.sources.iter().filter_map(|source| match &source.segments {
            Segments::Known(playlist) => Some(playlist.duration),
            _ => None,
        });
        let duration = duration.reduce(f64::max);
        let parts = self.buffer.parts().to_vec();
        self.order(Order::Show { parts, duration, not_before: self.not_before() });
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        self.release_links();
    }
}

pub(crate) fn lock(links: &Links) -> MutexGuard<'_, Store> {
    links.lock().unwrap_or_else(PoisonError::into_inner)
}
