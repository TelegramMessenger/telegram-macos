#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u64)]
pub enum ReadAction {
    Idle,
    Read,
    Seek,
    Value,
    End,
    Failed,
    Accept,
    Retry,
    KeepValues,
    Waiting,
    Busy,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReadEvent {
    Start,
    Take,
    Seek,
    Close,
    Pump,
    Frame,
    End,
    Failed,
    Busy,
    Sought,
    Refused,
    Timer,
    Subscribe,
}

#[derive(Default, Clone, Debug)]
pub struct ReadQueue {
    pub generation: u64,
    pub attempt: i64,
    pub active: bool,
    pub pending: bool,
    pub ended: bool,
    pub failed: bool,
    pub seeking: bool,
    pub scheduled: bool,
    pub waiting: bool,
}

pub struct ReadBuffer {
    pub buffered: bool,
    pub capacity: i64,
    pub count: i64,
}

impl ReadQueue {
    fn reject(&mut self, b: &ReadBuffer) -> ReadAction {
        self.failed = true;
        self.waiting = false;
        if b.buffered { ReadAction::Failed } else { ReadAction::KeepValues }
    }

    fn pump(&mut self, b: &ReadBuffer, count: i64) -> ReadAction {
        use ReadAction::*;
        if self.pending || !self.active || self.failed {
            return Idle;
        }
        if self.seeking {
            self.seeking = false;
            self.pending = true;
            self.attempt = 0;
            return Seek;
        }
        let maximum = if b.buffered { 4 } else { 32 };
        if self.ended || self.scheduled || count >= b.capacity.clamp(1, maximum) {
            return Idle;
        }
        self.pending = true;
        Read
    }

    pub fn apply(&mut self, event: ReadEvent, seen: u64, b: &ReadBuffer, jitter: f64) -> (ReadAction, ReadAction, f64) {
        use ReadAction as A;
        use ReadEvent as E;
        let current = self.active && !self.failed && self.generation == seen;
        let mut count = b.count;
        let mut pump = false;
        let action = match event {
            E::Start | E::Pump => {
                if event == E::Start && (b.buffered || !self.failed) {
                    self.active = true;
                }
                pump = true;
                A::Idle
            }
            E::Take | E::Subscribe => {
                if event == E::Subscribe {
                    self.active = true;
                } else {
                    pump = true;
                }
                if count > 0 && (!b.buffered || !self.failed) {
                    count -= 1;
                    A::Value
                } else if self.failed {
                    A::Failed
                } else if self.ended {
                    A::End
                } else if event == E::Subscribe && self.waiting {
                    A::Busy
                } else {
                    self.waiting |= event == E::Subscribe;
                    pump = true;
                    A::Waiting
                }
            }
            E::Seek if (b.buffered && self.failed) || (!b.buffered && !self.active) => A::Idle,
            E::Seek | E::Close => {
                self.generation = self.generation.wrapping_add(1);
                self.attempt = 0;
                self.scheduled = false;
                self.seeking = event == E::Seek;
                self.failed = event == E::Close;
                if self.seeking {
                    self.active = true;
                    self.ended = false;
                } else {
                    self.waiting = false;
                    self.active &= b.buffered;
                }
                A::Accept
            }
            E::Timer if current && self.scheduled => {
                self.scheduled = false;
                A::Accept
            }
            E::Timer => A::Idle,
            E::Sought | E::Refused => {
                self.pending = false;
                match (current, event) {
                    (false, _) => A::Idle,
                    (true, E::Sought) => A::Accept,
                    _ => self.reject(b),
                }
            }
            E::Busy if current => {
                self.pending = false;
                self.scheduled = true;
                let initial = if b.buffered { 0.001 } else { 0.002 };
                let scaled = initial * f64::from(1u32 << self.attempt.clamp(0, 30));
                let jitter = if jitter.is_nan() { 0.0 } else { jitter.clamp(0.0, 1.0) };
                let delay = scaled.min(0.032) * (0.75 + 0.5 * jitter);
                self.attempt = self.attempt.saturating_add(1);
                return (A::Retry, A::Idle, delay);
            }
            E::Frame | E::End | E::Failed | E::Busy => {
                self.pending = false;
                self.attempt = 0;
                if !current {
                    pump = true;
                    A::Idle
                } else if event == E::Frame {
                    count += i64::from(!self.waiting);
                    self.waiting = false;
                    pump = true;
                    A::Value
                } else if event == E::End {
                    self.ended = true;
                    self.waiting = false;
                    A::End
                } else {
                    self.reject(b)
                }
            }
        };
        let work = if pump { self.pump(b, count) } else { A::Idle };
        (action, work, 0.0)
    }
}
