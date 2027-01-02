const SLACK: f64 = 0.002;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Command {
    Load,
    Unload,
    Ready { duration: f64 },
    Ended,
    Failed,
    Play,
    Pause,
    End { at: f64 },
    Seek { to: f64, id: u64 },
    Sought { done: bool },
    Due,
    Volume(f32),
    Muted(bool),
    Mix(f32),
    Loop { start: f64, end: f64 },
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Status {
    Paused,
    Playing,
    Waiting,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Effect {
    Play,
    Pause,
    Move { to: f64 },
    Wake { after: f64 },
    Cancel,
    Report(Status),
    Answer { id: u64, done: bool },
    Refuse { id: u64 },
    Tick,
    End,
    Volume(f32),
}

#[derive(Clone, Copy)]
struct Seek {
    to: f64,
    id: u64,
}

#[derive(Default)]
struct Film {
    duration: Option<f64>,
    failed: bool,
    end: Option<f64>,
    rest: Option<f64>,
    running: Option<Seek>,
    waiting: Option<Seek>,
    mix: f32,
}

impl Film {
    fn is_seeking(&self) -> bool {
        self.running.is_some() || self.waiting.is_some()
    }
}

pub struct Player {
    film: Option<Film>,
    playing: bool,
    reported: Status,
    waking: bool,
    muted: bool,
    volume: f32,
    start: Option<f64>,
    time: f64,
    effects: Vec<Effect>,
}

impl Default for Player {
    fn default() -> Self {
        Self {
            film: None,
            playing: false,
            reported: Status::Paused,
            waking: false,
            muted: false,
            volume: 1.0,
            start: None,
            time: 0.0,
            effects: Vec::new(),
        }
    }
}

impl Player {
    pub fn is_playing(&self) -> bool {
        self.playing
    }

    pub fn is_running(&self) -> bool {
        self.playing && self.film.as_ref().is_some_and(|film| film.duration.is_some() && !film.is_seeking())
    }

    pub fn pinned(&self) -> Option<f64> {
        let film = self.film.as_ref()?;
        film.waiting.or(film.running).map(|seek| seek.to).or(film.rest)
    }

    pub fn duration(&self) -> Option<f64> {
        self.film.as_ref()?.duration
    }

    pub fn step(&mut self, command: Command, time: f64) -> &[Effect] {
        self.effects.clear();
        self.time = time;
        match command {
            Command::Load => {
                self.start = None;
                self.film = Some(Film { mix: 1.0, ..Film::default() });
                self.send_volume();
            }
            Command::Unload => self.unload(),
            Command::Ready { duration } => {
                if let Some(film) = &mut self.film {
                    film.duration = Some(duration);
                    self.start_seek();
                    self.run();
                }
            }
            Command::Ended => {
                if self.playing && self.film.as_ref().is_some_and(|film| !film.is_seeking()) {
                    self.finish(self.duration().unwrap_or(0.0));
                }
            }
            Command::Failed => self.fail(),
            Command::Play => self.play(),
            Command::Pause => self.pause(),
            Command::End { at } => self.set_end(at),
            Command::Seek { to, id } => self.seek(to, id),
            Command::Sought { done } => self.sought(done),
            Command::Due => self.due(),
            Command::Volume(volume) => {
                self.volume = volume;
                self.send_volume();
            }
            Command::Muted(muted) => {
                self.muted = muted;
                self.send_volume();
            }
            Command::Mix(mix) => {
                if let Some(film) = &mut self.film { film.mix = mix; }
                self.send_volume();
            }
            Command::Loop { start, end } => self.repeat(start, end),
        }
        &self.effects
    }

    fn current(&self) -> f64 {
        let time = self.pinned().unwrap_or(self.time);
        let time = if time.is_finite() { time.max(0.0) } else { 0.0 };
        time.min(self.duration().unwrap_or(f64::INFINITY))
    }

    fn unload(&mut self) {
        self.cancel();
        let Some(film) = self.film.take() else { return };
        self.report();
        for seek in [film.running, film.waiting].into_iter().flatten() {
            self.effects.push(Effect::Refuse { id: seek.id });
        }
    }

    fn fail(&mut self) {
        let Some(film) = &mut self.film else { return };
        let seeks = [film.running.take(), film.waiting.take()];
        film.failed = true;
        self.pause();
        for seek in seeks.into_iter().flatten() {
            self.effects.push(Effect::Answer { id: seek.id, done: false });
        }
    }

    fn play(&mut self) {
        if self.playing { return; }
        match &self.film {
            Some(film) => {
                let end = [film.duration, film.end].into_iter().flatten().reduce(f64::min);
                if film.failed || !film.is_seeking() && end.is_some_and(|end| self.current() >= end - SLACK) { return; }
            }
            None if self.start.is_some() => return,
            None => {}
        }
        self.playing = true;
        self.run();
        self.report();
        self.effects.push(Effect::Tick);
    }

    fn pause(&mut self) {
        if !self.playing { return; }
        self.playing = false;
        if self.film.is_some() { self.effects.push(Effect::Pause); }
        self.cancel();
        self.report();
        self.effects.push(Effect::Tick);
    }

    fn set_end(&mut self, at: f64) {
        let Some(film) = &mut self.film else { return };
        film.end = at.is_finite().then(|| at.max(0.0));
        film.rest = None;
        self.watch();
    }

    fn seek(&mut self, to: f64, id: u64) {
        let Some(film) = self.film.as_mut().filter(|film| to.is_finite() && !film.failed) else {
            self.effects.push(Effect::Refuse { id });
            return;
        };
        let earlier = film.waiting.replace(Seek { to: to.max(0.0), id });
        film.rest = None;
        self.cancel();
        if let Some(earlier) = earlier { self.effects.push(Effect::Refuse { id: earlier.id }); }
        self.report();
        self.start_seek();
    }

    fn start_seek(&mut self) {
        let Some(film) = &mut self.film else { return };
        let (Some(duration), None, Some(seek)) = (film.duration, film.running, film.waiting) else { return };
        (film.running, film.waiting) = (Some(seek), None);
        self.effects.extend([Effect::Pause, Effect::Move { to: seek.to.min(duration) }]);
    }

    fn sought(&mut self, done: bool) {
        let Some(film) = &mut self.film else { return };
        let Some(seek) = film.running.take() else { return };
        let is_last = film.waiting.is_none();
        self.start_seek();
        if is_last { self.run(); }
        self.effects.push(Effect::Answer { id: seek.id, done: done && is_last });
        if is_last { self.effects.push(Effect::Tick); }
    }

    fn run(&mut self) {
        if !self.is_running() { return; }
        if let Some(film) = &mut self.film { film.rest = None; }
        self.effects.push(Effect::Play);
        self.report();
        self.watch();
    }

    fn report(&mut self) {
        let status = match (self.playing, self.is_running()) {
            (false, _) => Status::Paused,
            (true, true) => Status::Playing,
            (true, false) => Status::Waiting,
        };
        if status == self.reported { return; }
        self.reported = status;
        self.effects.push(Effect::Report(status));
    }

    fn range_end(&self) -> Option<f64> {
        let film = self.film.as_ref().filter(|_| self.is_running())?;
        film.end.filter(|end| film.duration.is_some_and(|duration| *end < duration))
    }

    fn watch(&mut self) {
        self.cancel();
        let Some(end) = self.range_end() else { return };
        self.waking = true;
        self.effects.push(Effect::Wake { after: (end - self.current()).max(0.0) });
    }

    fn due(&mut self) {
        self.waking = false;
        let Some(end) = self.range_end() else { return };
        if end - self.current() > SLACK { self.watch() } else { self.finish(end) }
    }

    fn cancel(&mut self) {
        if std::mem::take(&mut self.waking) { self.effects.push(Effect::Cancel); }
    }

    fn finish(&mut self, end: f64) {
        if let Some(film) = &mut self.film { film.rest = Some(end); }
        self.pause();
        self.effects.push(Effect::End);
        if let Some(start) = self.start {
            self.seek(start, 0);
            self.play();
        }
    }

    fn repeat(&mut self, start: f64, end: f64) {
        if self.film.is_none() { return; }
        let has_range = start.is_finite() && end.is_finite() && end > start;
        let start = if has_range { start.max(0.0) } else { 0.0 };
        self.start = Some(start);
        self.set_end(if has_range { end } else { f64::INFINITY });
        if start > 0.0 { self.seek(start, 0); }
    }

    fn send_volume(&mut self) {
        let level = if self.muted { 0.0 } else { self.volume * self.film.as_ref().map_or(1.0, |film| film.mix) };
        if self.film.is_some() {
            self.effects.push(Effect::Volume(if level.is_finite() { level.clamp(0.0, 1.0) } else { 0.0 }));
        }
    }
}
