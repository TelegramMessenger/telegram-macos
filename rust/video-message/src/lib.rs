#![forbid(unsafe_code)]

use std::ops::Range;
use telegram_characters::is_same;

pub const LIMIT: f64 = 60.;
pub const SHORTEST: f64 = 0.5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Idle,
    Starting,
    Recording,
    Pausing,
    Paused,
    Stopping,
    Finished,
    Stopped,
    Failed,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Take {
    pub path: String,
    pub seconds: f64,
}

pub enum Event<'a> {
    Start,
    Restore(Vec<Take>),
    Ready,
    Prepared,
    Elapsed(f64),
    Ended(f64),
    Joined(i64, Option<Take>),
    Pause,
    Resume(&'a str),
    Trim(Range<f64>, &'a str),
    Stop,
    Cancel,
    DeviceLost,
    Failure,
}

#[derive(Debug, PartialEq)]
pub enum Effect {
    OpenCapture,
    CloseCapture,
    Begin(String),
    End,
    Join { id: i64, paths: Vec<String>, range: Option<Range<f64>>, path: String },
    AbandonJoin,
    Publish(Phase),
    NotStored { seconds: Option<f64>, sent: bool },
    Remove(Vec<String>),
}

#[derive(Clone, Copy, PartialEq)]
enum Writer {
    None,
    Preparing,
    EndWhenPrepared,
    Running,
    Ending,
}

#[derive(Clone, Copy)]
enum Join {
    None,
    Segments,
    Trim,
}

#[derive(Clone)]
pub struct Machine {
    phase: Phase,
    result: Option<Take>,
    files: Vec<String>,
    original: String,
    segments: Vec<Take>,
    current: f64,
    path: String,
    writer: Writer,
    join: Join,
    joins: i64,
    has_device: bool,
    is_open: bool,
    is_ready: bool,
    reached: bool,
    cut: bool,
}

impl Machine {
    pub fn new(path: &str) -> Self {
        Self {
            phase: Phase::Idle,
            result: None,
            files: vec![path.into()],
            original: path.into(),
            segments: Vec::new(),
            current: 0.,
            path: path.into(),
            writer: Writer::None,
            join: Join::None,
            joins: 0,
            has_device: true,
            is_open: false,
            is_ready: false,
            reached: false,
            cut: false,
        }
    }

    pub fn phase(&self) -> Phase {
        self.phase
    }
    pub fn result(&self) -> Option<&Take> {
        self.result.as_ref()
    }
    pub fn files(&self) -> &[String] {
        &self.files
    }
    pub fn segments(&self) -> &[Take] {
        &self.segments
    }
    pub fn completed(&self) -> f64 {
        self.segments.iter().fold(0., |sum, t| sum + t.seconds)
    }
    pub fn total(&self) -> f64 {
        self.completed() + self.current
    }
    pub fn original_take(&self) -> bool {
        is_same(&self.original, &self.path) && self.result.as_ref().is_none_or(|t| is_same(&self.original, &t.path))
    }
    pub fn is_ending(&self) -> bool {
        self.writer != Writer::None && matches!(self.phase, Phase::Pausing | Phase::Stopping)
    }
    pub fn trimming(&self) -> bool {
        matches!(self.join, Join::Trim)
    }
    pub fn unsent_files(&self) -> Vec<String> {
        let sent = (self.phase == Phase::Finished).then(|| self.result.as_ref().map(|t| t.path.as_str())).flatten();
        self.files.iter().filter(|path| sent.is_none_or(|sent| !is_same(path, sent))).cloned().collect()
    }
    pub fn ready_takes(&self) -> Vec<Take> {
        if self.completed() < SHORTEST {
            Vec::new()
        } else if let Some(result) = &self.result {
            vec![result.clone()]
        } else {
            self.segments.clone()
        }
    }

    pub fn handle(&mut self, event: Event) -> Vec<Effect> {
        use Event::*;
        use Phase::*;
        let mut out = Vec::new();
        match (event, self.phase) {
            (Start, Idle) => self.open(&mut out),
            (Restore(takes), Idle) if !takes.is_empty() && takes.iter().all(|t| t.seconds.is_finite() && t.seconds > 0.) => {
                self.phase = Pausing;
                self.files = takes.iter().map(|t| t.path.clone()).collect();
                self.segments = takes;
                self.reached = self.completed() >= LIMIT;
                self.compose(&mut out)
            }
            (Ready, Starting) => {
                self.is_ready = true;
                let path = self.path.clone();
                self.begin(path, &mut out)
            }
            (Ready, Pausing | Paused) => self.is_ready = true,
            (Pause, Starting) if !self.segments.is_empty() => {
                self.phase = Pausing;
                self.compose(&mut out)
            }
            (DeviceLost | Failure, Starting) if !self.segments.is_empty() => {
                self.has_device = false;
                self.phase = Pausing;
                self.compose(&mut out)
            }
            (Prepared, _) => match self.writer {
                Writer::Preparing => self.writer = Writer::Running,
                Writer::EndWhenPrepared => self.end(&mut out),
                _ => {}
            },
            (Elapsed(seconds), Recording) => {
                self.current = if seconds.is_finite() && seconds > 0. { seconds } else { 0. };
                if self.total() >= LIMIT {
                    self.reached = true;
                    self.pause(&mut out)
                }
            }
            (Pause, Recording) => self.pause(&mut out),
            (DeviceLost, Recording) => {
                self.has_device = false;
                self.pause(&mut out);
                if out.is_empty() {
                    self.discard(Failed, &mut out)
                }
            }
            (DeviceLost | Failure, Idle | Starting) => self.discard(Failed, &mut out),
            (DeviceLost, Pausing) => self.has_device = false,
            (DeviceLost | Failure, Paused) if self.has_device => {
                self.has_device = false;
                out.push(Effect::CloseCapture)
            }
            (Resume(path), Paused) if self.has_device && !self.reached => {
                self.join = Join::None;
                out.push(Effect::AbandonJoin);
                if let Some(take) = self.result.take()
                    && !self.segments.iter().any(|t| is_same(&t.path, &take.path))
                {
                    self.files.retain(|p| !is_same(p, &take.path));
                    out.push(Effect::Remove(vec![take.path]));
                }
                if self.is_ready {
                    self.begin(path.into(), &mut out)
                } else {
                    self.path = path.into();
                    self.open(&mut out)
                }
            }
            (Trim(range, path), Paused) => {
                if let Some(t) = &self.result
                    && range.start >= 0.
                    && range.start < range.end
                    && range.end <= t.seconds
                {
                    self.start_join(vec![t.path.clone()], Some(range), path.into(), &mut out)
                }
            }
            (Ended(seconds), _) if self.writer == Writer::Ending => {
                self.writer = Writer::None;
                if seconds.is_finite() && seconds > 0. {
                    self.segments.push(Take { path: self.path.clone(), seconds })
                } else if self.phase == Stopping && self.current > 0. {
                    self.cut = true;
                }
                self.current = 0.;
                match self.phase {
                    Stopping if self.completed() < SHORTEST => self.discard(Stopped, &mut out),
                    Stopping | Pausing => self.compose(&mut out),
                    _ => {}
                }
            }
            (Joined(id, take), _) if id == self.joins => self.joined(take, &mut out),
            (Stop, Idle | Starting | Recording | Pausing | Paused) => self.stop(&mut out),
            (Cancel, Finished) => self.result = None,
            (Cancel, phase) if !matches!(phase, Stopped | Failed) => self.discard(Stopped, &mut out),
            (Failure, Recording | Pausing | Stopping) => self.lose_segment(&mut out),
            _ => {}
        }
        out
    }

    fn enter(&mut self, phase: Phase, out: &mut Vec<Effect>) {
        self.phase = phase;
        out.push(Effect::Publish(phase))
    }

    fn open(&mut self, out: &mut Vec<Effect>) {
        self.enter(Phase::Starting, out);
        if !self.is_open {
            out.push(Effect::OpenCapture)
        }
        self.is_open = true
    }

    fn begin(&mut self, path: String, out: &mut Vec<Effect>) {
        self.writer = Writer::Preparing;
        self.path.clone_from(&path);
        self.current = 0.;
        if !self.files.iter().any(|p| is_same(p, &path)) {
            self.files.push(path.clone())
        }
        self.enter(Phase::Recording, out);
        out.push(Effect::Begin(path));
    }

    fn end(&mut self, out: &mut Vec<Effect>) {
        if self.writer == Writer::Preparing {
            self.writer = Writer::EndWhenPrepared
        } else {
            self.writer = Writer::Ending;
            out.push(Effect::End)
        }
    }

    fn pause(&mut self, out: &mut Vec<Effect>) {
        if self.writer == Writer::Preparing && self.segments.is_empty() {
            return;
        }
        self.phase = Phase::Pausing;
        self.end(out)
    }

    fn compose(&mut self, out: &mut Vec<Effect>) {
        match self.segments.as_slice() {
            [] => self.discard(Phase::Failed, out),
            [only] => self.settle(only.clone(), out),
            many => {
                let paths = many.iter().map(|t| t.path.clone()).collect();
                self.start_join(paths, None, format!("{}.joined{}.mp4", self.original, self.joins), out)
            }
        }
    }

    fn start_join(&mut self, paths: Vec<String>, range: Option<Range<f64>>, path: String, out: &mut Vec<Effect>) {
        self.joins += 1;
        self.join = if range.is_some() { Join::Trim } else { Join::Segments };
        self.files.push(path.clone());
        out.push(Effect::Join { id: self.joins, paths, range, path })
    }

    fn joined(&mut self, take: Option<Take>, out: &mut Vec<Effect>) {
        let valid = take.filter(|t| t.seconds.is_finite() && t.seconds > 0.);
        match std::mem::replace(&mut self.join, Join::None) {
            Join::None => {}
            Join::Segments => {
                if !self.is_open && valid.is_none() {
                    self.discard(Phase::Failed, out)
                } else if let Some(t) = valid {
                    self.settle(t, out)
                } else {
                    let longest = self.segments.iter().reduce(|a, b| if a.seconds < b.seconds { b } else { a });
                    if let Some(t) = longest.filter(|t| t.seconds >= SHORTEST) {
                        self.cut = true;
                        self.keep(t.clone(), out)
                    } else {
                        self.lose_all(out)
                    }
                }
            }
            Join::Trim => {
                if let Some(t) = valid {
                    let (kept, removed): (Vec<_>, Vec<_>) = std::mem::take(&mut self.files)
                        .into_iter()
                        .partition(|p| is_same(p, &t.path) || is_same(p, &self.original));
                    self.files = kept;
                    if !removed.is_empty() {
                        out.push(Effect::Remove(removed))
                    }
                    self.keep(t, out)
                }
            }
        }
    }

    fn keep(&mut self, take: Take, out: &mut Vec<Effect>) {
        self.segments.clear();
        self.segments.push(take.clone());
        self.reached = take.seconds >= LIMIT;
        self.settle(take, out)
    }

    fn settle(&mut self, take: Take, out: &mut Vec<Effect>) {
        let sent = self.phase == Phase::Stopping;
        self.enter(if sent { Phase::Finished } else { Phase::Paused }, out);
        if sent || !self.has_device {
            out.push(Effect::CloseCapture)
        }
        if self.cut {
            out.push(Effect::NotStored { seconds: Some(take.seconds), sent });
            self.cut = false
        }
        self.result = Some(take)
    }

    fn lose_segment(&mut self, out: &mut Vec<Effect>) {
        self.has_device = false;
        if matches!(self.join, Join::Segments) {
            return;
        }
        self.writer = Writer::None;
        self.current = 0.;
        self.cut = true;
        if self.completed() < SHORTEST {
            return self.lose_all(out);
        }
        if self.phase == Phase::Recording {
            self.phase = Phase::Pausing
        }
        self.compose(out)
    }

    fn lose_all(&mut self, out: &mut Vec<Effect>) {
        self.discard(Phase::Failed, out);
        out.push(Effect::NotStored { seconds: None, sent: false })
    }

    fn stop(&mut self, out: &mut Vec<Effect>) {
        let old = self.phase;
        self.enter(Phase::Stopping, out);
        if self.trimming() {
            self.join = Join::None
        }
        match old {
            Phase::Recording if self.total() >= SHORTEST => self.end(out),
            Phase::Pausing => {}
            Phase::Starting if self.completed() >= SHORTEST => self.compose(out),
            Phase::Paused if self.completed() >= SHORTEST => {
                out.push(Effect::AbandonJoin);
                if let Some(t) = self.result.take() { self.settle(t, out) } else { self.discard(Phase::Failed, out) }
            }
            _ => self.discard(Phase::Stopped, out),
        }
    }

    fn discard(&mut self, phase: Phase, out: &mut Vec<Effect>) {
        self.writer = Writer::None;
        self.join = Join::None;
        self.result = None;
        self.enter(phase, out);
        out.extend([Effect::AbandonJoin, Effect::CloseCapture])
    }
}
