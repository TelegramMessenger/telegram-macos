use std::{ops::Range, sync::Arc};
use telegram_hls_playback::{
    Key, Level, MAX_HOLE, Part, Playlist, Timing, Track,
    player::{Event, Links, Order, Player, Quality},
};

pub const INIT: Range<i64> = 0..1000;
/// The bytes between the header and the first segment that no part may have.
const GAP: i64 = 100;

/// The key and the bandwidth of each level.
pub const LEVELS: [(i64, i64); 4] = [(360, 290_000), (480, 600_000), (720, 1_200_000), (1080, 1_650_000)];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    Running,
    Loaded,
    Failed,
    Cancelled,
}

#[derive(Clone, Debug)]
pub struct Load {
    pub id: u64,
    pub level: usize,
    /// Nothing for the header of a level.
    pub index: Option<usize>,
    pub range: Range<i64>,
    pub start: f64,
    pub end: f64,
    pub outcome: Outcome,
    /// What the network has to bring, in parts.
    missing: Vec<Range<i64>>,
    pub bytes: i64,
    is_alone: bool,
}

enum Happening {
    Timer(u64),
    /// The link is done with a part of a load.
    Landed(usize, Range<i64>),
    Failed(usize),
    Made(Key, Option<Timing>),
}

type Choice = Box<dyn FnMut(usize, &Range<i64>) -> bool>;

/// A clock, a disk for each level and one link, which brings one part of one load after another. It fails the test when
/// the player loads bytes twice or loads what it shows already, makes a part out of bytes that are not there, or
/// measures the link with more time than the link was busy.
pub struct Stage {
    pub player: Player,
    pub links: Links,
    pub now: f64,
    pub position: f64,
    pub playlists: Vec<(Playlist, String)>,
    pub disk: Vec<Vec<Range<i64>>>,
    /// Bits in a second, by level and time.
    pub speed: Box<dyn Fn(usize, f64) -> f64>,
    pub part: i64,
    pub latency: f64,
    pub fails: Choice,
    pub is_silent: Choice,
    pub making: f64,
    pub unmade: usize,
    /// How much earlier a part ends than its playlist says.
    pub shortfall: f64,
    /// Whether each segment that the network brings measures it.
    pub is_measuring: bool,

    pub loads: Vec<Load>,
    pub made: Vec<Key>,
    pub removed: Vec<Key>,
    pub parts: Vec<Part>,
    pub duration: Option<f64>,
    pub not_before: Option<f64>,
    pub is_in_hurry: bool,
    pub log: Vec<(f64, String)>,
    pub timers: usize,
    /// The playlists that the player asks for.
    pub asked: Vec<(u64, usize)>,

    happenings: Vec<(f64, usize, Happening)>,
    happened: usize,
    is_link_taken: bool,
    brought: Vec<Vec<Range<i64>>>,
    busy: f64,
    measured: f64,
}

pub fn playlist(file: usize, bandwidth: i64, durations: &[f64]) -> (Playlist, String) {
    let mut text = format!(
        "#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXT-X-MAP:URI=\"mtproto:{file}\",BYTERANGE=\"{}@{}\"\n",
        INIT.end, INIT.start
    );
    let mut offset = INIT.end + GAP;
    for duration in durations {
        let size = (bandwidth as f64 * duration / 8.0) as i64;
        text += &format!("#EXTINF:{duration:?},\n#EXT-X-BYTERANGE:{size}@{offset}\nmtproto:{file}\n");
        offset += size;
    }
    (Playlist::parse(text.as_bytes()).unwrap(), text + "#EXT-X-ENDLIST\n")
}

fn even(seconds: f64, segment: f64) -> Vec<f64> {
    let count = (seconds / segment).ceil() as usize;
    (0..count).map(|index| segment.min(seconds - index as f64 * segment)).collect()
}

fn missing(disk: &[Range<i64>], range: &Range<i64>) -> Vec<Range<i64>> {
    let mut missing = vec![range.clone()];
    for known in disk {
        missing = missing
            .into_iter()
            .flat_map(|range| [range.start..range.end.min(known.start), range.start.max(known.end)..range.end])
            .filter(|range| !range.is_empty())
            .collect();
    }
    missing
}

/// In order and without overlaps, as the app tells it.
fn joined(ranges: &[Range<i64>]) -> Vec<Range<i64>> {
    let mut ranges = ranges.to_vec();
    ranges.sort_by_key(|range| range.start);
    ranges.dedup_by(|next, range| {
        let is_joined = next.start <= range.end;
        if is_joined {
            range.end = range.end.max(next.end);
        }
        is_joined
    });
    ranges
}

impl Stage {
    pub fn new() -> Self {
        Self::lasting(120.0)
    }

    pub fn lasting(seconds: f64) -> Self {
        Self::of(&LEVELS, 2, [5.0; 4].map(|segment| even(seconds, segment)).to_vec(), Links::default())
    }

    pub fn sharing(links: &Links) -> Self {
        Self::of(&LEVELS, 2, vec![even(120.0, 5.0); 4], links.clone())
    }

    /// A player after another one measured the network.
    pub fn after(speed: f64) -> Self {
        let stage = Self::new();
        stage.measure(speed);
        stage
    }

    pub fn measure(&self, speed: f64) {
        let mut store = self.links.lock().unwrap();
        let class = store.class("unknown");
        store.sample(class, 4000.0, (speed * 4.0 / 8.0) as i64, speed, -20.0);
    }

    pub fn of(levels: &[(i64, i64)], preload: usize, durations: Vec<Vec<f64>>, links: Links) -> Self {
        let quality = |(file, &(key, bandwidth)): (usize, &(i64, i64))| Quality {
            level: Level { key, height: key, bandwidth },
            file: file as i64,
            size: i64::MAX,
        };
        let qualities = levels.iter().enumerate().map(quality).collect();
        let playlists = levels.iter().zip(&durations).enumerate();
        Self {
            player: Player::new(7, qualities, levels[preload].0, links.clone(), 0.0),
            links,
            now: 0.0,
            position: 0.0,
            playlists: playlists.map(|(file, (level, durations))| playlist(file, level.1, durations)).collect(),
            disk: vec![Vec::new(); levels.len()],
            speed: Box::new(|_, _| 10_000_000.0),
            part: 16_384,
            latency: 0.05,
            fails: Box::new(|_, _| false),
            is_silent: Box::new(|_, _| false),
            making: 0.0,
            unmade: 0,
            shortfall: 0.0,
            is_measuring: true,
            loads: Vec::new(),
            made: Vec::new(),
            removed: Vec::new(),
            parts: Vec::new(),
            duration: None,
            not_before: None,
            is_in_hurry: false,
            log: Vec::new(),
            timers: 0,
            asked: Vec::new(),
            happenings: Vec::new(),
            happened: 0,
            is_link_taken: false,
            brought: vec![Vec::new(); levels.len()],
            busy: 0.0,
            measured: 0.0,
        }
    }

    pub fn set_speed(&mut self, speed: f64) {
        self.speed = Box::new(move |_, _| speed);
    }

    /// One level comes slower than the others.
    pub fn slow_down(&mut self, slow: &'static [usize]) {
        self.speed = Box::new(|level, _| if slow.contains(&level) { 300_000.0 } else { 20_000_000.0 });
    }

    /// The first seconds of a level are on disk, with its header.
    pub fn store(&mut self, level: usize, seconds: f64) {
        let segments = &self.playlists[level].0.segments;
        let end = segments.iter().rfind(|segment| segment.start < seconds).unwrap().bytes.end;
        self.disk[level].push(0..end);
    }

    pub fn store_segment(&mut self, level: usize, index: usize) {
        let bytes = self.bytes(level, index);
        self.disk[level].extend([INIT, bytes]);
    }

    pub fn bytes(&self, level: usize, index: usize) -> Range<i64> {
        self.playlists[level].0.segments[index].bytes.clone()
    }

    pub fn open(&mut self) {
        self.open_without(&[]);
    }

    /// The playlists of these levels are not on disk.
    pub fn open_without(&mut self, missing: &[usize]) {
        for level in 0..self.playlists.len() {
            if missing.contains(&level) {
                self.tell(Event::Playlist { level, text: None });
            } else {
                self.give_playlist(level);
            }
        }
        self.look();
    }

    pub fn give_playlist(&mut self, level: usize) {
        let text = self.playlists[level].1.clone();
        self.tell(Event::Playlist { level, text: Some(text.as_bytes()) });
    }

    /// The bytes leave the disk.
    pub fn forget(&mut self, level: usize, bytes: &Range<i64>) {
        for ranges in [&mut self.disk[level], &mut self.brought[level]] {
            *ranges = ranges.iter().flat_map(|range| missing(std::slice::from_ref(bytes), range)).collect();
        }
        self.look();
    }

    /// Says what is on disk.
    pub fn look(&mut self) {
        for level in 0..self.disk.len() {
            let ranges = joined(&self.disk[level]);
            self.tell(Event::OnDisk { level, ranges: &ranges });
        }
    }

    pub fn tell(&mut self, event: Event) {
        self.do_step(event);
        self.run(0.0);
    }

    fn do_step(&mut self, event: Event) {
        for order in self.player.step(event, self.now) {
            self.follow(order);
        }
    }

    pub fn seek(&mut self, position: f64) {
        self.position = position;
        self.tell(Event::Seek { position });
    }

    pub fn pick(&mut self, level: impl Into<Option<usize>>) {
        self.tell(Event::Pick(level.into()));
    }

    pub fn playhead(&mut self, position: f64, is_playing: bool) {
        self.position = position;
        self.tell(Event::Playhead { position, is_playing, rate: 1.0 });
    }

    pub fn play_to(&mut self, end: f64) {
        while self.position < end - 1e-9 {
            let step = (end - self.position).min(0.1);
            self.run(step);
            self.playhead(self.position + step, true);
        }
    }

    /// Everything that is due within this many seconds, in order.
    pub fn run(&mut self, seconds: f64) {
        let end = self.now + seconds;
        loop {
            let due = self.happenings.iter().enumerate().filter(|(_, (time, _, _))| *time <= end + 1e-12);
            let next = due.min_by(|(_, a), (_, b)| a.0.total_cmp(&b.0).then(a.1.cmp(&b.1)));
            let Some((place, _)) = next else { break };
            let (time, _, happening) = self.happenings.swap_remove(place);
            self.pass(time.max(self.now));
            self.happen(happening);
        }
        self.pass(end);
    }

    fn pass(&mut self, now: f64) {
        if self.loads.iter().any(|load| load.outcome == Outcome::Running) {
            self.busy += now - self.now;
        }
        self.now = now;
    }

    fn later(&mut self, delay: f64, happening: Happening) {
        self.happened += 1;
        self.happenings.push((self.now + delay, self.happened, happening));
    }

    fn happen(&mut self, happening: Happening) {
        match happening {
            Happening::Timer(id) => self.do_step(Event::Timer { id }),
            Happening::Made(key, timing) => self.do_step(Event::Made { key, timing }),
            Happening::Failed(load) if self.loads[load].outcome == Outcome::Running => {
                self.end(load, Outcome::Failed);
                self.do_step(Event::FetchFailed { id: self.loads[load].id });
            }
            Happening::Failed(_) => {}
            Happening::Landed(load, bytes) => {
                self.is_link_taken = false;
                if self.loads[load].outcome == Outcome::Running {
                    self.land(load, bytes);
                }
                self.serve();
            }
        }
    }

    fn land(&mut self, place: usize, bytes: Range<i64>) {
        let load = &mut self.loads[place];
        let level = load.level;
        load.bytes += bytes.end - bytes.start;
        let is_last = load.missing.is_empty();
        assert_eq!(missing(&self.brought[level], &bytes), std::slice::from_ref(&bytes), "level {level} came twice");
        self.brought[level].push(bytes.clone());
        self.disk[level].push(bytes);
        if is_last {
            self.end(place, Outcome::Loaded);
        }
        let (ranges, lines) = (joined(&self.disk[level]), self.log.len());
        self.do_step(Event::OnDisk { level, ranges: &ranges });
        let load = &self.loads[place];
        let samples = self.log[lines..].iter().filter_map(|(_, line)| line.strip_prefix("sample bytes="));
        let samples: Vec<_> = samples.filter_map(|line| line.split_once(" ms=")).collect();
        assert_eq!(samples.len(), usize::from(is_last && load.index.is_some() && self.is_measuring));
        for (bytes, rest) in samples {
            let seconds = rest.split(' ').next().unwrap().parse::<f64>().unwrap() / 1000.0;
            assert_eq!(bytes, load.bytes.to_string());
            self.measured += seconds;
            assert!(self.measured <= self.busy + 1e-6, "{} s measured in {} s", self.measured, self.busy);
            let is_link_shared = Arc::strong_count(&self.links) > 2;
            assert!(
                is_link_shared || !load.is_alone || (seconds - (load.end - load.start)).abs() < 1e-6,
                "{seconds} {load:?}"
            );
        }
    }

    fn end(&mut self, load: usize, outcome: Outcome) {
        (self.loads[load].outcome, self.loads[load].end) = (outcome, self.now);
    }

    /// Gives the link to a header, else to the oldest load that still waits for bytes.
    fn serve(&mut self) {
        let is_waiting = |load: &Load| load.outcome == Outcome::Running && !load.missing.is_empty();
        let is_header = |load: &Load| is_waiting(load) && load.index.is_none();
        let place = self.loads.iter().position(is_header).or_else(|| self.loads.iter().position(is_waiting));
        let Some(place) = place.filter(|_| !self.is_link_taken) else { return };
        let load = &mut self.loads[place];
        let range = &mut load.missing[0];
        let bytes = range.start..range.end.min(range.start.saturating_add(self.part));
        range.start = bytes.end;
        if range.is_empty() {
            load.missing.remove(0);
        }
        self.is_link_taken = true;
        let wait = (load.start + self.latency - self.now).max(0.0);
        let seconds = (bytes.end - bytes.start) as f64 * 8.0 / (self.speed)(load.level, self.now);
        self.later(wait + seconds, Happening::Landed(place, bytes));
    }

    fn follow(&mut self, order: Order) {
        match order {
            Order::Fetch { id, level, range } => self.fetch(id, level, range),
            Order::Cancel { id } => {
                let is_it = |load: &Load| load.id == id && load.outcome == Outcome::Running;
                if let Some(load) = self.loads.iter().position(is_it) {
                    self.end(load, Outcome::Cancelled);
                    self.serve();
                }
            }
            Order::Timer { id, delay } => {
                self.timers += 1;
                self.later(delay, Happening::Timer(id));
            }
            Order::Make { key, init, data } => self.make(key, init, data),
            Order::Remove { keys } => self.removed.extend(keys),
            Order::Show { parts, duration, not_before } => {
                (self.parts, self.duration, self.not_before) = (parts, duration, not_before);
            }
            Order::Look { level } => {
                let ranges = joined(&self.disk[level]);
                self.do_step(Event::OnDisk { level, ranges: &ranges });
            }
            Order::Hurry(is_in_hurry) => self.is_in_hurry = is_in_hurry,
            Order::Log { text, .. } => self.log.push((self.now, text)),
            Order::FetchPlaylist { id, level } => self.asked.push((id, level)),
        }
    }

    fn fetch(&mut self, id: u64, level: usize, range: Range<i64>) {
        let segments = &self.playlists[level].0.segments;
        let segment = segments.iter().position(|segment| segment.bytes.end == range.end);
        let missing = missing(&self.disk[level], &range);
        assert!(!missing.is_empty(), "level {level} {range:?} is on disk");
        if let Some(segment) = segment.map(|index| &segments[index]) {
            let is_shown =
                self.shown().iter().any(|run| run.start <= segment.start + 0.01 && run.end >= segment.end() - 0.01);
            assert!(!is_shown, "level {level} {range:?} is in the player");
        }
        let is_running = |load: &Load| load.outcome == Outcome::Running;
        let is_alone = !self.loads.iter().any(is_running);
        self.loads.iter_mut().filter(|load| is_running(load)).for_each(|load| load.is_alone = false);
        self.loads.push(Load {
            id,
            level,
            index: segment,
            range: range.clone(),
            start: self.now,
            end: f64::INFINITY,
            outcome: Outcome::Running,
            missing,
            bytes: 0,
            is_alone,
        });
        let place = self.loads.len() - 1;
        if (self.is_silent)(level, &range) {
            self.loads[place].missing.clear();
        } else if (self.fails)(level, &range) {
            self.loads[place].missing.clear();
            self.later(self.latency, Happening::Failed(place));
        } else {
            self.serve();
        }
    }

    fn make(&mut self, key: Key, init: Range<i64>, data: Range<i64>) {
        for range in [&init, &data] {
            assert_eq!(missing(&self.disk[key.level], range), [], "{key:?} is not on disk");
        }
        assert_eq!((init, &data), (INIT, &self.bytes(key.level, key.index)));
        self.made.push(key);
        let segment = &self.playlists[key.level].0.segments[key.index];
        let track = Track { start: segment.start, duration: segment.duration - self.shortfall };
        let timing = Timing { audio: None, video: Some(track), codec: None };
        let is_made = self.unmade == 0;
        self.unmade = self.unmade.saturating_sub(1);
        self.later(self.making, Happening::Made(key, is_made.then_some(timing)));
    }

    /// What plays without a stop.
    pub fn shown(&self) -> Vec<Range<f64>> {
        let mut runs: Vec<Range<f64>> = Vec::new();
        for part in &self.parts {
            match runs.last_mut().filter(|run| part.start - run.end < MAX_HOLE) {
                Some(run) => run.end = run.end.max(part.end),
                None => runs.push(part.start..part.end),
            }
        }
        runs
    }

    /// The segments on the network so far, as levels and places.
    pub fn loaded(&self) -> Vec<(usize, usize)> {
        self.loads.iter().filter_map(|load| Some((load.level, load.index?))).collect()
    }

    pub fn headers(&self, level: usize) -> Vec<&Load> {
        self.loads.iter().filter(|load| load.level == level && load.index.is_none()).collect()
    }

    pub fn with(&self, outcome: Outcome) -> Vec<&Load> {
        self.loads.iter().filter(|load| load.outcome == outcome).collect()
    }

    pub fn load(&self, level: usize, index: usize) -> &Load {
        self.loads.iter().rfind(|load| (load.level, load.index) == (level, Some(index))).expect("no such load")
    }

    pub fn made(&self) -> Vec<(usize, usize)> {
        self.made.iter().map(|key| (key.level, key.index)).collect()
    }

    pub fn in_player(&self) -> Vec<(usize, usize)> {
        self.parts.iter().map(|part| (part.key.level, part.key.index)).collect()
    }

    pub fn logged_at(&self, text: &str) -> Vec<f64> {
        self.log.iter().filter(|(_, line)| line.contains(text)).map(|(time, _)| *time).collect()
    }

    pub fn has_logged(&self, text: &str) -> bool {
        !self.logged_at(text).is_empty()
    }

    pub fn estimate(&self) -> Option<f64> {
        self.estimate_on("unknown")
    }

    pub fn estimate_on(&self, network: &str) -> Option<f64> {
        let mut store = self.links.lock().unwrap();
        let class = store.class(network);
        store.estimator(class).map(|estimator| estimator.estimate())
    }
}

/// Fails a load of this segment so many times.
pub fn fail(times: usize, level: usize, bytes: Range<i64>) -> Choice {
    let mut left = times;
    Box::new(move |loaded, range| {
        let is_it = loaded == level && bytes.start <= range.start && range.end <= bytes.end && left > 0;
        left -= usize::from(is_it);
        is_it
    })
}
