mod queue;
mod source;

use crate::player::EndAction;
use queue::{Status, limiting};
use source::{Change, Source};

pub use queue::{Frame, Track};
pub use source::{Decode, Reply, Request, Transfer};

#[derive(Clone, Copy, Debug)]
pub enum Event {
    Play,
    Pause,
    Toggle,
    Visible(bool),
    Sleep,
    Seek { to: f64, play: Option<bool> },
    Sound(bool),
    PlayOnceWithSound,
    Rate(f64),
    Volume(f32),
    Tick,
    Decoded { generation: u64, track: Track, reply: Reply },
    Flushed { generation: u64 },
    Take { generation: u64, track: Track },
    Finish { generation: u64 },
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Action {
    #[default]
    None,
    Open,
    StartAndOpen,
    AudioClock,
    VideoClock,
    Tick,
    Begin,
    Failed,
    OpenFailed,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Report {
    #[default]
    None,
    Paused,
    Playing,
    Waiting,
    WaitingToPlay,
    Failed,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum End {
    #[default]
    None,
    Act,
    Confirm,
}

#[derive(Debug, Default)]
pub struct Order {
    pub generation: u64,
    pub seek_id: u64,
    pub action: Action,
    pub decode: Decode,
    pub transfer: Transfer,
    pub report: Report,
    pub end: End,
    pub position: f64,
    pub duration: f64,
    pub base_rate: f64,
    pub volume: f32,
    pub rate: f64,
    pub timer: Option<f64>,
    pub request_audio: bool,
    pub set_audio_rate: bool,
    pub show_video: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Empty,
    Opening,
    Flushing,
    Ready,
}

#[derive(PartialEq)]
enum Output {
    Closed,
    Started,
    Rate(f64),
}

impl Output {
    fn request(&mut self, rate: f64) -> bool {
        if *self == Self::Closed || *self == Self::Rate(rate) {
            return false;
        }
        *self = Self::Rate(rate);
        true
    }
}

pub struct Player {
    video: bool,
    auto_play: bool,
    sound: bool,
    base_rate: f64,
    volume: f32,
    phase: Phase,
    playing: bool,
    hidden: bool,
    stopped: bool,
    end_pending: bool,
    generation: u64,
    seek_id: u64,
    seeking_to: f64,
    duration: f64,
    source: Source,
    preroll: bool,
    audio_end: bool,
    output: Output,
}

impl Player {
    pub fn new(video: bool, auto_play: bool, sound: bool, base_rate: f64, volume: f32) -> Self {
        Self {
            video,
            auto_play,
            sound,
            base_rate,
            volume,
            phase: Phase::Empty,
            playing: false,
            hidden: false,
            stopped: false,
            end_pending: false,
            generation: 0,
            seek_id: 0,
            seeking_to: 0.0,
            duration: 0.0,
            source: Source::default(),
            preroll: false,
            audio_end: false,
            output: Output::Closed,
        }
    }

    pub fn step(&mut self, event: Event, time: f64, end: EndAction) -> Order {
        let mut order = Order::default();
        match event {
            Event::Play => self.play(true, false, &mut order),
            Event::Pause => self.play(false, false, &mut order),
            Event::Toggle => self.play(!self.playing, false, &mut order),
            Event::Sleep if self.sound => self.play(false, false, &mut order),
            Event::Visible(visible) if !self.sound => {
                let resume = self.auto_play || (self.phase != Phase::Empty && self.hidden);
                if visible && !self.playing && resume {
                    self.play(true, false, &mut order);
                } else if !visible && self.playing {
                    self.play(false, true, &mut order);
                }
            }
            Event::Seek { to, play } => {
                if play.is_some() {
                    self.hidden = false;
                }
                let play = play.unwrap_or(self.playing);
                if self.seeking() && self.seeking_to == to {
                    self.set_playing(play, &mut order);
                } else {
                    self.seek(to, play, &mut order);
                }
            }
            Event::PlayOnceWithSound if !self.sound => {
                self.sound = true;
                self.seek(0.0, true, &mut order);
            }
            Event::Sound(value) if value != self.sound => {
                self.sound = value;
                if self.seeking() {
                    self.duration = 0.0;
                    self.seek(self.seeking_to, self.playing, &mut order);
                } else if self.phase == Phase::Ready {
                    self.seek(time, self.playing, &mut order);
                }
            }
            Event::Rate(value) => {
                if self.seeking() && value != self.base_rate {
                    self.report_seek(&mut order);
                }
                self.base_rate = value;
                if self.phase == Phase::Ready {
                    order.action = Action::Tick;
                }
            }
            Event::Volume(value) => {
                if self.seeking() && value != self.volume {
                    self.report_seek(&mut order);
                }
                self.volume = value;
            }
            Event::Finish { generation } if generation == self.generation && self.end_pending => {
                self.end_pending = false;
                match end {
                    EndAction::Loop | EndAction::LoopWithoutSound if self.playing => {
                        if end == EndAction::LoopWithoutSound {
                            self.sound = false;
                        }
                        self.seek(0.0, true, &mut order);
                        order.end = End::Act;
                    }
                    EndAction::Act | EndAction::Stop => {
                        self.stopped = true;
                        self.play(false, false, &mut order);
                        if end == EndAction::Act {
                            order.end = End::Act;
                        }
                    }
                    _ => {}
                }
            }
            Event::Tick if self.phase == Phase::Ready => order.action = Action::Tick,
            Event::Decoded { generation, track, reply } if self.current(generation) => {
                self.decoded(track, reply, time, &mut order);
            }
            Event::Flushed { generation } if generation == self.generation && self.phase == Phase::Flushing => {
                self.phase = Phase::Ready;
                self.duration = self.source.duration();
                self.preroll = self.seek_id != 0;
                self.audio_end = false;
                order.action = Action::Begin;
            }
            Event::Take { generation, track } if generation == self.generation && self.phase == Phase::Ready => {
                if let Some(stream) = self.source.stream(track) {
                    order.transfer = if track == Track::Video && std::mem::take(&mut self.preroll) {
                        Transfer::Reset
                    } else {
                        stream.take(&mut order.decode)
                    };
                }
            }
            _ => {}
        }
        if matches!(order.action, Action::Tick | Action::Begin) {
            self.tick(time, end, &mut order);
        }
        match order.action {
            Action::StartAndOpen => self.output = Output::Started,
            Action::AudioClock if self.output == Output::Closed => self.output = Output::Started,
            Action::VideoClock => self.output = Output::Closed,
            Action::Tick | Action::Begin if self.source.audio.is_some() => {
                if order.action == Action::Begin {
                    self.output = Output::Started;
                }
                order.set_audio_rate = self.output.request(order.rate);
            }
            Action::Failed | Action::OpenFailed => {
                order.set_audio_rate = self.output.request(0.0);
                if order.action == Action::Failed {
                    self.output = Output::Closed;
                }
            }
            _ => {}
        }
        order.generation = self.generation;
        order.seek_id = self.seek_id;
        order.base_rate = self.base_rate;
        order.volume = self.volume;
        order.duration = self.duration;
        order
    }

    fn current(&self, generation: u64) -> bool {
        generation == self.generation && self.phase != Phase::Empty
    }

    fn seeking(&self) -> bool {
        matches!(self.phase, Phase::Opening | Phase::Flushing)
    }

    fn waiting(&self) -> Report {
        if self.playing { Report::WaitingToPlay } else { Report::Waiting }
    }

    fn report_seek(&self, order: &mut Order) {
        order.report = self.waiting();
        let at = self.seeking_to.max(0.0);
        order.position = if self.duration == 0.0 { at } else { at.min(self.duration) };
    }

    fn play(&mut self, play: bool, hidden: bool, order: &mut Order) {
        self.hidden = hidden;
        if play && (self.phase == Phase::Empty || self.stopped) {
            let start = self.phase == Phase::Empty && self.sound;
            self.seek(0.0, true, order);
            if start {
                order.action = Action::StartAndOpen;
            }
        } else if self.phase != Phase::Empty {
            self.set_playing(play, order);
        }
    }

    fn set_playing(&mut self, play: bool, order: &mut Order) {
        if self.playing != play {
            self.playing = play;
            if self.seeking() {
                self.report_seek(order);
            } else {
                order.action = Action::Tick;
            }
        }
    }

    fn seek(&mut self, to: f64, play: bool, order: &mut Order) {
        if matches!(self.phase, Phase::Ready | Phase::Flushing) && self.source.audio.is_some() {
            order.set_audio_rate = self.output.request(0.0);
        }
        if self.phase == Phase::Ready {
            self.seek_id += 1;
        } else if self.phase == Phase::Empty {
            self.duration = 0.0;
        }
        self.generation = self.generation.wrapping_add(1);
        self.seeking_to = to;
        self.playing = play;
        self.stopped = false;
        self.end_pending = false;
        self.phase = Phase::Opening;
        self.source = Source::open(to, self.sound, self.video, &mut order.decode);
        order.action = Action::Open;
        self.report_seek(order);
    }

    fn decoded(&mut self, track: Track, reply: Reply, time: f64, order: &mut Order) {
        match self.source.reply(track, reply, &mut order.decode, &mut order.transfer) {
            Change::Pending => {
                order.position = self.source.target;
                return;
            }
            Change::Progress if self.phase == Phase::Ready => {
                order.action = Action::Tick;
                return;
            }
            Change::Progress if !self.source.ready() => return,
            Change::Progress if self.source.audio.is_some() || self.source.video.is_some() => {
                order.position = self.source.start();
                if !self.sound {
                    self.source.audio = None;
                }
                order.action = if self.source.audio.is_some() { Action::AudioClock } else { Action::VideoClock };
                self.phase = Phase::Flushing;
                return;
            }
            _ => {}
        }
        order.report = Report::Failed;
        order.action = if self.phase == Phase::Opening { Action::OpenFailed } else { Action::Failed };
        order.position = match self.phase {
            Phase::Opening => self.seeking_to,
            Phase::Flushing => {
                self.duration = self.source.duration();
                self.source.start()
            }
            _ => time,
        }
        .max(0.0);
        self.end_pending = false;
        self.source = Source::default();
        self.phase = Phase::Empty;
        self.playing = false;
    }

    fn tick(&mut self, time: f64, end: EndAction, order: &mut Order) {
        self.end_pending = false;
        let first = order.action == Action::Begin;
        if first && !self.playing {
            order.action = Action::Tick;
        }
        let (video, audio) = self.source.poll(time, first, &mut order.decode);
        order.position = time.max(0.0).min(self.duration);
        order.show_video = self.source.video.as_ref().is_some_and(|s| s.queue.has_frames());
        let last = matches!(audio, Some(Status::Finished(_))) && !self.audio_end;
        self.audio_end |= last;
        order.request_audio = last || self.source.audio.as_ref().is_some_and(|s| s.queue.has_frames());

        let reached_end;
        let status = limiting(video, audio);
        match status {
            Some(Status::Waiting(_)) => {
                order.report = self.waiting();
                order.timer = Some(0.3);
                return;
            }
            Some(Status::Full(until) | Status::Finished(until)) if until.is_finite() => {
                let remaining = (until - time).max(0.0) / self.base_rate;
                reached_end = matches!(status, Some(Status::Finished(_))) && remaining <= 0.0;
                if self.playing && !reached_end {
                    order.rate = self.base_rate;
                    order.timer = Some(remaining);
                }
            }
            _ => {
                order.report = self.waiting();
                return;
            }
        }
        order.report = if order.rate == 0.0 { Report::Paused } else { Report::Playing };
        if reached_end && !self.stopped {
            self.end_pending = true;
            order.end = End::Confirm;
            if self.playing && end == EndAction::Loop {
                order.report = Report::Playing;
            }
        }
    }
}

#[cfg(test)]
mod tests;
