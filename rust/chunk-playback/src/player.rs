use crate::{Part, Selection, for_seek, order, playable_buffer, playback_parts, should_buffer};
use std::cmp::Ordering::Less;

const END_TOLERANCE: f64 = 0.1;
const TAIL: f64 = 0.5;
const STATUS_INTERVAL: f64 = 1.0 / 10.0;
const FIRST_BACKOFF: f64 = 1.0 / 60.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct File {
    pub id: u64,
    pub part: Part,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum EndAction {
    #[default]
    Stop,
    Act,
    Loop,
    LoopWithoutSound,
}
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Look {
    pub now: f64,
    pub time: f64,
    pub rate: f64,
    pub end: EndAction,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Event {
    Continue { done: bool },
    Start,
    Tick,
    Part(File),
    Parts { duration: Option<f64>, start_not_before: Option<f64> },
    Play,
    Pause,
    Toggle,
    Sleep,
    Seek { to: f64, play: Option<bool> },
    Settled { seek: u64 },
    Rate(f64),
    Volume(f32),
    SoundFound(bool),
    DataAvailable,
    FramePresented,
    VideoStarved { enqueued: bool },
    AudioStarved { enqueued: bool },
    Fail { seek: u64 },
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(u64)]
pub enum Kind {
    #[default]
    Rest,
    Timer,
    FrameShown,
    AttachSound,
    DetachSound,
    Report,
    SetRate,
    Reader,
    Load,
    RequestVideo,
    RequestSound,
    Status,
    Seeked,
    EndReached,
    EndAction,
    Halt,
    SeekSource,
    Reload,
    FrameSent,
    Fail,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Order {
    pub kind: Kind,
    pub id: u64,
    pub is_on: bool,
    pub is_buffering: bool,
    pub time: f64,
    pub rate: f64,
    pub volume: f32,
    pub since: f64,
    pub duration: f64,
}

impl Order {
    fn new(kind: Kind) -> Self {
        Self { kind, ..Self::default() }
    }

    fn on(kind: Kind, is_on: bool) -> Self {
        Self { is_on, ..Self::new(kind) }
    }

    fn at(kind: Kind, id: u64, time: f64) -> Self {
        Self { id, time, ..Self::new(kind) }
    }

    fn with_time(self, time: Option<f64>) -> Self {
        Self { is_on: time.is_some(), time: time.unwrap_or(0.0), ..self }
    }
}

#[derive(Clone, Copy, Debug)]
enum Work {
    Call,
    Timer,
    Update,
    FrameAnswer,
    Sound,
    SoundAnswer,
    Position,
    Parts { timestamp: f64 },
    Readers { timestamp: f64, duration: f64 },
    ReaderAt(usize),
    Buffer { timestamp: f64, duration: f64 },
    Requests { now: f64, sound: bool },
    SoundRequest { now: f64 },
    Status { timestamp: f64, duration: f64, buffering: bool, now: f64 },
    Seeked,
    End { timestamp: f64, duration: f64 },
    EndBranch { short: bool },
    SeekTo { to: f64, play: Option<bool> },
    SeekSource { at: f64 },
    Reload { seek: u64, at: f64 },
    FailReport,
    FailStatus { timestamp: f64 },
    Give(Order),
}

#[derive(Clone, Copy, Debug, Default)]
struct Requests {
    active: bool,
    not_before: f64,
    backoff: f64,
}

impl Requests {
    fn rearm(&mut self) {
        (self.not_before, self.backoff) = (0.0, 0.0);
    }

    fn starve(&mut self, enqueued: bool, now: f64) {
        self.active = false;
        self.backoff = match enqueued {
            true => 0.0,
            false if self.backoff <= 0.0 => FIRST_BACKOFF,
            false => (self.backoff * 2.0).min(1.0),
        };
        self.not_before = now + self.backoff;
    }

    fn start(&mut self, now: f64) -> bool {
        let starts = !self.active && now >= self.not_before;
        self.active |= starts;
        starts
    }
}

#[derive(Debug, Default)]
pub struct Player {
    works: Vec<Work>,
    incoming: Vec<File>,
    files: Vec<(u64, usize)>,
    parts: Vec<Part>,
    duration: Option<f64>,
    start_not_before: Option<f64>,
    minimum: f64,
    selection: Option<Selection>,
    readers: Vec<(u64, f64)>,
    readers_sound: Option<bool>,
    playing: bool,
    failed: bool,
    sought: bool,
    source_sought: bool,
    started_since_seek: bool,
    notifies_seek: bool,
    stopped_at_end: bool,
    rate: f64,
    volume: f32,
    sound: bool,
    has_sound: Option<bool>,
    sound_attached: bool,
    seek: u64,
    seek_timestamp: f64,
    pending_seek: Option<f64>,
    pending_frame: Option<f64>,
    pending_start: Option<f64>,
    presenting: bool,
    clock_rate: f64,
    stop_again_at: f64,
    video: Requests,
    audio: Requests,
    shown: Option<(Order, f64)>,
    fast: Option<bool>,
}

fn finite(value: f64) -> Option<f64> {
    value.is_finite().then_some(value)
}

impl Player {
    #[must_use]
    pub fn new(minimum: f64, sound: bool, rate: f64, volume: f32) -> Self {
        Self { minimum, rate, volume, sound, ..Self::default() }
    }

    pub fn step(&mut self, event: Event, look: Look) -> Order {
        let done = match event {
            Event::Continue { done } => done,
            event => {
                self.works.push(Work::Call);
                self.take(event, look);
                false
            }
        };
        while let Some(work) = self.works.pop() {
            if matches!(work, Work::Call) {
                break;
            }
            if let Some(order) = self.run(work, done, look) {
                return order;
            }
        }
        Order::default()
    }

    fn take(&mut self, event: Event, look: Look) {
        match event {
            Event::Start => self.works.push(Work::Timer),
            Event::Tick => self.works.push(Work::Update),
            Event::Part(file) => self.incoming.push(file),
            Event::Parts { duration, start_not_before } => {
                self.place_parts();
                (self.duration, self.start_not_before) = (duration, start_not_before);
                self.selection = None;
                self.refresh();
            }
            Event::Toggle if !self.failed && self.playing => {
                self.playing = false;
                self.refresh();
            }
            Event::Play | Event::Toggle if !self.failed => self.play(look.time),
            Event::Pause => self.pause(),
            Event::Sleep if self.sound && self.playing => self.pause(),
            Event::Seek { to, play } => self.works.push(Work::SeekTo { to, play }),
            Event::Settled { seek } if seek == self.seek => {
                self.pending_seek = None;
                self.works.push(Work::Update);
            }
            Event::Rate(rate) => {
                self.rate = rate;
                self.refresh();
            }
            Event::Volume(volume) => self.volume = volume,
            Event::SoundFound(found) => {
                let changed = (self.has_sound == Some(true)) != found;
                self.has_sound = Some(found);
                if changed {
                    self.refresh();
                }
            }
            Event::DataAvailable => self.refresh(),
            Event::FramePresented => {
                self.presenting = true;
                self.works.extend([Work::Update, Work::Give(Order::new(Kind::FrameSent))]);
            }
            Event::VideoStarved { enqueued } => self.video.starve(enqueued, look.now),
            Event::AudioStarved { enqueued } => self.audio.starve(enqueued, look.now),
            Event::Fail { seek } if seek == self.seek && !self.failed => self.fail(),
            _ => {}
        }
    }

    fn place_parts(&mut self) {
        let files = std::mem::take(&mut self.incoming);
        let parts: Vec<Part> = files.iter().map(|file| file.part).collect();
        let order = order(&parts).unwrap_or_else(|| (0..parts.len()).collect());
        self.parts = order.iter().map(|&index| parts[index]).collect();
        self.files = order.iter().map(|&place| (files[place].id, place)).collect();
    }

    fn refresh(&mut self) {
        self.rearm();
        self.works.push(Work::Update);
    }

    fn rearm(&mut self) {
        self.video.rearm();
        self.audio.rearm();
    }

    fn play(&mut self, time: f64) {
        let position = self.pending_seek.unwrap_or(time);
        let paused_at_end = !self.playing && self.duration.and_then(finite).is_some_and(|duration| {
            duration > END_TOLERANCE && position >= duration - END_TOLERANCE
        });
        if self.stopped_at_end || paused_at_end {
            self.works.push(Work::SeekTo { to: 0.0, play: Some(true) });
            return;
        }
        self.playing = true;
        self.refresh();
    }

    fn pause(&mut self) {
        self.playing = false;
        self.works.push(Work::Update);
    }

    fn fail(&mut self) {
        self.failed = true;
        self.seek += 1;
        self.playing = false;
        self.pending_seek = None;
        self.pending_frame = None;
        self.pending_start = None;
        self.presenting = false;
        self.notifies_seek = false;
        self.clock_rate = 0.0;
        self.video.active = false;
        self.audio.active = false;
        self.fast = None;
        self.selection = None;
        self.readers.clear();
        self.readers_sound = None;
        self.works.extend([Work::FailReport, Work::Give(self.request(Kind::Fail))]);
    }

    fn run(&mut self, work: Work, done: bool, look: Look) -> Option<Order> {
        match work {
            Work::Call => None,
            Work::Give(order) => Some(order),
            Work::Timer => self.timer(),
            Work::Update => {
                if self.failed {
                    return None;
                }
                self.works.extend([Work::Timer, Work::Sound]);
                if !self.presenting {
                    return None;
                }
                self.works.push(Work::FrameAnswer);
                Some(Order::new(Kind::FrameShown))
            }
            Work::FrameAnswer => {
                if done {
                    self.pending_frame = None;
                    self.presenting = false;
                    self.video.active = false;
                    self.rearm();
                }
                None
            }
            Work::Sound => self.attach_sound(),
            Work::SoundAnswer => {
                self.sound_attached = done;
                if done {
                    self.rearm();
                } else {
                    self.has_sound = Some(false);
                }
                None
            }
            Work::Position => {
                if !self.sought {
                    self.works.push(Work::SeekTo { to: 0.0, play: None });
                    return None;
                }
                let timestamp = finite(self.pending_seek.unwrap_or(look.time)).unwrap_or(0.0);
                self.works.push(Work::Parts { timestamp });
                Some(self.report(timestamp))
            }
            Work::Parts { timestamp } => self.select(timestamp),
            Work::Readers { timestamp, duration } => {
                self.update_readers(timestamp, duration);
                None
            }
            Work::ReaderAt(index) => {
                let &(id, _) = self.readers.get(index)?;
                self.works.push(Work::ReaderAt(index + 1));
                let chosen = &self.selection.as_ref()?.parts;
                let mut files = chosen.iter().map(|part| self.files[part.index]);
                files.find(|file| file.0 == id).map(|(_, place)| Order { id: place as u64, ..Order::new(Kind::Reader) })
            }
            Work::Buffer { timestamp, duration } => self.buffer(timestamp, duration, look),
            Work::Requests { now, sound } => {
                if self.selection.as_ref().is_some_and(|selection| selection.parts.is_empty()) {
                    return None;
                }
                if sound {
                    self.works.push(Work::SoundRequest { now });
                }
                let starts = self.video.start(now);
                starts.then(|| self.request(Kind::RequestVideo).with_time(self.pending_frame))
            }
            Work::SoundRequest { now } => {
                let starts = self.sound_attached && self.audio.start(now);
                starts.then(|| self.request(Kind::RequestSound))
            }
            Work::Status { timestamp, duration, buffering, now } => {
                self.status(timestamp, duration, buffering, now, look)
            }
            Work::Seeked => std::mem::take(&mut self.notifies_seek).then(|| Order::new(Kind::Seeked)),
            Work::End { timestamp, duration } => {
                let ends =
                    self.playing && duration > 0.0 && timestamp >= duration - END_TOLERANCE && !self.stopped_at_end;
                ends.then(|| {
                    self.works.push(Work::EndBranch { short: duration <= END_TOLERANCE });
                    Order::new(Kind::EndReached)
                })
            }
            Work::EndBranch { short } => {
                self.works.push(Work::Give(Order::new(Kind::EndAction)));
                if short || matches!(look.end, EndAction::Stop | EndAction::Act) {
                    self.stopped_at_end = true;
                    self.pause();
                } else {
                    self.sound &= look.end != EndAction::LoopWithoutSound;
                    self.works.push(Work::SeekTo { to: 0.0, play: Some(true) });
                }
                None
            }
            Work::SeekTo { to, play } => self.seek_to(to, play, look),
            Work::SeekSource { at } => {
                self.source_sought = true;
                Some(Order::at(Kind::SeekSource, self.seek, self.source_position(at)))
            }
            Work::Reload { seek, at } => Some(Order::at(Kind::Reload, seek, at)),
            Work::FailReport => {
                self.works.push(Work::FailStatus { timestamp: look.time });
                Some(self.report(look.time))
            }
            Work::FailStatus { timestamp } => Some(self.state(timestamp, self.duration.unwrap_or(0.0), 0.0, false)),
        }
    }

    fn source_position(&self, position: f64) -> f64 {
        if self.pending_frame.is_some() && self.duration == Some(position) && position.is_finite() && position > 0.0 {
            position.next_down()
        } else {
            position
        }
    }

    fn report(&self, position: f64) -> Order {
        Order { time: self.source_position(position), since: self.seek_timestamp, ..Order::on(Kind::Report, self.playing) }
    }

    fn request(&self, kind: Kind) -> Order {
        Order { id: self.seek, ..Order::new(kind) }
    }

    fn state(&self, time: f64, duration: f64, since: f64, is_buffering: bool) -> Order {
        Order {
            id: self.seek,
            is_on: self.playing,
            is_buffering,
            time,
            rate: self.rate,
            volume: self.volume,
            since,
            duration,
            ..Order::new(Kind::Status)
        }
    }

    fn timer(&mut self) -> Option<Order> {
        if self.failed {
            return None;
        }
        let waits_for_frame = self.pending_frame.is_some()
            && (self.presenting || self.selection.as_ref().is_none_or(|selection| !selection.parts.is_empty()));
        let fast = self.playing || self.pending_seek.is_some() || !self.sought || waits_for_frame;
        (self.fast.replace(fast) != Some(fast)).then(|| Order::on(Kind::Timer, fast))
    }

    fn attach_sound(&mut self) -> Option<Order> {
        self.works.push(Work::Position);
        match (self.sound && self.has_sound == Some(true), self.sound_attached) {
            (true, false) => {
                self.works.push(Work::SoundAnswer);
                Some(Order { volume: self.volume, ..Order::new(Kind::AttachSound) })
            }
            (false, true) => {
                self.sound_attached = false;
                self.audio.active = false;
                self.rearm();
                Some(Order::new(Kind::DetachSound))
            }
            _ => None,
        }
    }

    fn select(&mut self, timestamp: f64) -> Option<Order> {
        let duration = self.duration.and_then(finite).unwrap_or(0.0);
        let mut selection = playback_parts(&self.parts, timestamp, self.playing, self.selection.as_ref());
        if let Some(target) = self.pending_frame {
            selection = for_seek(selection, target, duration);
        }
        let is_empty = selection.parts.is_empty();
        self.selection = Some(selection);
        self.works.push(Work::Readers { timestamp, duration });
        let target = self.pending_start.filter(|_| is_empty)?;
        let part = self.parts.iter().find(|part| target >= part.start - 0.2 && target < part.end)?;
        Some(Order { rate: self.clock_rate, ..Order::new(Kind::SetRate) }.with_time(Some(part.start)))
    }

    fn update_readers(&mut self, timestamp: f64, duration: f64) {
        let changed = self.choose_readers();
        if self.pending_seek.is_some() {
            self.readers_sound = None;
            return;
        }
        self.works.push(Work::Buffer { timestamp, duration });
        if changed {
            self.works.extend([Work::Give(Order::on(Kind::Load, self.sound)), Work::ReaderAt(0)]);
        }
    }

    fn choose_readers(&mut self) -> bool {
        let chosen = self.selection.as_ref().map_or(&[][..], |selection| &selection.parts);
        let files = &self.files;
        let same = self.readers.iter().map(|reader| reader.0).eq(chosen.iter().map(|part| files[part.index].0));
        if same
            && self.readers_sound == Some(self.sound)
            && (!self.sound || self.has_sound.is_some() || chosen.is_empty())
        {
            return false;
        }
        self.readers_sound = Some(self.sound);
        if !same {
            self.readers.retain(|reader| chosen.iter().any(|part| files[part.index].0 == reader.0));
            for part in chosen {
                let id = files[part.index].0;
                if self.readers.iter().all(|reader| reader.0 != id) {
                    let start = self.parts[part.index].start;
                    let before = self.readers.iter().rposition(|&(_, other)| start.partial_cmp(&other) != Some(Less));
                    self.readers.insert(before.map_or(0, |place| place + 1), (id, start));
                }
            }
        }
        true
    }

    fn buffer(&mut self, timestamp: f64, duration: f64, look: Look) -> Option<Order> {
        let playable = playable_buffer(&self.parts, timestamp);
        let buffering = playable.end.is_none_or(|end| end < duration - TAIL)
            && should_buffer(
                playable.duration,
                self.minimum,
                self.started_since_seek,
                self.start_not_before.filter(|_| self.playing),
                || look.now,
            );
        let short = duration > 0.0 && duration <= END_TOLERANCE;
        let waits_for_frame = self.pending_frame.is_some();
        let runs = self.playing && !buffering && !waits_for_frame && !short;
        let rate = if runs { self.rate } else { 0.0 };
        if !buffering {
            self.pending_start = None;
        }
        let now = look.now;
        self.works.push(Work::Status { timestamp, duration, buffering, now });
        let sound = rate != 0.0 || (self.playing && (short || waits_for_frame));
        if sound || waits_for_frame {
            self.works.push(Work::Requests { now, sound });
        }
        if self.clock_rate != rate {
            self.started_since_seek |= rate != 0.0;
            self.clock_rate = rate;
            self.stop_again_at = 0.0;
            return Some(Order { rate, ..Order::new(Kind::SetRate) });
        }
        if rate == 0.0 && look.rate != 0.0 && now >= self.stop_again_at {
            self.stop_again_at = now + 1.0;
            return Some(Order::new(Kind::SetRate));
        }
        None
    }

    fn status(&mut self, timestamp: f64, duration: f64, buffering: bool, now: f64, look: Look) -> Option<Order> {
        let is_buffering = buffering || self.pending_frame.is_some();
        let status = self.state(timestamp, duration, if self.playing { look.now } else { 0.0 }, is_buffering);
        self.works.extend([Work::End { timestamp, duration }, Work::Seeked]);
        let emits = self.shown.is_none_or(|(last, at)| {
            let same = Order { since: last.since, time: last.time, ..status } == last;
            !same || if self.playing { now - at >= STATUS_INTERVAL } else { timestamp != last.time }
        });
        emits.then(|| {
            self.shown = Some((status, now));
            status
        })
    }

    fn seek_to(&mut self, to: f64, play: Option<bool>, look: Look) -> Option<Order> {
        if self.failed {
            return None;
        }
        self.sought = true;
        self.playing = play.unwrap_or(self.playing);
        self.notifies_seek = true;
        if self.pending_seek.unwrap_or(look.time) == to {
            self.refresh();
            if self.source_sought {
                return None;
            }
            self.source_sought = true;
            self.pending_frame = Some(to);
            return Some(Order::at(Kind::SeekSource, self.seek, self.source_position(to)));
        }
        self.seek += 1;
        self.started_since_seek = false;
        self.seek_timestamp = to;
        self.stopped_at_end = false;
        self.pending_seek = Some(to);
        self.pending_frame = Some(to);
        self.presenting = false;
        self.pending_start = Some(to);
        self.clock_rate = 0.0;
        self.video.active = false;
        self.audio.active = false;
        self.works.extend([Work::Reload { seek: self.seek, at: to }, Work::SeekSource { at: to }]);
        self.refresh();
        Some(Order::at(Kind::Halt, self.seek, to))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Selected;

    const DONE: Event = Event::Continue { done: true };

    fn look(now: f64, time: f64) -> Look {
        Look { now, time, ..Look::default() }
    }

    fn all(player: &mut Player, event: Event, look: Look) -> Vec<Order> {
        let mut orders = vec![player.step(event, look)];
        while orders.last().is_some_and(|order| order.kind != Kind::Rest) {
            orders.push(player.step(DONE, look));
        }
        orders.pop();
        orders
    }

    fn kinds(orders: &[Order]) -> Vec<Kind> {
        orders.iter().map(|order| order.kind).collect()
    }

    fn find(orders: &[Order], kind: Kind) -> Option<Order> {
        orders.iter().copied().find(|order| order.kind == kind)
    }

    fn show(player: &mut Player, parts: &[(u64, f64, f64)], duration: f64, look: Look) -> Vec<Order> {
        for &(id, start, end) in parts {
            let part = Part { start, clipped_start: None, end };
            assert!(all(player, Event::Part(File { id, part }), look).is_empty());
        }
        all(player, Event::Parts { duration: Some(duration), start_not_before: None }, look)
    }

    fn playing(duration: f64) -> Player {
        let mut player = Player::new(1.0, false, 1.0, 1.0);
        all(&mut player, Event::Start, look(0.0, 0.0));
        show(&mut player, &[(1, 0.0, duration)], duration, look(0.0, 0.0));
        all(&mut player, Event::Play, look(0.0, 0.0));
        all(&mut player, Event::FramePresented, look(0.0, 0.0));
        player
    }

    #[test]
    fn the_first_update_seeks_to_the_start_and_waits_for_the_first_picture() {
        let mut player = Player::new(1.0, false, 1.0, 1.0);
        assert_eq!(all(&mut player, Event::Start, look(0.0, 0.0)), [Order::on(Kind::Timer, true)]);
        let orders = show(&mut player, &[(7, 2.0, 4.0), (5, 0.0, 2.0)], 4.0, look(0.0, 0.0));
        let expected =
            [Kind::SeekSource, Kind::Report, Kind::Reader, Kind::Load, Kind::RequestVideo, Kind::Status, Kind::Seeked];
        assert_eq!(kinds(&orders), expected);
        assert_eq!(orders[2].id, 1);
        assert_eq!((orders[4].is_on, orders[4].time), (true, 0.0));
        assert!(orders[5].is_buffering && !orders[5].is_on);
        let orders = all(&mut player, Event::FramePresented, look(0.5, 0.0));
        assert_eq!(kinds(&orders), [Kind::FrameSent, Kind::FrameShown, Kind::Report, Kind::Status, Kind::Timer]);
        assert!(!orders[3].is_buffering && !orders[4].is_on);
    }

    #[test]
    fn playback_waits_for_the_time_the_source_named_and_a_pause_does_not() {
        for (sets_off, now, waits) in [(true, 64.9, true), (true, 65.0, false), (false, 64.9, false)] {
            let mut player = Player::new(1.0, false, 1.0, 1.0);
            show(&mut player, &[(1, 0.0, 9.0)], 30.0, look(0.0, 0.0));
            let part = Part { start: 0.0, clipped_start: None, end: 9.0 };
            all(&mut player, Event::Part(File { id: 1, part }), look(0.0, 0.0));
            all(&mut player, Event::Parts { duration: Some(30.0), start_not_before: Some(65.0) }, look(0.0, 0.0));
            all(&mut player, Event::FramePresented, look(0.0, 0.0));
            let orders = all(&mut player, if sets_off { Event::Play } else { Event::Tick }, look(now, 0.0));
            assert_eq!(player.shown.is_some_and(|(status, _)| status.is_buffering), waits, "{sets_off} {now}");
            let starts = find(&orders, Kind::SetRate).is_some_and(|order| order.rate == 1.0);
            assert_eq!(starts, sets_off && !waits, "{sets_off} {now}");
        }
    }

    #[test]
    fn a_paused_seek_to_the_end_requests_the_last_segment() {
        let mut player = Player::new(1.0, true, 1.0, 1.0);
        let start = look(0.0, 0.0);
        show(&mut player, &[(1, 0.0, 5.0)], 300.0, start);
        all(&mut player, Event::FramePresented, start);
        let end = look(1.0, 300.0);
        let orders = all(&mut player, Event::Seek { to: 300.0, play: None }, start);
        assert_eq!(find(&orders, Kind::Halt).unwrap().time, 300.0);
        for kind in [Kind::SeekSource, Kind::Report] {
            assert!((295.0..300.0).contains(&find(&orders, kind).unwrap().time));
        }
        for event in [Event::Settled { seek: 1 }, Event::Tick] {
            let orders = all(&mut player, event, end);
            assert!((295.0..300.0).contains(&find(&orders, Kind::Report).unwrap().time));
        }
        let loaded = show(&mut player, &[(2, 295.0, 300.0)], 300.0, end);
        assert_eq!(find(&loaded, Kind::RequestVideo).unwrap().time, 300.0);
        let shown = all(&mut player, Event::FramePresented, end);
        let status = find(&shown, Kind::Status).unwrap();
        assert_eq!((status.time, status.is_on, status.is_buffering), (300.0, false, false));
        let back = all(&mut player, Event::Seek { to: 150.0, play: None }, end);
        assert_eq!(find(&back, Kind::SeekSource).unwrap().time, 150.0);
    }

    #[test]
    fn a_seek_clears_the_queues_first_and_settles_only_for_its_own_id() {
        let mut player = playing(30.0);
        let orders = all(&mut player, Event::Seek { to: 7.0, play: Some(false) }, look(1.0, 0.5));
        assert_eq!(kinds(&orders), [Kind::Halt, Kind::Report, Kind::SeekSource, Kind::Reload]);
        assert!(orders.iter().all(|order| order.time == 7.0));
        assert!(orders.iter().all(|order| order.kind == Kind::Report || order.id == 1));
        assert!(all(&mut player, Event::Settled { seek: 0 }, look(1.0, 7.0)).is_empty());
        let orders = all(&mut player, Event::Settled { seek: 1 }, look(1.0, 7.0));
        let request = find(&orders, Kind::RequestVideo).expect("the picture of the seek");
        assert_eq!((request.id, request.is_on, request.time), (1, true, 7.0));
        assert!(find(&orders, Kind::Seeked).is_some());
    }

    #[test]
    fn a_seek_from_inside_the_report_is_finished_before_the_one_around_it() {
        let mut player = playing(30.0);
        let now = look(1.0, 0.5);
        assert_eq!(player.step(Event::Seek { to: 7.0, play: None }, now).kind, Kind::Halt);
        assert_eq!(player.step(DONE, now).kind, Kind::Report);
        let inner = all(&mut player, Event::Seek { to: 9.0, play: None }, now);
        assert_eq!(kinds(&inner), [Kind::Halt, Kind::Report, Kind::SeekSource, Kind::Reload]);
        let mut rest = Vec::new();
        loop {
            let order = player.step(DONE, now);
            if order.kind == Kind::Rest {
                break;
            }
            rest.push(order);
        }
        assert_eq!(rest, [Order::at(Kind::SeekSource, 2, 7.0), Order::at(Kind::Reload, 1, 7.0)]);
        assert_eq!(player.pending_seek, Some(9.0));
    }

    #[test]
    fn a_status_is_sent_ten_times_a_second_while_playing_and_on_every_change() {
        let mut player = playing(30.0);
        let sent = |player: &mut Player, now, time| {
            find(&all(player, Event::Tick, Look { rate: 1.0, ..look(now, time) }), Kind::Status)
        };
        assert!(sent(&mut player, 1.0, 1.0).is_some());
        assert!(sent(&mut player, 1.05, 1.05).is_none());
        assert!(sent(&mut player, 1.125, 1.125).is_some_and(|status| status.is_on && status.since == 1.125));
        assert!(all(&mut player, Event::Volume(0.5), look(1.13, 1.13)).is_empty());
        assert!(sent(&mut player, 1.14, 1.14).is_some_and(|status| status.volume == 0.5));
        let orders = all(&mut player, Event::Pause, look(1.15, 1.15));
        let status = find(&orders, Kind::Status).expect("the pause");
        assert_eq!((status.is_on, status.is_buffering, status.since), (false, false, 0.0));
        assert_eq!(find(&orders, Kind::SetRate), Some(Order::new(Kind::SetRate)));
        assert!(sent(&mut player, 9.0, 1.15).is_none());
        assert!(sent(&mut player, 9.1, 1.2).is_some());
    }

    #[test]
    fn scrubbing_after_playback_ends_preserves_the_new_position() {
        for event in [Event::Play, Event::Toggle] {
            let mut player = Player::new(1.0, false, 1.0, 1.0);
            let start = Look { end: EndAction::Act, ..look(0.0, 0.0) };
            all(&mut player, Event::Start, start);
            show(&mut player, &[], 30.0, start);
            let mut ended = all(&mut player, Event::Seek { to: 30.0, play: Some(true) }, start);
            let end = Look { end: EndAction::Act, ..look(1.0, 30.0) };
            ended.extend(all(&mut player, Event::Settled { seek: 1 }, end));
            assert_eq!(ended.iter().filter(|o| o.kind == Kind::EndAction).count(), 1);
            let mut orders = all(&mut player, Event::Seek { to: 5.0, play: Some(false) }, look(1.0, 30.0));
            orders.extend(all(&mut player, event, look(1.0, 5.0)));
            let seeks = orders.iter().filter(|o| o.kind == Kind::SeekSource).map(|o| o.time);
            assert!(seeks.eq([5.0]));
            assert_eq!(orders.iter().find(|o| o.kind == Kind::Report && o.is_on).unwrap().time, 5.0);
            all(&mut player, Event::Pause, look(1.0, 5.0));
        }
    }

    #[test]
    fn timecode_and_first_seek_before_parts_arrive() {
        for (waiting, play) in [(true, true), (false, true), (true, false)] {
            let mut player = Player::new(1.0, play, 1.0, 1.0);
            let start = look(0.0, 0.0);
            all(&mut player, Event::Start, start);
            if !waiting {
                show(&mut player, &[], 30.0, start);
                all(&mut player, Event::Seek { to: 4.0, play: Some(false) }, start);
            }
            let mut orders = all(&mut player, Event::Seek { to: 7.0, play: Some(play) }, start);
            let at = look(0.0, 7.0);
            if waiting {
                orders.extend(show(&mut player, &[], 30.0, at));
            }
            let seeks = orders.iter().filter(|o| o.kind == Kind::SeekSource);
            assert!(seeks.clone().map(|o| o.time).eq([7.0]));
            let reports = orders.iter().filter(|o| o.kind == Kind::Report);
            if play {
                let mut playing = reports.filter(|o| o.is_on);
                assert_eq!(playing.next().unwrap().time, 7.0);
                assert!(playing.all(|o| o.time == 7.0));
            } else {
                assert!(seeks.map(|o| o.id).eq([1]));
                let last = reports.last().unwrap();
                assert_eq!((last.since, last.time), (7.0, 7.0));
            }
            all(&mut player, Event::Pause, at);
        }
    }

    #[test]
    fn one_play_after_a_paused_seek_to_the_end_restarts_the_video() {
        for event in [Event::Play, Event::Toggle] {
            for target in [60.0, 60.0 - 1.0 / 30.0] {
                let mut player = playing(60.0);
                let before = look(1.0, 10.0);
                all(&mut player, Event::Pause, before);
                all(&mut player, Event::Seek { to: target, play: None }, before);
                let at = look(2.0, target);
                all(&mut player, Event::Settled { seek: 1 }, at);
                all(&mut player, Event::FramePresented, at);
                let orders = all(&mut player, event, at);
                assert_eq!(find(&orders, Kind::SeekSource).map(|order| order.time), Some(0.0));
                assert!(find(&orders, Kind::EndAction).is_none());
                assert!(all(&mut player, Event::Play, at).iter().all(|order| order.kind != Kind::Halt));
            }
        }
        let mut player = playing(60.0);
        let before = look(1.0, 59.8);
        all(&mut player, Event::Pause, before);
        let resumed = all(&mut player, Event::Play, before);
        assert_eq!(find(&resumed, Kind::SetRate).unwrap().rate, 1.0);
        assert!(find(&resumed, Kind::SeekSource).is_none());
    }

    #[test]
    fn the_end_stops_acts_or_starts_over() {
        for (end, stops, keeps_sound) in [
            (EndAction::Stop, true, true),
            (EndAction::Act, true, true),
            (EndAction::Loop, false, true),
            (EndAction::LoopWithoutSound, false, false),
        ] {
            let mut player = playing(5.0);
            player.sound = true;
            let orders = all(&mut player, Event::Tick, Look { rate: 1.0, end, ..look(5.0, 4.95) });
            let reached = orders.iter().position(|order| order.kind == Kind::EndReached).expect("the end");
            assert_eq!(orders.iter().filter(|order| order.kind == Kind::EndAction).count(), 1);
            let after = kinds(&orders[reached..]);
            assert_eq!(after.contains(&Kind::Halt), !stops, "{end:?}");
            assert_eq!((player.playing, player.stopped_at_end), (!stops, stops), "{end:?}");
            assert_eq!(player.sound, keeps_sound, "{end:?}");
            let orders = all(&mut player, Event::Play, look(6.0, 4.95));
            assert_eq!(find(&orders, Kind::Halt).is_some(), stops, "{end:?}");
        }
    }

    #[test]
    fn a_video_shorter_than_the_end_zone_never_starts_over() {
        let mut player = playing(0.05);
        let end = EndAction::LoopWithoutSound;
        player.sound = true;
        player.stopped_at_end = false;
        player.playing = true;
        let orders = all(&mut player, Event::Tick, Look { end, ..look(1.0, 0.0) });
        assert!(find(&orders, Kind::Halt).is_none() && find(&orders, Kind::EndAction).is_some());
        assert!(player.stopped_at_end && player.sound && !player.playing);
    }

    #[test]
    fn an_empty_queue_is_asked_again_later_and_later_until_data_comes() {
        let mut requests = Requests { active: true, ..Requests::default() };
        for delay in [1.0 / 60.0, 1.0 / 30.0, 1.0 / 15.0, 2.0 / 15.0, 4.0 / 15.0, 8.0 / 15.0, 1.0, 1.0] {
            requests.starve(false, 0.0);
            assert!((requests.not_before - delay).abs() < 1e-12);
            assert!(!requests.start(delay - 1e-9));
            assert!(requests.start(delay + 1e-9) && !requests.start(delay + 1.0));
        }
        requests.starve(true, 3.0);
        assert!(requests.start(3.0));
        requests.starve(false, 3.0);
        assert!(!requests.start(3.0));
        requests.rearm();
        assert!(requests.start(3.0));
    }

    #[test]
    fn a_failure_ends_everything_and_says_so_once() {
        let mut player = playing(30.0);
        assert!(all(&mut player, Event::Fail { seek: 5 }, look(1.0, 2.0)).is_empty());
        let orders = all(&mut player, Event::Fail { seek: 0 }, look(1.0, 2.0));
        assert_eq!(kinds(&orders), [Kind::Fail, Kind::Report, Kind::Status]);
        assert!(!orders[1].is_on && !orders[2].is_on && !orders[2].is_buffering);
        assert_eq!((orders[2].id, orders[2].time, orders[2].duration), (1, 2.0, 30.0));
        let events = [
            Event::Play,
            Event::Toggle,
            Event::Pause,
            Event::Tick,
            Event::DataAvailable,
            Event::SoundFound(true),
            Event::Rate(2.0),
            Event::Seek { to: 3.0, play: Some(true) },
            Event::Fail { seek: 1 },
        ];
        for event in events {
            assert!(all(&mut player, event, look(2.0, 2.0)).is_empty(), "{event:?}");
        }
    }

    #[test]
    fn sleep_pauses_only_a_player_with_sound() {
        let mut player = playing(30.0);
        assert!(all(&mut player, Event::Sleep, look(1.0, 1.0)).is_empty());
        player.sound = true;
        assert!(!all(&mut player, Event::Sleep, look(1.0, 1.0)).is_empty());
        assert!(!player.playing);
    }

    #[test]
    fn sound_is_attached_when_found_and_given_up_when_the_system_has_none() {
        let mut player = playing(30.0);
        player.sound = true;
        let orders = all(&mut player, Event::SoundFound(true), look(1.0, 1.0));
        assert_eq!(find(&orders, Kind::AttachSound).map(|order| order.volume), Some(1.0));
        assert!(find(&orders, Kind::RequestSound).is_some());
        player.sound = false;
        let orders = all(&mut player, Event::Tick, look(2.0, 2.0));
        assert!(find(&orders, Kind::DetachSound).is_some() && find(&orders, Kind::RequestSound).is_none());
        player.sound = true;
        assert_eq!(player.step(Event::Tick, look(3.0, 3.0)).kind, Kind::AttachSound);
        let order = player.step(Event::Continue { done: false }, look(3.0, 3.0));
        assert_eq!((order.kind, player.has_sound, player.sound_attached), (Kind::Report, Some(false), false));
    }

    #[test]
    fn readers_change_with_the_files_and_with_the_answer_about_sound() {
        struct Readers(Player);
        impl Readers {
            fn update(&mut self, chosen: &[u64], sound: bool, has_sound: Option<bool>) -> bool {
                let starts = chosen.iter().map(|&id| if id == 1 { 0.0 } else { 2.0 });
                self.0.parts = starts.map(|start| Part { start, clipped_start: None, end: start + 2.0 }).collect();
                self.0.files = chosen.iter().enumerate().map(|(place, &id)| (id, place)).collect();
                let parts = (0..chosen.len()).map(|index| Selected { index, clipped_start: None }).collect();
                let (valid_from, valid_until) = (0.0, f64::INFINITY);
                self.0.selection = Some(Selection { parts, end: None, is_playing: false, valid_from, valid_until });
                (self.0.sound, self.0.has_sound) = (sound, has_sound);
                self.0.choose_readers()
            }

            fn ids(&self) -> Vec<u64> {
                self.0.readers.iter().map(|reader| reader.0).collect()
            }
        }
        let steps: [(&[u64], bool, Option<bool>, bool); 10] = [
            (&[1], false, Some(false), true),
            (&[1], false, Some(false), false),
            (&[1, 2], false, Some(false), true),
            (&[1, 2], false, Some(false), false),
            (&[1, 2], true, None, true),
            (&[1, 2], true, None, true),
            (&[1, 2], true, Some(true), false),
            (&[1, 3], true, Some(true), true),
            (&[3], true, Some(true), true),
            (&[3], false, Some(true), true),
        ];
        let mut readers = Readers(Player::default());
        for (chosen, sound, has_sound, changed) in steps {
            assert_eq!(readers.update(chosen, sound, has_sound), changed, "{chosen:?} {sound} {has_sound:?}");
            assert_eq!(readers.ids(), chosen);
        }
        assert!(readers.update(&[2, 1, 2], false, Some(true)));
        assert_eq!(readers.ids(), [1, 2]);
        assert!(readers.update(&[], false, Some(true)) && readers.ids().is_empty());
        let steps: [(&[u64], Option<bool>, bool); 8] = [
            (&[], None, true),
            (&[], None, false),
            (&[1], None, true),
            (&[1], None, true),
            (&[1], Some(false), false),
            (&[2], Some(false), true),
            (&[2], Some(false), false),
            (&[], Some(false), true),
        ];
        let mut readers = Readers(Player::default());
        for (chosen, has_sound, changed) in steps {
            assert_eq!(readers.update(chosen, true, has_sound), changed, "{chosen:?} {has_sound:?}");
        }
        readers.0.readers_sound = None;
        assert!(readers.update(&[], true, Some(false)) && !readers.update(&[], true, Some(false)));
    }
}
