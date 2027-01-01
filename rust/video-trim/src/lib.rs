#![forbid(unsafe_code)]

mod layout;
pub use layout::*;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Drag {
    Left(f64),
    Right(f64),
    Seek(f64),
    PendingRange(f64, f64),
    Range(f64, f64),
    PendingTrack,
    Track(f64),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Effect {
    BeginTrim,
    Trim { start: f64, end: f64, right: bool },
    EndTrim,
    BeginSeek,
    Seek(f64),
    EndSeek,
    SelectTrack,
    MoveTrack(f64),
}

#[derive(Debug, Clone)]
pub struct Timeline {
    pub width: f64,
    pub height: f64,
    pub collapsed: bool,
    pub story: bool,
    pub minimum: f64,
    pub maximum: Option<f64>,
    pub trimming: bool,
    pub movable: bool,
    pub duration: f64,
    pub start: f64,
    pub end: f64,
    pub position: f64,
    drag: Option<Drag>,
    enabled: bool,
}

impl Default for Timeline {
    fn default() -> Self {
        Self {
            width: 1.,
            height: 48.,
            collapsed: false,
            story: false,
            minimum: 1.,
            maximum: None,
            trimming: true,
            movable: false,
            duration: 0.,
            start: 0.,
            end: 0.,
            position: 0.,
            drag: None,
            enabled: true,
        }
    }
}

impl Timeline {
    pub fn update(&mut self, duration: f64, start: f64, end: f64, position: f64) {
        self.duration = duration;
        if self.drag.is_none() {
            self.start = start;
            self.end = end;
        }
        self.position = position;
    }

    pub fn set_enabled(&mut self, enabled: bool) {
        self.enabled = enabled;
        if !enabled {
            self.drag = None;
        }
    }

    pub fn drag(&self) -> Option<Drag> {
        self.drag
    }

    pub fn set_drag(&mut self, drag: Option<Drag>) {
        self.drag = drag;
    }

    fn trim(&self, right: bool) -> Effect {
        Effect::Trim {
            start: self.start,
            end: self.end,
            right,
        }
    }

    fn seek(&mut self, time: f64) -> Effect {
        self.position = self.end.min(self.start.max(time));
        Effect::Seek(self.position)
    }

    pub fn press(&mut self, x: f64) -> Vec<Effect> {
        if !self.enabled {
            return vec![];
        }
        if self.collapsed {
            if self.movable {
                self.drag = Some(Drag::PendingTrack);
                return vec![];
            }
            return vec![Effect::SelectTrack];
        }
        if self.duration <= 0. || self.track_width() <= 0. {
            return vec![];
        }
        let start = self.x(self.start);
        let end = self.x(self.end);
        let inside = x >= start - 2. && x <= end + 2.;
        let distance = (x - self.x(self.position)).abs();
        let handles = self.trimming && !(self.story && inside && distance <= 3.);
        let left = start - 12.;
        let on_left = handles && x >= left - 12. && x < left + 12. + 12.;
        let on_right = handles && x >= end - 12. && x < end + 12. + 12.;
        if on_left && (!on_right || (x - (left + 6.)).abs() <= (x - (end + 6.)).abs()) {
            self.drag = Some(Drag::Left(self.start));
        } else if on_right {
            self.drag = Some(Drag::Right(self.end));
        } else if inside {
            if self.story && self.trimming && distance > 8. {
                self.drag = Some(Drag::PendingRange(self.start, self.end));
                return vec![];
            }
            self.drag = Some(Drag::Seek(x));
            return vec![Effect::BeginSeek, self.seek(self.value(x))];
        } else {
            return vec![];
        }
        vec![Effect::BeginTrim]
    }

    pub fn move_by(&mut self, dx: f64) -> Vec<Effect> {
        let Some(drag) = self.drag else { return vec![] };
        let width = self.track_width();
        if !self.enabled || (!self.collapsed && (self.duration <= 0. || width <= 0.)) {
            return vec![];
        }
        let shift = dx
            * if width > 0. {
                self.duration / width
            } else {
                0.
            };
        let min = self.duration.min(self.minimum);
        let max = self
            .duration
            .min(min.max(self.maximum.unwrap_or(self.duration)));
        match drag {
            Drag::Left(value) => {
                let earliest = if self.story {
                    0.
                } else {
                    (self.end - max).max(0.)
                };
                self.start = (self.end - min).max(0.).min(earliest.max(value + shift));
                if self.story {
                    self.end = self.end.min(self.start + max);
                }
                vec![self.trim(false)]
            }
            Drag::Right(value) => {
                let latest = if self.story {
                    self.duration
                } else {
                    self.duration.min(self.start + max)
                };
                self.end = self
                    .duration
                    .min(self.start + min)
                    .max(latest.min(value + shift));
                if self.story {
                    self.start = self.start.max(self.end - max);
                }
                vec![self.trim(true)]
            }
            Drag::PendingRange(..) | Drag::PendingTrack if dx.abs() < 3. => vec![],
            Drag::PendingRange(a, b) | Drag::Range(a, b) => {
                self.drag = Some(Drag::Range(a, b));
                let length = b - a;
                self.start = (self.duration - length).max(0.).min((a + shift).max(0.));
                self.end = self.duration.min(self.start + length);
                if matches!(drag, Drag::PendingRange(..)) {
                    vec![Effect::BeginTrim, self.trim(false)]
                } else {
                    vec![self.trim(false)]
                }
            }
            Drag::Seek(origin) => vec![self.seek(self.value(origin + dx))],
            Drag::PendingTrack => {
                self.drag = Some(Drag::Track(dx));
                vec![Effect::BeginTrim, Effect::MoveTrack(dx)]
            }
            Drag::Track(last) => {
                self.drag = Some(Drag::Track(dx));
                vec![Effect::MoveTrack(dx - last)]
            }
        }
    }

    pub fn release(&mut self, x: f64) -> Vec<Effect> {
        let max = self.maximum.unwrap_or(self.duration);
        match self.drag.take() {
            Some(Drag::Left(origin))
                if self.start != origin && self.end <= max && self.x(self.start) - 12. <= 3. =>
            {
                self.start = 0.;
                vec![self.trim(false), Effect::EndTrim]
            }
            Some(Drag::Right(origin))
                if self.end != origin
                    && self.duration - self.start <= max
                    && 12. + self.track_width() - self.x(self.end) <= 3. =>
            {
                self.end = self.duration;
                vec![self.trim(true), Effect::EndTrim]
            }
            Some(Drag::PendingTrack) => vec![Effect::SelectTrack],
            Some(Drag::PendingRange(..)) => {
                vec![Effect::BeginSeek, self.seek(self.value(x)), Effect::EndSeek]
            }
            Some(Drag::Seek(_)) => vec![Effect::EndSeek],
            Some(_) => vec![Effect::EndTrim],
            None => vec![],
        }
    }

    pub fn step(&mut self, forward: bool) -> Vec<Effect> {
        if !self.enabled || self.collapsed || self.duration <= 0. {
            return vec![];
        }
        let delta = if forward { 0.25 } else { -0.25 };
        vec![
            Effect::BeginSeek,
            self.seek(self.position + delta),
            Effect::EndSeek,
        ]
    }

    pub fn activate(&self) -> Vec<Effect> {
        if self.enabled && self.collapsed {
            vec![Effect::SelectTrack]
        } else {
            vec![]
        }
    }
}
