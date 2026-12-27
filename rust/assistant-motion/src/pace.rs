const CALM_RATE: f64 = 40.0;
const SETTLE: f64 = 0.3;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Pace {
    #[default]
    Full,
    Calm,
    Paused,
}

impl Pace {
    pub fn select(calm: bool, active: bool) -> Self {
        match (calm, active) {
            (false, _) => Self::Full,
            (true, true) => Self::Calm,
            (true, false) => Self::Paused,
        }
    }

    pub fn interval(self, display_rate: i64) -> Option<f64> {
        let frame = 1.0 / display_rate.max(1) as f64;
        match self {
            Self::Full => Some(frame),
            Self::Calm => Some(frame * divisor(display_rate) as f64),
            Self::Paused => None,
        }
    }
}

pub fn display_rate(maximum_frames_per_second: Option<i64>) -> i64 {
    maximum_frames_per_second.unwrap_or(60).clamp(60, 120)
}

fn divisor(display_rate: i64) -> i64 {
    ((display_rate.max(1) as f64 / CALM_RATE).ceil() as i64).max(1)
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Pacer {
    pace: Pace,
    calm_since: Option<f64>,
}

impl Pacer {
    pub fn pace(&self) -> Pace {
        self.pace
    }

    pub fn wake(&mut self) -> bool {
        self.calm_since = None;
        std::mem::replace(&mut self.pace, Pace::Full) != Pace::Full
    }

    pub fn update(&mut self, calm: bool, active: bool, now: f64) -> Option<Pace> {
        let wanted = if calm {
            let since = *self.calm_since.get_or_insert(now);
            if self.pace == Pace::Full && now - since < SETTLE { Pace::Full } else { Pace::select(true, active) }
        } else {
            self.calm_since = None;
            Pace::Full
        };
        (wanted != self.pace).then(|| {
            self.pace = wanted;
            wanted
        })
    }
}
