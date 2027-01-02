// Ported with the Swift from hls.js v1.7.3 (src/controller/latency-controller.ts, src/controller/stream-controller.ts,
// src/controller/abr-controller.ts), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

use crate::{
    BitrateKey, Entry, Event as ClockEvent, Format, LevelBitrates, Listener, PART_DURATION_MS, Quality, edge_ms,
    live_sync_position_ms, part_timestamp,
    quality::{AnswerTime, Choice, Room, choose},
    target_latency_ms,
};
use std::collections::{BTreeMap, VecDeque};

const SECONDS_BEHIND: f64 = 3.0;
const SECONDS_BEHIND_PER_STALL: f64 = 1.0;
const WINDOW_MS: i64 = 30_000;
const LISTENER_START_MS: i64 = 1000;
const LISTENER_RESUME_MS: i64 = 2000;
const STREAM_START_MS: i64 = 2000;
const STREAM_RESUME_MS: i64 = 2000;
const LOADS_AT_ONCE: usize = 2;
const AHEAD_MS: i64 = 30_000;
const PART_RETRY: f64 = 0.1;
const EDGE_RETRY: f64 = 1.0;
const WATCH: f64 = 0.1;
const FIRST_ESTIMATE: f64 = 500_000.0;
const SHORTEST_SAMPLE_MS: f64 = 50.0;
const REMEMBERED_MS: i64 = 10 * PART_DURATION_MS;
pub const EDGE: u64 = 1;
const EDGE_TIMER: u64 = 2;
const FETCH_TIMER: u64 = 3;
const CLOCK_TIMER: u64 = 4;
const WATCH_TIMER: u64 = 5;
const FIRST_PART: u64 = 6;
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Part {
    pub timestamp_ms: i64,
    pub level: BitrateKey,
    pub channel: i32,
}

impl Part {
    fn quality(&self) -> Option<Quality> {
        match self.level {
            BitrateKey::Audio => None,
            BitrateKey::Video(quality) | BitrateKey::Unified(quality) => Some(quality),
        }
    }

    fn with(self, quality: Quality) -> Self {
        let level = match self.level {
            BitrateKey::Video(_) => BitrateKey::Video(quality),
            BitrateKey::Audio | BitrateKey::Unified(_) => BitrateKey::Unified(quality),
        };
        Self { level, ..self }
    }
}
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Look {
    pub now: f64,
    pub network: u64,
    pub estimate: Option<f64>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Continue { quality: Option<Quality> },
    Start,
    Stop,
    Name { place: usize },
    Channel { name: usize, min: Quality, max: Quality },
    Channels,
    Rejoined,
    Playback { position_ms: i64, is_playing: bool },
    Edge { reported_ms: Option<i64> },
    Timer { id: u64 },
    Speaker { name: usize, channel: i32 },
    Loaded { id: u64, bytes: i64, charged: f64, audio_duration_ms: Option<i64> },
    NotReady { id: u64 },
    Resync { id: u64, server_time: f64 },
    Rejoin { id: u64 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Order {
    Rest,
    AskEdge,
    Load { id: u64, part: Part },
    Wait { id: u64, seconds: f64 },
    Cancel { id: u64 },
    Part { part: Part, name: Option<usize> },
    Deliver,
    Discard,
    Play { timestamp_ms: i64, host_time: f64, offset_ms: i64 },
    Seek { position_ms: i64 },
    Rejoin,
    Sample { duration_ms: f64, bytes: i64, first: f64 },
    Slow(Slow),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Slow {
    pub quality: Quality,
    pub min: Quality,
    pub max: Quality,
    pub last: Option<Quality>,
    pub elapsed_ms: f64,
    pub buffered: f64,
    pub answer: f64,
    pub rates: [f64; 3],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum State {
    Idle,
    Starting,
    Playing,
    Stalled,
    Stopped,
}

#[derive(Clone, Copy, Debug)]
struct Channel {
    name: usize,
    min: Quality,
    max: Quality,
}

const STREAM: Channel = Channel { name: usize::MAX, min: Quality::Medium, max: Quality::Full };

#[derive(Clone, Copy, Debug)]
struct Load {
    id: u64,
    part: Part,
    is_done: bool,
    is_flying: bool,
    is_waiting: bool,
    bytes: i64,
    issued: f64,
    while_idle: bool,
    network: u64,
    charged: f64,
}

#[derive(Clone, Debug)]
struct Segment {
    primary: Load,
    audio_duration_ms: Option<i64>,
    video: Vec<(usize, Load)>,
    channels: Vec<Channel>,
    has_mapping: bool,
    is_sampled: bool,
}

impl Segment {
    fn timestamp_ms(&self) -> i64 {
        self.primary.part.timestamp_ms
    }

    fn loads(&self) -> impl Iterator<Item = &Load> {
        [&self.primary].into_iter().chain(self.video.iter().map(|(_, load)| load))
    }

    fn is_complete(&self) -> bool {
        self.loads().all(|load| load.is_done)
    }

    fn video(&self, name: usize) -> Option<&Load> {
        self.video.iter().find(|video| video.0 == name).map(|video| &video.1)
    }
}

#[derive(Clone, Copy, Debug)]
struct Live {
    edge_ms: i64,
    position_ms: i64,
    part_ms: i64,
}

#[derive(Clone, Copy, Debug)]
enum Work {
    Fetch,
    Issue { id: u64 },
    Watch,
    WatchOn,
    Look { segment: u64 },
    Settle { segment: u64 },
    Deliver,
    Replace { segment: u64, name: usize, video: Option<(i32, Quality)> },
    Raise { channel: Channel },
    Refetch { part: Part, name: usize },
    Check { id: u64 },
}

pub struct Player {
    format: Format,
    state: State,
    stalls: i64,
    look: Look,
    orders: VecDeque<Order>,
    works: Vec<Work>,
    slow: Option<u64>,
    last_id: u64,

    names: Vec<usize>,
    channels: Vec<Channel>,
    next_channels: Vec<Channel>,
    speakers: BTreeMap<usize, i32>,
    mapping: Option<(i64, BTreeMap<usize, i32>)>,
    chosen: BTreeMap<usize, Quality>,

    edge: Option<(i64, f64)>,
    is_asking_edge: bool,
    is_waiting_edge: bool,
    is_rejoining: bool,
    is_resyncing: bool,

    next_ms: Option<i64>,
    loaded_end_ms: Option<i64>,
    loading: Vec<Segment>,
    refetches: Vec<(usize, Load)>,
    finished: BTreeMap<i64, f64>,
    levels: LevelBitrates,
    answer: AnswerTime,
    fetch_at: Option<f64>,
    is_clock_set: bool,
    is_watching: bool,

    clock: Listener,
    delivered: BTreeMap<i64, Vec<(usize, Part)>>,

    position_ms: Option<i64>,
    anchor: Option<Live>,
    is_holding: bool,
    held: Vec<Part>,
    given: Vec<Part>,
}

fn end_of(timestamp_ms: i64) -> i64 {
    timestamp_ms.saturating_add(PART_DURATION_MS)
}

impl Player {
    pub fn new(format: Format) -> Self {
        Self {
            format,
            state: State::Idle,
            stalls: 0,
            look: Look::default(),
            orders: VecDeque::new(),
            works: Vec::new(),
            slow: None,
            last_id: FIRST_PART - 1,
            names: Vec::new(),
            channels: Vec::new(),
            next_channels: Vec::new(),
            speakers: BTreeMap::new(),
            mapping: None,
            chosen: BTreeMap::new(),
            edge: None,
            is_asking_edge: false,
            is_waiting_edge: false,
            is_rejoining: false,
            is_resyncing: false,
            next_ms: None,
            loaded_end_ms: None,
            loading: Vec::new(),
            refetches: Vec::new(),
            finished: BTreeMap::new(),
            levels: LevelBitrates::new(),
            answer: AnswerTime::default(),
            fetch_at: None,
            is_clock_set: false,
            is_watching: false,
            clock: Listener::new(LISTENER_START_MS, LISTENER_RESUME_MS),
            delivered: BTreeMap::new(),
            position_ms: None,
            anchor: None,
            is_holding: false,
            held: Vec::new(),
            given: Vec::new(),
        }
    }
    pub fn step(&mut self, event: Event, look: Look) -> Order {
        self.look = look;
        self.take(event);
        loop {
            if let Some(order) = self.orders.pop_front() {
                return order;
            }
            let Some(work) = self.works.pop() else { return Order::Rest };
            self.work(work);
        }
    }

    fn take(&mut self, event: Event) {
        match event {
            Event::Continue { quality } => {
                if let Some(id) = self.slow.take()
                    && let Some(quality) = quality
                {
                    self.give_up(id, quality);
                }
            }
            Event::Start => {
                if self.state == State::Idle {
                    self.state = State::Starting;
                    self.ask_edge();
                }
            }
            Event::Stop => self.stop(),
            Event::Name { place } => self.names.insert(place.min(self.names.len()), self.names.len()),
            Event::Channel { name, min, max } => self.next_channels.push(Channel { name, min, max }),
            Event::Channels => self.set_channels(),
            Event::Rejoined => self.rejoined(),
            Event::Playback { position_ms, is_playing } => self.playback(position_ms, is_playing),
            Event::Edge { reported_ms } => self.edge(reported_ms),
            Event::Timer { id } => self.timer(id),
            Event::Speaker { name, channel } => {
                self.speakers.insert(name, channel);
            }
            Event::Loaded { id, bytes, charged, audio_duration_ms } => {
                self.loaded(id, bytes, charged, audio_duration_ms);
            }
            Event::NotReady { id } => {
                if let Some(load) = self.answered(id) {
                    load.is_waiting = true;
                    self.orders.push_back(Order::Wait { id, seconds: PART_RETRY });
                }
            }
            Event::Resync { id, server_time } => {
                if self.answered(id).is_some() && !self.forget_refetch(id) {
                    self.drop_loading();
                    self.resync(server_time);
                }
            }
            Event::Rejoin { id } => {
                if self.answered(id).is_some() && !self.forget_refetch(id) {
                    self.drop_loading();
                    self.is_rejoining = true;
                    self.orders.push_back(Order::Rejoin);
                }
            }
        }
    }

    fn work(&mut self, work: Work) {
        match work {
            Work::Fetch => self.fetch(),
            Work::Issue { id } => self.issue(id),
            Work::Watch => self.watch(),
            Work::WatchOn => {
                if self.is_anything_flying() {
                    self.watch();
                }
            }
            Work::Look { segment } => self.look_at(segment),
            Work::Settle { segment } => self.settle(segment),
            Work::Deliver => self.deliver(),
            Work::Replace { segment, name, video } => {
                if let Some(index) = self.loading.iter().position(|loading| loading.primary.id == segment) {
                    self.replace(index, name, video);
                }
            }
            Work::Raise { channel } => self.raise(channel),
            Work::Refetch { part, name } => self.refetch(part, name),
            Work::Check { id } => self.check(id),
        }
    }

    fn is_active(&self) -> bool {
        matches!(self.state, State::Starting | State::Playing | State::Stalled)
    }

    fn stop(&mut self) {
        if self.state == State::Stopped {
            return;
        }
        self.state = State::Stopped;
        self.works.clear();
        for (id, is_set) in [
            (EDGE, self.is_asking_edge),
            (EDGE_TIMER, self.is_waiting_edge),
            (FETCH_TIMER, self.fetch_at.is_some()),
            (CLOCK_TIMER, self.is_clock_set),
            (WATCH_TIMER, self.is_watching),
        ] {
            if is_set {
                self.orders.push_back(Order::Cancel { id });
            }
        }
        self.drop_loading();
        self.drop_refetches(|_| true);
        let mut parts: Vec<Part> = self.given.drain(..).chain(self.held.drain(..)).collect();
        for timestamp_ms in self.clock.remove_all() {
            if let Some(video) = self.delivered.remove(&timestamp_ms) {
                parts.push(Part { timestamp_ms, level: BitrateKey::Audio, channel: 0 });
                parts.extend(video.into_iter().map(|(_, part)| part));
            }
        }
        self.discard(parts);
    }

    fn discard(&mut self, parts: Vec<Part>) {
        if !parts.is_empty() {
            self.orders.extend(parts.into_iter().map(|part| Order::Part { part, name: None }));
            self.orders.push_back(Order::Discard);
        }
    }

    fn set_channels(&mut self) {
        let old = std::mem::replace(&mut self.channels, std::mem::take(&mut self.next_channels));
        if !self.is_active() {
            return;
        }
        for Channel { name, .. } in &old {
            if self.channels.iter().any(|channel| channel.name == *name) {
                continue;
            }
            for index in 0..self.loading.len() {
                self.replace(index, *name, None);
                self.loading[index].channels.retain(|channel| channel.name != *name);
            }
            self.drop_refetches(|(refetched, _)| refetched == name);
            self.chosen.remove(name);
        }
        self.works.push(Work::Deliver);
        for channel in self.channels.iter().rev() {
            if old.iter().find(|old| old.name == channel.name).is_some_and(|old| channel.max > old.max) {
                self.works.push(Work::Raise { channel: *channel });
            }
        }
    }

    fn rejoined(&mut self) {
        if !self.is_rejoining || self.state == State::Stopped {
            return;
        }
        self.is_rejoining = false;
        if let (Some(next), Some(edge)) = (self.next_ms, self.edge_now())
            && next < edge.saturating_sub(WINDOW_MS)
        {
            self.anchor_at(self.live(edge, Format::Listener));
        }
        self.works.push(Work::Fetch);
    }

    fn playback(&mut self, position_ms: i64, is_playing: bool) {
        if self.format != Format::Unified || !self.is_active() {
            return;
        }
        self.position_ms = Some(position_ms);
        self.given.retain(|part| end_of(part.timestamp_ms) > position_ms);
        if is_playing {
            self.is_holding = false;
            self.state = State::Playing;
            self.watch();
        } else if self.state == State::Playing {
            self.stalls += 1;
            self.is_holding = true;
            self.state = State::Stalled;
        }
        self.release();
        self.works.push(Work::Fetch);
    }

    fn timer(&mut self, id: u64) {
        match id {
            EDGE_TIMER => {
                if self.state != State::Stopped {
                    self.is_waiting_edge = false;
                    self.ask_edge();
                }
            }
            FETCH_TIMER => {
                self.fetch_at = None;
                self.works.push(Work::Fetch);
            }
            CLOCK_TIMER => {
                self.is_clock_set = false;
                self.play();
                self.works.push(Work::Fetch);
            }
            WATCH_TIMER => {
                self.is_watching = false;
                self.look_for_slow();
            }
            _ => self.works.push(Work::Issue { id }),
        }
    }

    fn ask_edge(&mut self) {
        self.is_asking_edge = true;
        self.orders.push_back(Order::AskEdge);
    }

    fn edge(&mut self, reported_ms: Option<i64>) {
        if self.state == State::Stopped {
            return;
        }
        self.is_asking_edge = false;
        let live = reported_ms.map(|reported_ms| self.live(reported_ms, self.format));
        if let Some(live) = live.filter(|live| live.position_ms > 0) {
            self.is_resyncing = false;
            self.anchor_at(live);
            self.works.push(Work::Fetch);
        } else {
            self.is_waiting_edge = true;
            self.orders.push_back(Order::Wait { id: EDGE_TIMER, seconds: EDGE_RETRY });
        }
    }
    fn edge_now(&self) -> Option<i64> {
        let (edge_ms, at) = self.edge?;
        Some(edge_ms.saturating_add(((self.look.now - at) * 1000.0 + 1e-3).floor() as i64))
    }

    fn live(&self, reported_ms: i64, format: Format) -> Live {
        let edge_ms = edge_ms(format, reported_ms);
        let latency_ms = target_latency_ms(SECONDS_BEHIND, self.stalls, SECONDS_BEHIND_PER_STALL);
        let position_ms = live_sync_position_ms(edge_ms, latency_ms, WINDOW_MS);
        Live { edge_ms, position_ms, part_ms: part_timestamp(position_ms) }
    }

    fn anchor_at(&mut self, live: Live) {
        self.edge = Some((live.edge_ms, self.look.now));
        if let Some(end_ms) = self.loaded_end_ms
            && live.part_ms <= end_ms
        {
            self.next_ms = Some(end_ms);
            return;
        }
        self.next_ms = Some(live.part_ms);
        match self.format {
            Format::Listener if self.loaded_end_ms.is_some() => {}
            Format::Listener => self.clock.first_offset_ms = live.position_ms - live.part_ms,
            Format::Unified => self.anchor = Some(live),
        }
    }

    fn resync(&mut self, server_time: f64) {
        match self.format {
            Format::Listener => {
                self.anchor_at(self.live((server_time * 1000.0).floor() as i64, Format::Listener));
                self.works.push(Work::Fetch);
            }
            Format::Unified => {
                self.is_resyncing = true;
                self.ask_edge();
            }
        }
    }

    fn buffered_ms(&self) -> i64 {
        if self.format == Format::Listener {
            return self.clock.buffered_ahead_ms(self.look.now);
        }
        let position_ms = self.anchor.map(|anchor| anchor.position_ms).or(self.position_ms);
        match (position_ms, self.loaded_end_ms) {
            (Some(position_ms), Some(end_ms)) if !self.held.is_empty() || !self.given.is_empty() => {
                end_ms.saturating_sub(position_ms).max(0)
            }
            _ => 0,
        }
    }

    fn buffered(&self) -> f64 {
        self.buffered_ms() as f64 / 1000.0
    }

    fn fetch(&mut self) {
        if !self.is_active() || self.is_rejoining || self.is_resyncing {
            return;
        }
        let (Some(next_ms), Some(edge_ms)) = (self.next_ms, self.edge_now()) else { return };
        if self.loading.iter().filter(|segment| !segment.is_complete()).count() >= LOADS_AT_ONCE
            || self.buffered_ms().saturating_add(self.loading.len() as i64 * PART_DURATION_MS) >= AHEAD_MS
        {
            return;
        }
        let end_ms = end_of(next_ms);
        if end_ms > edge_ms {
            self.fetch_after(end_ms.saturating_sub(edge_ms));
            return;
        }
        self.next_ms = Some(end_ms);
        self.works.push(Work::Fetch);
        self.request(next_ms);
    }

    fn fetch_after(&mut self, ms: i64) {
        let seconds = ms as f64 / 1000.0;
        let at = self.look.now + seconds;
        if let Some(set) = self.fetch_at {
            if (set - at).abs() < 1e-9 {
                return;
            }
            self.orders.push_back(Order::Cancel { id: FETCH_TIMER });
        }
        self.fetch_at = Some(at);
        self.orders.push_back(Order::Wait { id: FETCH_TIMER, seconds });
    }

    fn new_load(&mut self, part: Part) -> Load {
        self.last_id += 1;
        Load {
            id: self.last_id,
            part,
            is_done: false,
            is_flying: false,
            is_waiting: false,
            bytes: 0,
            issued: 0.0,
            while_idle: false,
            network: 0,
            charged: 0.0,
        }
    }

    fn request(&mut self, timestamp_ms: i64) {
        let (level, channels) = match self.format {
            Format::Unified => (BitrateKey::Unified(self.choose(vec![STREAM])[&STREAM.name]), vec![STREAM]),
            Format::Listener => (BitrateKey::Audio, self.channels.clone()),
        };
        let primary = self.new_load(Part { timestamp_ms, level, channel: 0 });
        let present: Vec<Channel> =
            channels.iter().filter(|channel| self.speaks(channel.name).is_some()).copied().collect();
        let mut video = Vec::new();
        for (name, quality) in self.choose(present) {
            if let Some(channel) = self.speaks(name) {
                let part = Part { timestamp_ms, level: BitrateKey::Video(quality), channel };
                video.push((name, self.new_load(part)));
            }
        }
        for channel in channels.iter().rev() {
            if let Some((_, load)) = video.iter().find(|(name, _)| *name == channel.name) {
                self.works.push(Work::Issue { id: load.id });
            }
        }
        self.works.push(Work::Issue { id: primary.id });
        video.sort_by_key(|(name, _)| self.place(*name));
        let has_mapping = self.mapping.is_some();
        self.loading.push(Segment {
            primary,
            audio_duration_ms: None,
            video,
            channels,
            has_mapping,
            is_sampled: false,
        });
    }

    fn speaks(&self, name: usize) -> Option<i32> {
        self.mapping.as_ref()?.1.get(&name).copied()
    }
    fn choose(&mut self, mut channels: Vec<Channel>) -> BTreeMap<usize, Quality> {
        let chosen = if let Some(estimate) = self.look.estimate {
            channels.sort_by(|one, two| {
                one.max.cmp(&two.max).then_with(|| self.place(one.name).cmp(&self.place(two.name)))
            });
            let choices: Vec<Choice> = channels.iter().map(|channel| self.choice(channel)).collect();
            let sound = match self.format {
                Format::Listener => self.levels.bits_per_second(BitrateKey::Audio),
                Format::Unified => 0.0,
            };
            let room = Room { estimate, buffered: self.buffered(), answer: self.answer.ms() / 1000.0 };
            choose(&choices, self.rates(), sound, room)
        } else {
            channels.iter().map(|channel| channel.max).collect()
        };
        let chosen: BTreeMap<_, _> = channels.iter().map(|channel| channel.name).zip(chosen).collect();
        self.chosen.extend(&chosen);
        chosen
    }

    fn choice(&self, channel: &Channel) -> Choice {
        Choice { min: channel.min, max: channel.max, last: self.chosen.get(&channel.name).copied() }
    }

    fn place(&self, name: usize) -> Option<usize> {
        self.names.iter().position(|known| *known == name)
    }

    fn rates(&self) -> [f64; 3] {
        self.levels.by_quality(self.format == Format::Listener)
    }

    fn load_mut(&mut self, id: u64) -> Option<&mut Load> {
        let segments = self.loading.iter_mut().flat_map(|segment| {
            [&mut segment.primary].into_iter().chain(segment.video.iter_mut().map(|(_, load)| load))
        });
        segments.chain(self.refetches.iter_mut().map(|(_, load)| load)).find(|load| load.id == id)
    }

    fn is_anything_flying(&self) -> bool {
        let refetches = self.refetches.iter().map(|(_, load)| load);
        self.loading.iter().flat_map(Segment::loads).chain(refetches).any(|load| load.is_flying)
    }

    fn issue(&mut self, id: u64) {
        let (look, while_idle) = (self.look, !self.is_anything_flying());
        let Some(load) = self.load_mut(id) else { return };
        load.is_flying = true;
        load.is_waiting = false;
        load.issued = look.now;
        load.while_idle = while_idle;
        load.network = look.network;
        let part = load.part;
        self.orders.push_back(Order::Load { id, part });
        self.works.push(Work::Watch);
    }

    fn cancel(&mut self, load: &Load) {
        if load.is_flying || load.is_waiting {
            self.orders.push_back(Order::Cancel { id: load.id });
        }
    }
    fn answered(&mut self, id: u64) -> Option<&mut Load> {
        let now = self.look.now;
        let load = self.load_mut(id)?;
        if std::mem::take(&mut load.is_flying) && load.while_idle {
            let ms = (now - load.issued) * 1000.0;
            self.answer.sample(ms);
        }
        self.load_mut(id)
    }

    fn forget_refetch(&mut self, id: u64) -> bool {
        let count = self.refetches.len();
        self.refetches.retain(|(_, load)| load.id != id);
        self.refetches.len() < count
    }

    fn loaded(&mut self, id: u64, bytes: i64, charged: f64, audio_duration_ms: Option<i64>) {
        let speakers = std::mem::take(&mut self.speakers);
        let Some(load) = self.load_mut(id) else { return };
        load.is_done = true;
        load.bytes = bytes;
        let level = load.part.level;
        if std::mem::take(&mut load.is_flying) {
            load.charged = charged;
            self.levels.observe(level, bytes);
        }
        if let Some(index) = self.refetches.iter().position(|(_, load)| load.id == id) {
            let (name, load) = self.refetches.remove(index);
            self.refetched(name, &load);
            return;
        }
        let Some(index) = self.loading.iter().position(|segment| segment.loads().any(|load| load.id == id)) else {
            return;
        };
        self.works.push(Work::Settle { segment: self.loading[index].primary.id });
        if level == BitrateKey::Audio {
            self.loading[index].audio_duration_ms = audio_duration_ms;
            self.map(index, speakers);
        }
    }
    fn map(&mut self, index: usize, speakers: BTreeMap<usize, i32>) {
        let segment = &self.loading[index];
        if segment.has_mapping {
            for (at, channel) in segment.channels.iter().enumerate().rev() {
                if segment.channels[..at].iter().any(|earlier| earlier.name == channel.name) {
                    continue;
                }
                let old = segment.video(channel.name).and_then(|load| Some((load.part.channel, load.part.quality()?)));
                let quality = old.map_or_else(|| self.choice(channel).current(), |(_, quality)| quality);
                let video = speakers.get(&channel.name).map(|number| (*number, quality));
                if video != old {
                    self.works.push(Work::Replace { segment: segment.primary.id, name: channel.name, video });
                }
            }
        }
        let timestamp_ms = segment.timestamp_ms();
        if self.mapping.as_ref().is_none_or(|(newest_ms, _)| timestamp_ms >= *newest_ms) {
            self.mapping = Some((timestamp_ms, speakers));
        }
    }

    fn replace(&mut self, index: usize, name: usize, video: Option<(i32, Quality)>) {
        let segment = &mut self.loading[index];
        let timestamp_ms = segment.timestamp_ms();
        if let Some(at) = segment.video.iter().position(|video| video.0 == name) {
            let (_, old) = segment.video.remove(at);
            let is_shared = segment.video.iter().any(|(_, load)| load.is_done && load.part == old.part);
            self.cancel(&old);
            if old.is_done && !is_shared {
                self.discard(vec![old.part]);
            }
        }
        let Some((channel, quality)) = video else { return };
        let load = self.new_load(Part { timestamp_ms, level: BitrateKey::Video(quality), channel });
        let videos = &self.loading[index].video;
        let at = videos.partition_point(|(other, _)| self.place(*other) < self.place(name));
        self.loading[index].video.insert(at, (name, load));
        self.works.push(Work::Issue { id: load.id });
    }

    fn drop_loading(&mut self) {
        let Some(first) = self.loading.first() else { return };
        self.next_ms = Some(first.timestamp_ms());
        let mut loaded = Vec::new();
        for segment in std::mem::take(&mut self.loading) {
            for load in segment.loads() {
                self.cancel(load);
                if load.is_done {
                    loaded.push(load.part);
                }
            }
        }
        self.discard(loaded);
    }

    fn drop_refetches(&mut self, is_dropped: impl Fn(&(usize, Load)) -> bool) {
        for refetch in std::mem::take(&mut self.refetches) {
            if is_dropped(&refetch) {
                self.cancel(&refetch.1);
            } else {
                self.refetches.push(refetch);
            }
        }
    }
    fn raise(&mut self, channel: Channel) {
        let Channel { name, max, .. } = channel;
        for segment in &mut self.loading {
            if let Some(old) = segment.channels.iter_mut().find(|old| old.name == name) {
                *old = channel;
            }
        }
        let asked = self.channels.iter().filter(|channel| channel.name == name || self.speaks(channel.name).is_some());
        let asked = if self.look.estimate.is_some() { asked.copied().collect() } else { vec![channel] };
        let chosen = self.choose(asked);
        let choice = chosen.get(&name).copied().unwrap_or(max);
        for timestamp_ms in self.clock.queued().map(|entry| entry.timestamp_ms).collect::<Vec<_>>().into_iter().rev() {
            let is_refetching = self.refetches.iter().any(|(refetched, load)| {
                *refetched == name && load.part.timestamp_ms == timestamp_ms && load.part.quality() >= Some(choice)
            });
            let video = self.delivered.get(&timestamp_ms).and_then(|video| video.iter().find(|video| video.0 == name));
            if let Some((_, part)) = video
                && part.quality() < Some(choice)
                && !is_refetching
            {
                self.works.push(Work::Refetch { part: part.with(choice), name });
            }
        }
        for segment in self.loading.iter_mut().rev() {
            if let Some(Part { channel, level: BitrateKey::Video(quality), .. }) =
                segment.video(name).map(|load| load.part)
                && quality < choice
            {
                segment.is_sampled = false;
                let segment = segment.primary.id;
                self.works.push(Work::Replace { segment, name, video: Some((channel, choice)) });
            }
        }
    }

    fn refetch(&mut self, part: Part, name: usize) {
        self.drop_refetches(|(refetched, load)| *refetched == name && load.part.timestamp_ms == part.timestamp_ms);
        let load = self.new_load(part);
        self.refetches.push((name, load));
        self.works.push(Work::Issue { id: load.id });
    }

    fn refetched(&mut self, name: usize, load: &Load) {
        if load.network == self.look.network {
            self.take_sample(load.bytes, load.charged, load.while_idle);
        }
        let timestamp_ms = load.part.timestamp_ms;
        let delivered = self.delivered.get_mut(&timestamp_ms);
        let old = delivered.and_then(|video| video.iter_mut().find(|video| video.0 == name));
        let unused = if let Some((_, part)) = old {
            let old = std::mem::replace(part, load.part);
            self.give(timestamp_ms);
            old
        } else {
            load.part
        };
        self.discard(vec![unused]);
    }

    fn give(&mut self, timestamp_ms: i64) {
        let sound = Part { timestamp_ms, level: BitrateKey::Audio, channel: 0 };
        self.orders.push_back(Order::Part { part: sound, name: None });
        let video = self.delivered.get(&timestamp_ms).into_iter().flatten();
        self.orders.extend(video.map(|(name, part)| Order::Part { part: *part, name: Some(*name) }));
        self.orders.push_back(Order::Deliver);
    }

    fn settle(&mut self, id: u64) {
        let segment = self.loading.iter_mut().find(|segment| segment.primary.id == id);
        if let Some(segment) = segment.filter(|segment| segment.is_complete() && !segment.is_sampled) {
            segment.is_sampled = true;
            let segment = segment.clone();
            self.sample(&segment);
        }
        self.works.push(Work::Deliver);
    }
    fn sample(&mut self, segment: &Segment) {
        let timestamp_ms = segment.timestamp_ms();
        self.finished.insert(timestamp_ms, self.look.now);
        self.finished.retain(|finished_ms, _| *finished_ms >= timestamp_ms.saturating_sub(REMEMBERED_MS));
        if segment.loads().all(|load| load.network == self.look.network) {
            let bytes = segment.loads().fold(0_i64, |bytes, load| bytes.saturating_add(load.bytes));
            let charged = segment.loads().fold(0.0, |charged, load| charged + load.charged);
            self.take_sample(bytes, charged, segment.primary.while_idle);
        }
    }

    fn take_sample(&mut self, bytes: i64, charged: f64, while_idle: bool) {
        let mut duration_ms = charged * 1000.0;
        if while_idle {
            duration_ms -= self.answer.ms().min(duration_ms);
        }
        self.orders.push_back(Order::Sample {
            duration_ms: duration_ms.max(SHORTEST_SAMPLE_MS),
            bytes,
            first: FIRST_ESTIMATE,
        });
    }

    fn deliver(&mut self) {
        while self.loading.first().is_some_and(Segment::is_complete) {
            let segment = self.loading.remove(0);
            if !segment.is_sampled {
                self.sample(&segment);
            }
            let timestamp_ms = segment.timestamp_ms();
            self.loaded_end_ms = Some(end_of(timestamp_ms));
            if self.format == Format::Unified {
                self.held.push(segment.primary.part);
                continue;
            }
            let video: Vec<_> = segment.video.iter().map(|(name, load)| (*name, load.part)).collect();
            self.clock.append(Entry {
                timestamp_ms,
                audio_duration_ms: segment.audio_duration_ms,
                has_video: !video.is_empty(),
                ready_time: self.look.now,
            });
            self.delivered.insert(timestamp_ms, video);
            self.give(timestamp_ms);
        }
        match self.format {
            Format::Listener => self.play(),
            Format::Unified => self.release(),
        }
        self.works.push(Work::Fetch);
    }
    fn release(&mut self) {
        if self.state == State::Stopped || self.held.is_empty() {
            return;
        }
        self.held.sort_by_key(|part| part.timestamp_ms);
        if let Some(live) = self.anchor {
            let mut end_ms = live.part_ms;
            for part in &self.held {
                if part.timestamp_ms == end_ms {
                    end_ms = end_of(end_ms);
                }
            }
            if end_ms.saturating_sub(live.position_ms) < STREAM_START_MS {
                return;
            }
            let (old, held) = self.held.iter().partition(|part| part.timestamp_ms < live.part_ms);
            self.held = held;
            let stale = self.given.drain(..).chain::<Vec<Part>>(old).collect();
            self.discard(stale);
            self.anchor = None;
            self.position_ms = Some(live.position_ms);
            self.orders.push_back(Order::Seek { position_ms: live.position_ms });
        } else if self.is_holding {
            let (Some(position_ms), Some(end_ms)) = (self.position_ms, self.loaded_end_ms) else { return };
            if end_ms.saturating_sub(position_ms) < STREAM_RESUME_MS {
                return;
            }
            self.is_holding = false;
        }
        for part in std::mem::take(&mut self.held) {
            self.orders.extend([Order::Part { part, name: None }, Order::Deliver]);
            self.given.push(part);
        }
    }

    fn play(&mut self) {
        if self.state == State::Stopped {
            return;
        }
        for event in self.clock.advance(self.look.now) {
            match event {
                ClockEvent::Announce { timestamp_ms, host_time } => {
                    self.orders.push_back(Order::Play { timestamp_ms, host_time, offset_ms: 0 });
                }
                ClockEvent::Play { timestamp_ms, host_time, offset_ms, announced } => {
                    if !announced {
                        self.orders.push_back(Order::Play { timestamp_ms, host_time, offset_ms });
                    }
                    self.delivered = self.delivered.split_off(&timestamp_ms);
                    self.drop_refetches(|(_, load)| load.part.timestamp_ms <= timestamp_ms);
                    self.state = State::Playing;
                    self.watch();
                }
                ClockEvent::Stall { .. } => {
                    self.delivered.clear();
                    self.stalls += 1;
                    self.state = State::Stalled;
                }
            }
        }
        if std::mem::take(&mut self.is_clock_set) {
            self.orders.push_back(Order::Cancel { id: CLOCK_TIMER });
        }
        if let Some(wake) = self.clock.next_wake_time() {
            self.is_clock_set = true;
            self.orders.push_back(Order::Wait { id: CLOCK_TIMER, seconds: (wake - self.look.now).max(0.0) });
        }
    }

    fn watch(&mut self) {
        if !self.is_watching && matches!(self.state, State::Playing | State::Stalled) {
            self.is_watching = true;
            self.orders.push_back(Order::Wait { id: WATCH_TIMER, seconds: WATCH });
        }
    }
    fn look_for_slow(&mut self) {
        self.works.push(Work::WatchOn);
        if self.state == State::Stopped {
            return;
        }
        self.works.extend(self.loading.iter().rev().map(|segment| Work::Look { segment: segment.primary.id }));
    }

    fn look_at(&mut self, id: u64) {
        let Some(segment) = self.loading.iter().find(|segment| segment.primary.id == id) else { return };
        let previous_ms = segment.timestamp_ms().saturating_sub(PART_DURATION_MS);
        let previous = self.loading.iter().find(|previous| previous.timestamp_ms() == previous_ms);
        if previous.is_none_or(Segment::is_complete) {
            let ids: Vec<u64> = segment.loads().map(|load| load.id).collect();
            self.works.extend(ids.into_iter().rev().map(|id| Work::Check { id }));
        }
    }

    fn check(&mut self, id: u64) {
        let Some(segment) = self.loading.iter().find(|segment| segment.loads().any(|load| load.id == id)) else {
            return;
        };
        let name = segment.video.iter().find(|(_, load)| load.id == id).map_or(STREAM.name, |(name, _)| *name);
        let load = segment.loads().find(|load| load.id == id && load.is_flying);
        let channel = segment.channels.iter().find(|channel| channel.name == name);
        let (Some(load), Some(channel), Some(_)) = (load, channel, self.look.estimate) else { return };
        let Some(quality) = load.part.quality().filter(|quality| *quality > channel.min.min(channel.max)) else {
            return;
        };
        let previous = self.finished.get(&segment.timestamp_ms().saturating_sub(PART_DURATION_MS));
        let since = previous.map_or(load.issued, |finished| finished.max(load.issued));
        self.slow = Some(id);
        self.orders.push_back(Order::Slow(Slow {
            quality,
            min: channel.min.min(channel.max),
            max: channel.max,
            last: self.chosen.get(&name).copied(),
            elapsed_ms: (self.look.now - since) * 1000.0,
            buffered: self.buffered(),
            answer: self.answer.ms() / 1000.0,
            rates: self.rates(),
        }));
    }

    fn give_up(&mut self, id: u64, quality: Quality) {
        let Some(old) = self.load_mut(id).filter(|load| load.part.quality() > Some(quality)).copied() else { return };
        self.cancel(&old);
        let new = self.new_load(old.part.with(quality));
        let segment = self.loading.iter().find(|segment| segment.loads().any(|load| load.id == id));
        let video = segment.and_then(|segment| segment.video.iter().find(|(_, load)| load.id == id));
        self.chosen.insert(video.map_or(STREAM.name, |(name, _)| *name), quality);
        if let Some(load) = self.load_mut(id) {
            *load = new;
        }
        self.works.push(Work::Issue { id: new.id });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ten_finished_seconds_are_remembered() {
        let mut player = Player::new(Format::Unified);
        for second in 0..40 {
            let part = Part { timestamp_ms: second * 1000, level: BitrateKey::Unified(Quality::Full), channel: 0 };
            let segment = Segment {
                primary: player.new_load(part),
                audio_duration_ms: None,
                video: Vec::new(),
                channels: Vec::new(),
                has_mapping: false,
                is_sampled: false,
            };
            player.sample(&segment);
        }
        let seconds: Vec<i64> = player.finished.keys().copied().collect();
        assert_eq!(seconds, (29..40).map(|second| second * 1000).collect::<Vec<_>>());
    }

    #[test]
    fn a_second_stall_in_a_row_is_not_counted() {
        let mut player = Player::new(Format::Unified);
        let mut tell = |event, now| {
            let look = Look { now, ..Look::default() };
            let mut order = player.step(event, look);
            while order != Order::Rest {
                order = player.step(Event::Continue { quality: None }, look);
            }
            player.stalls
        };
        tell(Event::Start, 100.0);
        tell(Event::Edge { reported_ms: Some(100_250) }, 100.0);
        for id in [FIRST_PART, FIRST_PART + 1, FIRST_PART + 2] {
            tell(Event::Loaded { id, bytes: 10, charged: 0.0, audio_duration_ms: None }, 101.0);
        }
        for (is_playing, stalls) in [(false, 0), (true, 0), (false, 1), (false, 1), (true, 1), (false, 2)] {
            assert_eq!(tell(Event::Playback { position_ms: 98_250, is_playing }, 101.0), stalls);
        }
    }
}
