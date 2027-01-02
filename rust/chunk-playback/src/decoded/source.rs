use super::queue::{Frame, Queue, Status, Track};

#[derive(Clone, Copy, Debug)]
pub enum Reply {
    Opened { duration: f64 },
    Missing,
    Sought,
    Busy,
    Frame(Frame),
    End,
    Failed,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Request {
    #[default]
    None,
    Open,
    Seek,
    Read,
}

#[derive(Debug, Default)]
pub struct Decode {
    pub audio: Request,
    pub video: Request,
    pub delay: f64,
}

impl Decode {
    fn request(&mut self, track: Track) -> &mut Request {
        match track {
            Track::Audio => &mut self.audio,
            Track::Video => &mut self.video,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum State {
    Opening,
    Seeking,
    First,
    Reading,
    Idle,
}

pub(super) struct Stream {
    pub queue: Queue,
    state: State,
    start: Option<f64>,
    attempts: u32,
    requested: f64,
}

impl Stream {
    fn new(track: Track, target: f64) -> Self {
        Self { queue: Queue::new(track, 0.0), state: State::Opening, start: None, attempts: 0, requested: target }
    }

    fn pump(&mut self, decode: &mut Decode) {
        if self.state == State::Idle && self.queue.can_read(self.requested) {
            self.state = State::Reading;
            *decode.request(self.queue.track) = Request::Read;
        }
    }

    fn poll(&mut self, now: f64, first: bool, decode: &mut Decode) -> Status {
        let (status, request) = self.queue.poll(now, first);
        if let Some(until) = request {
            self.requested = self.requested.max(until);
        }
        self.pump(decode);
        status
    }

    pub fn take(&mut self, decode: &mut Decode) -> Transfer {
        if let Some(slot) = self.queue.take() {
            self.pump(decode);
            Transfer::Slot(slot)
        } else if self.queue.ended() {
            Transfer::Finished
        } else {
            Transfer::None
        }
    }

    fn retry(&mut self, decode: &mut Decode) -> bool {
        let request = match self.state {
            State::Opening if self.attempts < 100 => Request::Open,
            State::Reading | State::First => Request::Read,
            _ => return false,
        };
        let limit = if request == Request::Open { 0.100 } else { 0.032 };
        decode.delay = (0.002 * f64::from(1 << self.attempts.min(6))).min(limit);
        self.attempts = self.attempts.saturating_add(1);
        *decode.request(self.queue.track) = request;
        true
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Transfer {
    #[default]
    None,
    Slot(usize),
    Reset,
    Finished,
}

pub(super) enum Change {
    Pending,
    Progress,
    Failed,
}

#[derive(Default)]
pub(super) struct Source {
    pub audio: Option<Stream>,
    pub video: Option<Stream>,
    pub target: f64,
}

impl Source {
    pub fn open(to: f64, audio: bool, video: bool, decode: &mut Decode) -> Self {
        let target = (to.max(0.0) * 1_000_000.0).round() / 1_000_000.0;
        let mut open = |track| {
            *decode.request(track) = Request::Open;
            Stream::new(track, target)
        };
        Self { audio: (audio || !video).then(|| open(Track::Audio)), video: video.then(|| open(Track::Video)), target }
    }

    pub fn stream(&mut self, track: Track) -> &mut Option<Stream> {
        match track {
            Track::Audio => &mut self.audio,
            Track::Video => &mut self.video,
        }
    }

    pub fn reply(&mut self, track: Track, reply: Reply, decode: &mut Decode, transfer: &mut Transfer) -> Change {
        let target = self.target;
        let stream = self.stream(track);
        let Some(s) = stream else { return Change::Pending };
        if matches!(reply, Reply::Busy) {
            return if s.retry(decode) { Change::Pending } else { Change::Failed };
        }
        let request = decode.request(track);
        match (s.state, reply) {
            (State::Opening, Reply::Missing) => *stream = None,
            (State::Opening, Reply::Opened { duration }) => {
                s.queue.duration = duration;
                s.attempts = 0;
                if target > 0.0 {
                    s.state = State::Seeking;
                    *request = Request::Seek;
                } else {
                    s.state = State::First;
                    *request = Request::Read;
                }
                return Change::Pending;
            }
            (State::Seeking, Reply::Sought) => {
                s.state = State::First;
                *request = Request::Read;
                return Change::Pending;
            }
            (State::First | State::Reading, Reply::Frame(frame)) => {
                s.attempts = 0;
                if s.state == State::First {
                    s.start = frame.seek_time(track, target);
                    if s.start.is_none() {
                        *request = Request::Read;
                        return Change::Pending;
                    }
                } else if frame.end <= target {
                    *request = Request::Read;
                    return Change::Pending;
                }
                let Some(slot) = s.queue.push(frame) else { return Change::Failed };
                *transfer = Transfer::Slot(slot);
                s.state = State::Idle;
            }
            (State::First | State::Reading, Reply::End) => {
                s.queue.finish();
                s.state = State::Idle;
            }
            _ => return Change::Failed,
        }
        Change::Progress
    }

    pub fn ready(&self) -> bool {
        self.audio.iter().chain(&self.video).all(|s| s.state == State::Idle)
    }

    pub fn start(&self) -> f64 {
        let video = self.video.as_ref().and_then(|s| s.start);
        let audio = self.audio.as_ref().and_then(|s| s.start);
        match (video, audio) {
            (Some(v), Some(a)) if self.target == 0.0 => a.min(v),
            _ => video.or(audio).unwrap_or(self.target),
        }
    }

    pub fn duration(&self) -> f64 {
        self.video.iter().chain(&self.audio).fold(0.0_f64, |end, s| end.max(s.queue.duration))
    }

    pub fn poll(&mut self, time: f64, first: bool, decode: &mut Decode) -> (Option<Status>, Option<Status>) {
        let video = self.video.as_mut().map(|s| s.poll(time, first, decode));
        let audio = self.audio.as_mut().map(|s| s.poll(time, first, decode));
        (video, audio)
    }
}
