use crate::{Drag, Drift, Pair, Pan, Rect, Sample, Tilt};
use telegram_particles::emoji_pattern::{self, EMOJI_LAG, Emoji, Set};
use telegram_particles::gift_pattern::{self, MODEL_LAG, Moment, Motion, Placement, SYMBOL_LAG, past_times};

const MESH_MARGIN: f64 = 0.12;

#[derive(Default)]
pub struct Page {
    pub tilt: Tilt,
    drag: Drag,
    pan: Pan,
    drift: Drift,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct View {
    pub size: Pair,
    pub reveal_center: Pair,
    pub time: f64,
    pub born_at: f64,
}

impl Page {
    pub fn drag(&mut self, translation: Pair, ended: bool, time: f64) {
        self.drag.move_to(translation, ended, time, &mut self.pan);
    }

    pub fn is_active(&self, time: f64) -> bool {
        self.pan.is_active(time)
    }

    pub fn gifts(&mut self, view: &View, shown_at: Option<f64>) -> Option<Placement> {
        let [symbols, models] = self.motions(view.time, [SYMBOL_LAG, MODEL_LAG]);
        gift_pattern::place(&gift_pattern::Frame {
            size: view.size,
            reveal_center: view.reveal_center,
            time: view.time,
            born_at: view.born_at,
            shown_at,
            offset: self.pan.offset(view.time),
            tilt: self.tilt.value(),
            symbols,
            models,
        })
    }

    pub fn emoji(&mut self, view: &View, sets: &[Set]) -> Option<Vec<Emoji>> {
        let [motion] = self.motions(view.time, [EMOJI_LAG]);
        emoji_pattern::place(&emoji_pattern::Frame {
            size: view.size,
            reveal_center: view.reveal_center,
            time: view.time,
            born_at: view.born_at,
            offset: self.pan.offset(view.time),
            motion: &motion,
            sets,
        })
    }

    pub fn mesh(&self, size: Pair, time: f64) -> Option<Rect> {
        if !size.iter().all(|side| *side > 0.0 && side.is_finite()) || !time.is_finite() {
            return None;
        }
        let (heading, stretch) = (Drift::heading(time * 4.0), self.pan.stretch(time));
        let [across, along] = self.tilt.value();
        let sway = [
            size[0] * 0.03 * ((time * 0.19 + heading).sin() + across) + stretch[0] * 0.3,
            size[1] * 0.02 * (time * 0.15 + heading * 0.5).cos() - along * size[1] * 0.03 + stretch[1] * 0.3,
        ];
        let margin = size.map(|side| side * MESH_MARGIN);
        Some(Rect {
            origin: std::array::from_fn(|i| sway[i].clamp(-margin[i] * 0.9, margin[i] * 0.9) - margin[i]),
            size: std::array::from_fn(|i| size[i] + margin[i] * 2.0),
        })
    }

    fn motions<const N: usize>(&mut self, time: f64, lags: [Pair; N]) -> [Motion; N] {
        if !time.is_finite() {
            return std::array::from_fn(|_| Motion::default());
        }
        let now = Sample { time, path: self.drift.path(time), flow: self.drift.flow(time, self.tilt.value()) };
        self.drift.record(now);
        let moment = |sample: Sample| Moment { path: sample.path, flow: sample.flow };
        lags.map(|lag| Motion {
            now: moment(now),
            past: past_times(time, lag).map(|time| moment(self.drift.sample(time))),
        })
    }
}
