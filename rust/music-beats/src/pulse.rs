use std::f64::consts::PI;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Hit {
    pub since: f64,
    pub accent: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pulse {
    pub beat: f64,
    pub surge: f64,
    pub bass: f64,
    pub energy: f64,
    pub since: f64,
    pub accent: f64,
    pub step: f64,
    pub recent: [Option<Hit>; 3],
}

impl Pulse {
    pub(crate) fn new(bass: f64, energy: f64, hits: [Option<Hit>; 3], step: f64, period: f64) -> Pulse {
        let loud = 0.35 + 0.65 * energy;
        let recent = hits.map(|hit| hit.map(|hit| Hit { accent: hit.accent * loud, ..hit }));
        let silent = Pulse { beat: 0.0, surge: 0.0, bass, energy, since: 100.0, accent: 0.0, step: 0.0, recent };
        let Some(Hit { since, accent }) = recent[0] else { return silent };
        let tail = hits[1].map_or(0.0, |hit| shape(since + period) * hit.accent * loud);
        let phase = (since / period).clamp(0.0, 1.0);
        let push = (PI * (phase + 0.17 * (PI * phase).sin())).sin();
        Pulse {
            beat: (shape(since) * accent + tail).min(1.0),
            surge: push * push * accent,
            since,
            accent,
            step: step + phase,
            ..silent
        }
    }
}

fn shape(since: f64) -> f64 {
    let rise = (since / 0.08).min(1.0);
    rise * rise * (3.0 - 2.0 * rise) * (-(since - 0.08).max(0.0) / 0.28).exp()
}
