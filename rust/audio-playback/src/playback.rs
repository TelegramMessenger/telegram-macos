use std::collections::HashSet;
use std::hash::{BuildHasherDefault, Hasher};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Kind {
    Music = 0,
    Voice = 1,
    Profile = 2,
    Single = 3,
}

impl Kind {
    pub fn from_u8(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::Music),
            1 => Some(Self::Voice),
            2 => Some(Self::Profile),
            3 => Some(Self::Single),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Status {
    Waiting = 0,
    Playing = 1,
    Paused = 2,
    Stopped = 3,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum RepeatState {
    None = 0,
    Circle = 1,
    One = 2,
}

impl RepeatState {
    pub fn from_u8(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::None),
            1 => Some(Self::Circle),
            2 => Some(Self::One),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum OrderState {
    Normal = 0,
    Reversed = 1,
    Random = 2,
}

impl OrderState {
    pub fn from_u8(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::Normal),
            1 => Some(Self::Reversed),
            2 => Some(Self::Random),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlaybackStatus {
    Playing,
    Paused,
    Buffering { initial: bool, while_playing: bool },
}

impl PlaybackStatus {
    pub fn to_u8(self) -> u8 {
        match self {
            Self::Playing => 0,
            Self::Paused => 1,
            Self::Buffering { initial: false, while_playing: false } => 2,
            Self::Buffering { initial: true, while_playing: false } => 3,
            Self::Buffering { initial: false, while_playing: true } => 4,
            Self::Buffering { initial: true, while_playing: true } => 5,
        }
    }

    pub fn from_u8(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::Playing),
            1 => Some(Self::Paused),
            2 => Some(Self::Buffering { initial: false, while_playing: false }),
            3 => Some(Self::Buffering { initial: true, while_playing: false }),
            4 => Some(Self::Buffering { initial: false, while_playing: true }),
            5 => Some(Self::Buffering { initial: true, while_playing: true }),
            _ => None,
        }
    }

    pub fn is_play_requested(self) -> bool {
        matches!(self, Self::Playing | Self::Buffering { while_playing: true, .. })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PlayerStatus {
    pub generation_timestamp: f64,
    pub duration: f64,
    pub width: f64,
    pub height: f64,
    pub timestamp: f64,
    pub base_rate: f64,
    pub volume: f32,
    pub seek_id: i64,
    pub status: PlaybackStatus,
    pub is_failed: bool,
}

pub fn swift_max(x: f64, y: f64) -> f64 {
    if y > x { y } else { x }
}

pub fn swift_min(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

pub fn item_progress(timestamp: f64, duration: f64) -> f64 {
    if !duration.is_finite() || duration <= 0.0 || !timestamp.is_finite() {
        return 0.0;
    }
    let ratio = timestamp / duration;
    if !ratio.is_finite() {
        return 0.0;
    }
    swift_min(1.0, swift_max(0.0, ratio))
}

impl PlayerStatus {
    pub fn moves(self) -> bool {
        self.status == PlaybackStatus::Playing
            && self.timestamp.is_finite()
            && self.duration.is_finite()
            && self.base_rate.is_finite()
            && self.generation_timestamp.is_finite()
            && swift_min(swift_min(self.duration, self.base_rate), self.generation_timestamp) > 0.0
    }

    pub fn advanced(mut self, time: f64) -> Self {
        if self.moves() {
            let elapsed = swift_max(0.0, time - self.generation_timestamp) * self.base_rate;
            self.timestamp = swift_min(self.duration, swift_max(0.0, self.timestamp + elapsed));
        }
        self
    }

    pub fn continues(self, last: Self) -> bool {
        let mut expected = last.advanced(self.generation_timestamp);
        if !self.moves() || !last.moves() || (expected.timestamp - self.timestamp).abs() >= 0.1 {
            return false;
        }
        expected.timestamp = self.timestamp;
        expected.generation_timestamp = self.generation_timestamp;
        expected == self
    }

    pub fn after_seek(self, progress: f64) -> Self {
        Self {
            generation_timestamp: 0.0,
            timestamp: self.duration * progress,
            ..self
        }
    }

    pub fn audio_state(self) -> DisplayState {
        let progress = item_progress(self.timestamp, self.duration);
        if self.status == PlaybackStatus::Playing {
            DisplayState::Playing {
                current: self.timestamp,
                duration: self.duration,
                progress,
            }
        } else {
            DisplayState::Paused {
                current: self.timestamp,
                duration: self.duration,
                progress,
            }
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum DisplayState {
    Waiting,
    Playing { current: f64, duration: f64, progress: f64 },
    Paused { current: f64, duration: f64, progress: f64 },
    Stopped,
    Fetching(f32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Track {
    pub id: u64,
    pub resource: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Notice {
    State = 0,
    Changed = 1,
    Refresh = 2,
    Stopped = 3,
    Completed = 4,
    Timebase = 5,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Effect {
    Subscribe,
    Unsubscribe,
    Ready,
    Detach,
    Bind,
    Authorize(u64),
    Open,
    Resume,
    Pause,
    Rate,
    Volume,
    Observe,
    Mark,
    Notify(Notice),
    Close,
    Finish,
    Advance(usize),
    Display(DisplayState),
    Timer(bool),
    Seek(f64),
    Prefetch(Vec<usize>),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Start,
    Cleanup,
    Playlist {
        tracks: Vec<Track>,
        preferred: Option<usize>,
        updated: bool,
        selecting: bool,
    },
    Select(usize),
    Play,
    Pause,
    Step { forward: bool },
    Ended,
    Stop,
    Complete,
    Closed,
    Authorized {
        token: u64,
        allowed: bool,
        initial: Option<PlayerStatus>,
    },
    Order(OrderState),
    CycleRepeat { one_first: bool },
    Rate(f64),
    Volume(f32),
    Status(PlayerStatus),
    Seek(f64),
    Fetching(f32),
    Fetched,
    BeginPending,
    ResolvePendingFailed,
    SelectOrToggle { index: usize, has_song: bool },
    SeekProgress(f32),
    PlayOrPause { has_song: bool },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    Waiting,
    Opening(u64),
    Playing,
    Paused,
    Resuming(u64),
    Stopped,
    Completing,
}

impl Phase {
    fn status(self) -> Status {
        match self {
            Self::Waiting => Status::Waiting,
            Self::Playing => Status::Playing,
            Self::Paused | Self::Resuming(_) => Status::Paused,
            Self::Opening(_) | Self::Stopped | Self::Completing => Status::Stopped,
        }
    }
}

/// Hashes a track id with one multiplication; the ids come from the player's own list.
#[derive(Default)]
struct IdHasher(u64);

impl Hasher for IdHasher {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.write_u64(u64::from(byte));
        }
    }

    fn write_u64(&mut self, id: u64) {
        let hash = (self.0 ^ id).wrapping_mul(0x9e37_79b9_7f4a_7c15);
        self.0 = hash ^ (hash >> 32);
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct StepResult {
    pub accepted: bool,
    pub cancel_pending: bool,
    pub effects: Vec<Effect>,
}

struct Played {
    id: u64,
    counts: bool,
}

pub struct Playback {
    kind: Kind,
    phase: Phase,
    repeat: RepeatState,
    order: OrderState,
    volume: f32,
    base_rate: f64,
    session: Option<u64>,
    position: Option<PlayerStatus>,
    showing_fetch: bool,
    current: Option<usize>,
    tracks: Vec<Track>,
    played: Vec<Played>,
    subscription: Option<u64>,
    started: bool,
    next_id: u64,
    pending: bool,
    pending_end: Option<(u64, Event)>,
}

impl Playback {
    pub fn new(kind: Kind, rate: f64, volume: f32) -> Self {
        Self {
            kind,
            phase: Phase::Waiting,
            repeat: RepeatState::None,
            order: OrderState::Normal,
            volume,
            base_rate: rate,
            session: None,
            position: None,
            showing_fetch: false,
            current: None,
            tracks: Vec::new(),
            played: Vec::new(),
            subscription: None,
            started: false,
            next_id: 1,
            pending: false,
            pending_end: None,
        }
    }

    pub fn kind(&self) -> Kind {
        self.kind
    }

    pub fn status(&self) -> Status {
        self.phase.status()
    }

    pub fn repeat_state(&self) -> RepeatState {
        self.repeat
    }

    pub fn order_state(&self) -> OrderState {
        self.order
    }

    pub fn volume(&self) -> f32 {
        self.volume
    }

    pub fn base_rate(&self) -> f64 {
        self.base_rate
    }

    pub fn session(&self) -> Option<u64> {
        self.session
    }

    pub fn subscription(&self) -> Option<u64> {
        self.subscription
    }

    pub fn current(&self) -> Option<usize> {
        self.current
    }

    pub fn position(&self) -> Option<PlayerStatus> {
        self.position
    }

    pub fn next_enabled(&self) -> bool {
        if self.kind == Kind::Voice {
            self.current.unwrap_or(0) > 0
        } else {
            self.tracks.len() > 1
        }
    }

    pub fn prev_enabled(&self) -> bool {
        if self.kind == Kind::Voice {
            self.current.unwrap_or(0) + 1 < self.tracks.len()
        } else {
            self.tracks.len() > 1
        }
    }

    fn alloc_token(&mut self) -> u64 {
        let token = self.next_id;
        self.next_id = self.next_id.wrapping_add(1).max(1);
        token
    }

    fn step_index(&mut self, forward: bool, choice: usize) -> Option<usize> {
        let enabled = if forward { self.next_enabled() } else { self.prev_enabled() };
        if !enabled {
            return None;
        }
        let current = self.current?;
        if self.order != OrderState::Random {
            let count = self.tracks.len();
            if (self.order == OrderState::Normal) == forward {
                return Some((current + count - 1) % count);
            }
            return Some((current + 1) % count);
        }
        if !forward {
            while let Some(last) = self.played.pop() {
                if last.id != self.tracks[current].id
                    && let Some(index) = self.tracks.iter().position(|t| t.id == last.id)
                {
                    return Some(index);
                }
            }
        }
        let index = self.shuffled_index(choice, true)?;
        if forward {
            self.played.push(Played { id: self.tracks[current].id, counts: true });
        }
        Some(index)
    }

    fn history(&self) -> HashSet<u64, BuildHasherDefault<IdHasher>> {
        self.played.iter().filter(|song| song.counts).map(|song| song.id).collect()
    }

    fn leave(&mut self, song: Track, next: usize) {
        if self.order == OrderState::Random
            && song.id != self.tracks[next].id
            && self.played.last().is_none_or(|last| last.id != song.id)
        {
            self.played.push(Played { id: song.id, counts: false });
        }
    }

    fn shuffled_index(&mut self, choice: usize, wrap: bool) -> Option<usize> {
        let history = self.history();
        let mut candidates: Vec<usize> = (0..self.tracks.len())
            .filter(|&i| Some(i) != self.current && !history.contains(&self.tracks[i].id))
            .collect();
        if candidates.is_empty() {
            if !wrap {
                return None;
            }
            candidates = (0..self.tracks.len())
                .filter(|&i| Some(i) != self.current)
                .collect();
            if candidates.is_empty() {
                return None;
            }
            self.played.clear();
        }
        Some(candidates[choice % candidates.len()])
    }

    fn select(&mut self, index: usize, request: u64) -> Vec<Effect> {
        let mut effects = self.stop_session(request);
        self.current = Some(index);
        self.phase = Phase::Opening(request);
        effects.push(Effect::Bind);
        effects.push(Effect::Authorize(request));
        effects
    }

    fn replace(
        &mut self,
        list: Vec<Track>,
        preferred: Option<usize>,
        updated: bool,
        selecting: bool,
        request: u64,
        choice: usize,
    ) -> Vec<Effect> {
        let previous = std::mem::replace(&mut self.tracks, list);
        if !self.started {
            self.current = None;
            self.played.clear();
            self.started = self.kind != Kind::Profile || !self.tracks.is_empty();
            if self.tracks.is_empty() {
                return Vec::new();
            }
            let default_index = if self.kind == Kind::Profile {
                self.tracks.len() - 1
            } else {
                0
            };
            let first = preferred.filter(|&index| index < self.tracks.len());
            return self.select(first.unwrap_or(default_index), request);
        }
        if (selecting || self.phase == Phase::Waiting)
            && let Some(preferred) = preferred
            && preferred < self.tracks.len()
        {
            if let Some(current) = self.current {
                self.leave(previous[current], preferred);
            }
            return self.select(preferred, request);
        }
        let Some(current) = self.current else {
            return Vec::new();
        };
        let old = previous[current];
        if let Some(index) = self.tracks.iter().position(|t| t.id == old.id) {
            self.current = Some(index);
            if self.tracks[index] != old {
                return if self.phase == Phase::Playing {
                    self.select(index, request)
                } else {
                    self.complete_session(request)
                };
            }
            return if updated || current != index || previous.len() != self.tracks.len() {
                vec![Effect::Notify(Notice::Refresh)]
            } else {
                Vec::new()
            };
        }
        self.current = None;
        if self.phase != Phase::Playing || self.tracks.is_empty() {
            return self.complete_session(request);
        }
        if self.order == OrderState::Random {
            return match self.shuffled_index(choice, self.repeat == RepeatState::Circle) {
                Some(index) => self.select(index, request),
                None => self.complete_session(request),
            };
        }
        let ids: HashSet<u64, BuildHasherDefault<IdHasher>> =
            self.tracks.iter().map(|t| t.id).collect();
        let normal = self.order == OrderState::Normal;
        let next = if normal {
            previous[..current].iter().rev().find(|t| ids.contains(&t.id))
        } else {
            previous[current + 1..].iter().find(|t| ids.contains(&t.id))
        };
        if let Some(next) = next
            && let Some(index) = self.tracks.iter().position(|t| t.id == next.id)
        {
            return self.select(index, request);
        }
        if self.repeat == RepeatState::Circle {
            let wrap = if normal { self.tracks.len() - 1 } else { 0 };
            self.select(wrap, request)
        } else {
            self.complete_session(request)
        }
    }

    fn complete_session(&mut self, request: u64) -> Vec<Effect> {
        if self.phase == Phase::Completing {
            return Vec::new();
        }
        self.session = Some(request);
        self.position = None;
        self.showing_fetch = false;
        self.phase = Phase::Completing;
        self.subscription = None;
        vec![
            Effect::Unsubscribe,
            Effect::Detach,
            Effect::Notify(Notice::Completed),
            Effect::Close,
        ]
    }

    fn stop_session(&mut self, request: u64) -> Vec<Effect> {
        let notify = self.session.is_some() && self.phase.status() != Status::Stopped;
        self.session = Some(request);
        self.position = None;
        self.showing_fetch = false;
        self.phase = Phase::Stopped;
        let mut effects = vec![Effect::Detach];
        if notify {
            effects.push(Effect::Notify(Notice::State));
        }
        effects.push(Effect::Notify(Notice::Stopped));
        effects
    }

    fn end(&mut self, request: u64, choice: usize, failed: bool) -> Option<Vec<Effect>> {
        let current = self.current?;
        if failed && self.phase != Phase::Playing {
            let mut effects = self.stop_session(request);
            effects.push(Effect::Finish);
            return Some(effects);
        }
        let at_end = match self.order {
            OrderState::Normal => current == 0,
            OrderState::Reversed => current == self.tracks.len() - 1,
            OrderState::Random => {
                let history = self.history();
                (0..self.tracks.len()).all(|i| i == current || history.contains(&self.tracks[i].id))
            }
        };
        if !failed
            && self.kind == Kind::Profile
            && self.repeat == RepeatState::None
            && (at_end || !self.next_enabled())
        {
            self.phase = Phase::Paused;
            return Some(vec![Effect::Notify(Notice::State)]);
        }
        let effective_repeat = if failed { RepeatState::None } else { self.repeat };
        let next = match effective_repeat {
            RepeatState::One => Effect::Advance(current),
            RepeatState::Circle => Effect::Advance(self.step_index(true, choice).unwrap_or(current)),
            RepeatState::None => {
                if at_end {
                    Effect::Finish
                } else {
                    self.step_index(true, choice)
                        .map(Effect::Advance)
                        .unwrap_or(Effect::Finish)
                }
            }
        };
        let mut effects = self.stop_session(request);
        effects.push(next);
        Some(effects)
    }

    fn apply_cancels_pending(effects: &[Effect]) -> bool {
        effects.iter().any(|effect| {
            matches!(
                effect,
                Effect::Detach
                    | Effect::Unsubscribe
                    | Effect::Authorize(_)
                    | Effect::Pause
                    | Effect::Seek(_)
            )
        })
    }

    pub fn reduce(&mut self, event: Event, source: Option<u64>, choice: usize) -> StepResult {
        match event {
            Event::BeginPending => {
                self.pending = true;
                return StepResult { accepted: true, cancel_pending: false, effects: Vec::new() };
            }
            Event::ResolvePendingFailed => {
                let saved_end = self.pending_end.take();
                self.pending = false;
                if let Some((end_source, event)) = saved_end {
                    return self.reduce(event, Some(end_source), choice);
                }
                return StepResult { accepted: true, cancel_pending: false, effects: Vec::new() };
            }
            Event::PlayOrPause { has_song } => {
                if !has_song {
                    return StepResult { accepted: true, cancel_pending: false, effects: Vec::new() };
                }
                let next = if self.phase.status() == Status::Playing {
                    Event::Pause
                } else {
                    Event::Play
                };
                let mut result = self.reduce(next, None, choice);
                result.accepted = true;
                return result;
            }
            Event::SelectOrToggle { index, has_song } => {
                if self.current == Some(index) && has_song {
                    return self.reduce(Event::PlayOrPause { has_song: true }, None, choice);
                }
                return self.reduce(Event::Select(index), None, choice);
            }
            Event::SeekProgress(progress) => {
                if !progress.is_finite() {
                    return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
                }
                let Some(duration) = self.position.map(|p| p.duration) else {
                    return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
                };
                let clamped = f64::from(progress.clamp(0.0, 1.0));
                return self.reduce(Event::Seek(duration * clamped), None, choice);
            }
            _ => {}
        }

        if matches!(event, Event::Playlist { .. }) {
            let Some(source) = source else {
                return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
            };
            if Some(source) != self.subscription {
                return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
            }
        } else if let Some(source) = source
            && Some(source) != self.session
        {
            return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
        }

        if matches!(event, Event::Ended) && self.status() == Status::Paused {
            return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
        }
        if self.pending && let Some(source) = source {
            if matches!(event, Event::Status(status) if status.is_failed) {
                self.pending_end = Some((source, event));
                return StepResult { accepted: true, cancel_pending: false, effects: Vec::new() };
            }
            if matches!(event, Event::Ended) {
                self.pending_end.get_or_insert((source, event));
                return StepResult { accepted: true, cancel_pending: false, effects: Vec::new() };
            }
        }

        if matches!(event, Event::Playlist { selecting: true, .. }) {
            self.pending = false;
            self.pending_end = None;
        }

        let effects = match event {
            Event::Start => {
                if self.subscription.is_some() && self.kind != Kind::Single {
                    Some(Vec::new())
                } else {
                    let request = self.alloc_token();
                    self.subscription = Some(request);
                    self.started = false;
                    Some(vec![Effect::Subscribe])
                }
            }
            Event::Cleanup => {
                let request = self.alloc_token();
                self.subscription = None;
                let mut effects = vec![Effect::Unsubscribe];
                if self.phase != Phase::Completing {
                    effects.extend(self.stop_session(request));
                }
                effects.push(Effect::Close);
                Some(effects)
            }
            Event::Playlist { tracks, preferred, updated, selecting } => {
                let request = self.alloc_token();
                let ready = !self.started || self.kind == Kind::Profile;
                let mut effects = self.replace(tracks, preferred, updated, selecting, request, choice);
                if ready && self.kind != Kind::Single {
                    effects.push(Effect::Ready);
                }
                Some(effects)
            }
            Event::Select(index) => {
                if index >= self.tracks.len() {
                    None
                } else {
                    if let Some(current) = self.current {
                        self.leave(self.tracks[current], index);
                    }
                    let request = self.alloc_token();
                    Some(self.select(index, request))
                }
            }
            Event::Step { forward } => {
                if let Some(index) = self.step_index(forward, choice) {
                    let request = self.alloc_token();
                    Some(self.select(index, request))
                } else {
                    None
                }
            }
            Event::Play => {
                if let Some(current) = self.current {
                    if self.phase == Phase::Stopped || self.phase == Phase::Completing {
                        let request = self.alloc_token();
                        Some(self.select(current, request))
                    } else if self.phase == Phase::Paused {
                        let request = self.alloc_token();
                        self.phase = Phase::Resuming(request);
                        Some(vec![Effect::Authorize(request)])
                    } else {
                        None
                    }
                } else {
                    None
                }
            }
            Event::Authorized { token, allowed, initial } => {
                let resume = match self.phase {
                    Phase::Opening(t) if t == token => false,
                    Phase::Resuming(t) if t == token => true,
                    _ => return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() },
                };
                if !allowed {
                    self.phase = Phase::Stopped;
                    Some(if resume { vec![Effect::Notify(Notice::State)] } else { Vec::new() })
                } else {
                    self.phase = Phase::Playing;
                    if resume {
                        Some(vec![Effect::Resume, Effect::Notify(Notice::State)])
                    } else {
                        self.position = initial;
                        let mut effects = vec![
                            Effect::Open,
                            Effect::Notify(Notice::State),
                            Effect::Observe,
                        ];
                        if self.kind == Kind::Voice {
                            effects.push(Effect::Mark);
                        }
                        effects.push(Effect::Notify(Notice::Changed));
                        Some(effects)
                    }
                }
            }
            Event::Pause => {
                if self.phase != Phase::Playing {
                    None
                } else {
                    self.phase = Phase::Paused;
                    Some(vec![Effect::Pause, Effect::Notify(Notice::State)])
                }
            }
            Event::Ended => {
                let request = self.alloc_token();
                self.end(request, choice, false)
            }
            Event::Stop => {
                if self.phase == Phase::Completing {
                    Some(Vec::new())
                } else {
                    let request = self.alloc_token();
                    let mut effects = Vec::new();
                    if !self.started {
                        self.subscription = None;
                        effects.push(Effect::Unsubscribe);
                    }
                    effects.extend(self.stop_session(request));
                    Some(effects)
                }
            }
            Event::Complete => {
                let request = self.alloc_token();
                Some(self.complete_session(request))
            }
            Event::Closed => {
                self.phase = Phase::Stopped;
                Some(Vec::new())
            }
            Event::Order(mode) => {
                self.played.clear();
                self.order = mode;
                Some(vec![Effect::Notify(Notice::State)])
            }
            Event::CycleRepeat { one_first } => {
                let (first, second) = if one_first {
                    (RepeatState::One, RepeatState::Circle)
                } else {
                    (RepeatState::Circle, RepeatState::One)
                };
                self.repeat = if self.repeat == RepeatState::None {
                    first
                } else if self.repeat == first {
                    second
                } else {
                    RepeatState::None
                };
                Some(vec![Effect::Notify(Notice::State)])
            }
            Event::Rate(value) => {
                if value == self.base_rate {
                    Some(Vec::new())
                } else {
                    self.base_rate = value;
                    Some(vec![Effect::Rate, Effect::Notify(Notice::State)])
                }
            }
            Event::Volume(value) => {
                if value == self.volume {
                    Some(Vec::new())
                } else {
                    self.volume = value;
                    Some(vec![Effect::Volume, Effect::Notify(Notice::State)])
                }
            }
            Event::Status(value) => {
                if value.is_failed {
                    let request = self.alloc_token();
                    self.end(request, choice, true)
                } else {
                    let mut status = value;
                    status.duration = swift_max(value.duration, self.position.map_or(0.0, |p| p.duration));
                    if let Some(position) = self.position
                        && status.continues(position)
                    {
                        Some(Vec::new())
                    } else {
                        self.position = Some(status);
                        self.showing_fetch = false;
                        Some(vec![
                            Effect::Display(status.audio_state()),
                            Effect::Timer(status.moves()),
                        ])
                    }
                }
            }
            Event::Seek(value) => {
                if self.phase == Phase::Stopped {
                    None
                } else if let Some(status) = self.position
                    && value.is_finite()
                    && status.duration.is_finite()
                    && status.duration > 0.0
                {
                    let seconds = swift_min(status.duration, swift_max(0.0, value));
                    self.position = Some(status.after_seek(seconds / status.duration));
                    Some(vec![
                        Effect::Timer(false),
                        Effect::Seek(seconds),
                        Effect::Notify(Notice::Refresh),
                    ])
                } else {
                    None
                }
            }
            Event::Fetching(progress) => {
                if self.position.is_some_and(PlayerStatus::moves) {
                    Some(Vec::new())
                } else {
                    self.showing_fetch = true;
                    Some(vec![Effect::Display(DisplayState::Fetching(progress))])
                }
            }
            Event::Fetched => self.current.map(|current| {
                let mut indices = Vec::with_capacity(2);
                if current > 0 && current - 1 < self.tracks.len() {
                    indices.push(current - 1);
                }
                if current + 1 < self.tracks.len() {
                    indices.push(current + 1);
                }
                if std::mem::take(&mut self.showing_fetch) {
                    let state = self.position.map_or(DisplayState::Waiting, PlayerStatus::audio_state);
                    vec![Effect::Display(state), Effect::Prefetch(indices)]
                } else {
                    vec![Effect::Prefetch(indices)]
                }
            }),
            Event::BeginPending
            | Event::ResolvePendingFailed
            | Event::PlayOrPause { .. }
            | Event::SelectOrToggle { .. }
            | Event::SeekProgress(_) => unreachable!(),
        };

        let Some(effects) = effects else {
            return StepResult { accepted: false, cancel_pending: false, effects: Vec::new() };
        };
        let cancel_pending = Self::apply_cancels_pending(&effects);
        if cancel_pending {
            self.pending = false;
            self.pending_end = None;
        }
        StepResult { accepted: true, cancel_pending, effects }
    }
}
