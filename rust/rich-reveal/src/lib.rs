#![forbid(unsafe_code)]

mod controller;

use controller::Controller;

const FRAME: f64 = 1.0 / 60.0;
const SAMPLE_EVERY: usize = 3;
const HORIZON: f64 = 10.0;
const DURATION_MULTIPLIER: f64 = 10.0;
const MOST_FRAMES: usize = 1_000_000;
const LARGEST_TIME: f64 = 1e12;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Keyframe {
    pub time: f64,
    pub count: i64,
}

/// A length that the text had at a time.
#[derive(Clone, Copy, Debug)]
pub struct Observation {
    pub time: f64,
    pub length: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct Stream<'a> {
    pub start: f64,
    pub initial_count: i64,
    pub initial_length: i64,
    pub observations: &'a [Observation],
    pub finalized: Option<Observation>,
    pub latest: i64,
    pub no_animate: bool,
}

/// How much of the text is shown at each time from `now` on, and whether the last keyframe shows all of a finished
/// text. `None` for a start or a `now` that no clock gives.
pub fn simulate(stream: &Stream, now: f64) -> Option<(Vec<Keyframe>, bool)> {
    if stream.no_animate {
        return Some((vec![Keyframe { time: 0.0, count: stream.latest }], true));
    }
    if !(stream.start.abs() <= LARGEST_TIME && now.abs() <= LARGEST_TIME) {
        return None;
    }
    let mut controller = Controller::new(stream.initial_count, stream.initial_length, DURATION_MULTIPLIER);
    let mut observations = stream.observations;
    let mut finalized = stream.finalized;
    let mut apply = |controller: &mut Controller, time: f64| {
        while let [first, rest @ ..] = observations
            && first.time <= time
        {
            controller.observe(first.length, first.time);
            observations = rest;
        }
        if let Some(last) = finalized.filter(|last| last.time <= time) {
            controller.finalize(last.length);
            finalized = None;
        }
    };
    let mut time = stream.start;
    let mut frames = 0;
    while time < now && frames < MOST_FRAMES {
        apply(&mut controller, time);
        controller.tick(time);
        time += FRAME;
        frames += 1;
    }
    if now >= time {
        time = now;
    }
    let mut samples = Vec::new();
    for step in 0.. {
        apply(&mut controller, time);
        let (count, complete) = controller.tick(time);
        let caught_up = count >= controller.latest_length;
        if step % SAMPLE_EVERY == 0 || complete || caught_up {
            let since = time - now;
            samples.push(Keyframe { time: if since >= 0.0 { since } else { 0.0 }, count });
        }
        if complete {
            return Some((samples, true));
        }
        if caught_up && stream.finalized.is_none() || time - now >= HORIZON {
            break;
        }
        time += FRAME;
    }
    Some((samples, false))
}
