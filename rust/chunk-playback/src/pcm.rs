mod queue;

pub use queue::{Clock, Span};
use queue::{Queue, Ring, frames};

const FRAME: usize = 4;
const RATE: f64 = 44100.0;
const CAPACITY: usize = 5 * RATE as usize * FRAME;
const LOW: usize = 2 * RATE as usize * FRAME;

#[derive(Clone, Copy, Debug)]
struct Retry {
    wait: f64,
    opened: f64,
}

impl Default for Retry {
    fn default() -> Self {
        Self { wait: 2.0, opened: f64::NEG_INFINITY }
    }
}

impl Retry {
    fn due(&mut self, now: f64) -> bool {
        if now - self.opened >= self.wait {
            self.wait = (self.wait * 2.0).min(60.0);
            true
        } else {
            false
        }
    }

    fn hurry(&mut self) {
        self.wait = 1.0;
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Event {
    Setup,
    Render { requested: usize, writable: usize, time: Option<f64> },
    Silent,
    Start,
    Play { output: bool, silent: bool },
    Running,
    Pause { output: bool },
    Stop { output: bool },
    Idle,
    Speed(f64),
    Retimed(f64),
    Volume(f32),
    Opened { now: f64, started: bool },
    Restarted(bool),
    Retry(f64),
    Changed { silent: bool, stopped_at: Option<f64> },
    Lost { wait: bool },
    Silence { output: bool },
    Flush,
    Begin,
    End,
    Request,
    Samples { bytes: usize, index: Option<i64>, tapping: bool },
    Enqueue { bytes: usize, index: i64 },
    Skip,
    Finished,
    Prime(i64),
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Action {
    #[default]
    None,
    Time,
    Open,
    Restart,
    Close,
    Schedule,
    Stop,
    Speed,
    Try,
    Missed,
    Replace,
    Wait,
    Silence,
    Read,
    Copy,
    Feed,
    RestartTap,
    Prime,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Order {
    pub action: Action,
    pub clock: Clock,
    pub hold: Option<f64>,
    pub low: bool,
    pub span: Span,
    pub sample: i64,
    pub end: i64,
    pub rate: f64,
    pub volume: f32,
    pub delay: f64,
}

pub struct Renderer {
    queue: Queue,
    rate: f64,
    volume: f32,
    active: bool,
    started: bool,
    retry: Retry,
    source: bool,
    reading: usize,
    activation: i64,
    restart: bool,
}

impl Renderer {
    pub fn new(rate: f64, volume: f32) -> Self {
        Self {
            queue: Queue::default(),
            rate,
            volume,
            active: false,
            started: false,
            retry: Retry::default(),
            source: false,
            reading: 0,
            activation: -1,
            restart: true,
        }
    }

    pub fn step(&mut self, event: Event, overflow: usize) -> Order {
        let q = &mut self.queue;
        let mut out = Order::default();
        match event {
            Event::Setup => out.span.count = CAPACITY,
            Event::Render { requested, writable, time } => match q.render(requested, writable, time, LOW) {
                Some(render) => {
                    out.span = render.span;
                    out.clock = render.clock;
                    out.hold = render.hold;
                    out.low = render.low;
                }
                None => out.action = Action::Time,
            },
            Event::Silent => q.silent |= q.playing && q.anchored,
            Event::Start => {
                if !self.active {
                    self.active = true;
                    out.action = Action::Open;
                }
            }
            Event::Play { output, silent } => {
                if !(self.active && (output || silent)) {
                    self.active = true;
                    out.action = Action::Open;
                } else if output && !self.started {
                    out.action = Action::Restart;
                }
            }
            Event::Running => {
                q.playing = true;
                out.clock = q.clock_after_end(overflow);
            }
            Event::Pause { output } | Event::Stop { output } => {
                if matches!(event, Event::Stop { .. }) {
                    if !self.active {
                        return out;
                    }
                    self.active = false;
                    self.started = false;
                    if output {
                        q.ring = Ring::default();
                    }
                    out.action = Action::Close;
                } else if output && self.started {
                    out.action = Action::Schedule;
                    out.delay = 3.0;
                }
                if !output {
                    self.retry = Retry::default();
                }
                q.playing = false;
                q.anchored = false;
                out.clock = Clock::Pause;
            }
            Event::Idle => {
                if !q.playing && self.started {
                    out.action = Action::Stop;
                    self.started = false;
                }
            }
            Event::Speed(rate) => {
                if rate != self.rate {
                    out.action = Action::Speed;
                }
            }
            Event::Retimed(rate) => {
                self.rate = rate;
                q.anchored = false;
                out.clock = q.clock_after_end(overflow);
            }
            Event::Volume(volume) => self.volume = volume,
            Event::Opened { now, started } => {
                self.started = started;
                self.retry.opened = now;
            }
            Event::Restarted(started) => self.started = started,
            Event::Retry(now) => {
                if self.retry.due(now) {
                    out.action = Action::Try;
                }
            }
            Event::Changed { silent, stopped_at } => {
                if self.active {
                    self.retry.hurry();
                    out.action = if silent {
                        Action::Missed
                    } else if self.started && stopped_at.is_some_and(|now| !self.retry.due(now)) {
                        Action::Wait
                    } else {
                        Action::Replace
                    };
                }
            }
            Event::Lost { wait } => {
                self.started = false;
                self.active = q.playing;
                if q.playing {
                    if q.ring.used != 0 {
                        out.clock = Clock::Pause;
                    }
                    q.anchored = false;
                    if !wait {
                        out.action = Action::Open;
                    }
                }
            }
            Event::Silence { output } => {
                if !output {
                    if q.playing {
                        out.action = Action::Silence;
                        out.delay = 0.1;
                    } else {
                        self.retry = Retry::default();
                    }
                }
            }
            Event::Flush => {
                self.restart = true;
                q.reset();
                out.clock = if self.started && !q.playing { Clock::ResetPaused } else { Clock::Reset };
            }
            Event::Begin => {
                self.source = true;
                q.finished = false;
            }
            Event::End | Event::Finished => {
                self.source = false;
                self.reading = 0;
                if matches!(event, Event::Finished) {
                    q.finished = true;
                    out.clock = q.clock_after_end(overflow);
                }
            }
            Event::Request => {
                let (span, room) = q.request(overflow, self.source);
                if span.count != 0 {
                    out.action = Action::Copy;
                    out.span = span;
                } else if room != 0 && self.source && self.reading == 0 {
                    self.reading = room;
                    out.action = Action::Read;
                }
            }
            Event::Samples { bytes, index, tapping } => {
                out.sample = index.unwrap_or(q.end);
                out.span.count = bytes.min(self.reading);
                out.end = out.sample.saturating_add(frames(out.span.count));
                if tapping {
                    out.action = if self.restart { Action::RestartTap } else { Action::Feed };
                    self.restart = false;
                }
            }
            Event::Enqueue { bytes, index } => {
                out.span = q.append(bytes, self.reading, index);
                self.reading = 0;
            }
            Event::Skip => self.reading = 0,
            Event::Prime(activation) => {
                if self.activation != activation {
                    self.activation = activation;
                    self.restart = q.ring.used == 0 && overflow == 0;
                    out.action = Action::Prime;
                    out.span = q.snapshot();
                    out.sample = q.start();
                    out.end = q.end;
                }
            }
        }
        out.rate = self.rate;
        out.volume = self.volume;
        out
    }
}

impl Renderer {
    pub fn store(&self) -> [u64; 12] {
        let q = &self.queue;
        let flags = [
            q.playing,
            q.anchored,
            q.silent,
            q.finished,
            q.notified,
            self.active,
            self.started,
            self.source,
            self.restart,
        ];
        let bits = flags.iter().rev().fold(0, |acc, &flag| (acc << 1) | u64::from(flag));
        [
            q.ring.head as u64,
            q.ring.used as u64,
            q.end as u64,
            q.overflow_end as u64,
            u64::from(q.tick),
            bits,
            self.rate.to_bits(),
            u64::from(self.volume.to_bits()),
            self.retry.wait.to_bits(),
            self.retry.opened.to_bits(),
            self.reading as u64,
            self.activation as u64,
        ]
    }

    pub fn restore(words: [u64; 12]) -> Option<Self> {
        let [head, used, end, overflow, tick, bits, rate, volume, wait, opened, reading, activation] = words;
        if head >= CAPACITY as u64 || used > CAPACITY as u64 || tick >= 1000 || reading > CAPACITY as u64 {
            return None;
        }
        let flag = |i: u32| bits & (1_u64 << i) != 0;
        Some(Self {
            queue: Queue {
                ring: Ring { head: head as usize, used: used as usize },
                end: end as i64,
                overflow_end: overflow as i64,
                tick: tick as u16,
                playing: flag(0),
                anchored: flag(1),
                silent: flag(2),
                finished: flag(3),
                notified: flag(4),
            },
            active: flag(5),
            started: flag(6),
            source: flag(7),
            restart: flag(8),
            rate: f64::from_bits(rate),
            volume: f32::from_bits(u32::try_from(volume).ok()?),
            retry: Retry { wait: f64::from_bits(wait), opened: f64::from_bits(opened) },
            reading: reading as usize,
            activation: activation as i64,
        })
    }
}

#[cfg(test)]
mod tests;
