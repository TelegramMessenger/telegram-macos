use std::collections::VecDeque;

const COARSE: usize = 4;

pub struct Stretch {
    pub speed: f64,
    ready: VecDeque<i16>,
    worth: f64,
    place: f64,
    follow: Option<usize>,
}

impl Stretch {
    pub fn new() -> Self {
        Stretch { speed: 1., ready: VecDeque::new(), worth: 1., place: 0., follow: None }
    }

    pub fn is_active(&self) -> bool {
        self.speed != 1. || !self.ready.is_empty()
    }

    pub fn clear(&mut self) {
        *self = Stretch { speed: self.speed, ..Stretch::new() };
    }

    pub fn set(&mut self, speed: f64, source: &mut VecDeque<i16>, channels: usize) {
        if speed != self.speed {
            self.settle(source, channels);
            self.speed = speed;
        }
    }

    pub fn owed(&self, source: &VecDeque<i16>, channels: usize) -> f64 {
        ((source.len() / channels) as f64 - self.place).max(0.) + (self.ready.len() / channels) as f64 * self.worth
    }

    pub fn line(&mut self, source: &mut VecDeque<i16>, channels: usize, rate: u32) -> &mut VecDeque<i16> {
        while self.ready.len() < channels * 2 && source.len() >= channels {
            let owed = self.owed(source, channels);
            if self.speed == 1. || !self.hop(source, channels, rate) {
                self.settle(source, channels);
                self.ready.append(source);
            }
            let left = ((source.len() / channels) as f64 - self.place).max(0.);
            self.worth = (owed - left) / (self.ready.len() / channels) as f64;
        }
        &mut self.ready
    }

    fn settle(&mut self, source: &mut VecDeque<i16>, channels: usize) {
        let start = self.follow.take().unwrap_or(0) * channels;
        source.drain(..start.min(source.len()));
        self.place = 0.;
    }

    fn hop(&mut self, source: &mut VecDeque<i16>, channels: usize, rate: u32) -> bool {
        let (length, reach, target) = (rate as usize / 50, rate as usize * 3 / 200, self.place as usize);
        if source.len() / channels < target + reach + length * 2 {
            return false;
        }
        let start = self.follow.map_or(target, |follow| Self::closest(source, channels, length, follow, target.saturating_sub(reach)..target + reach));
        for frame in 0..length {
            let share = (1. - (std::f32::consts::PI * (frame as f32 + 0.5) / length as f32).cos()) / 2.;
            for channel in 0..channels {
                let next = f32::from(source[(start + frame) * channels + channel]);
                let last = self.follow.map_or(next, |follow| f32::from(source[(follow + frame) * channels + channel]));
                self.ready.push_back((last + (next - last) * share).round() as i16);
            }
        }
        let follow = start + length;
        self.place += length as f64 * self.speed;
        let spent = follow.min((self.place as usize).saturating_sub(reach));
        source.drain(..spent * channels);
        self.follow = Some(follow - spent);
        self.place -= spent as f64;
        true
    }

    fn closest(source: &VecDeque<i16>, channels: usize, length: usize, follow: usize, starts: std::ops::Range<usize>) -> usize {
        let score = |start: usize, step: usize| {
            let (mut product, mut energy) = (0f32, 1f32);
            for frame in (0..length).step_by(step) {
                let (a, b) = (f32::from(source[(follow + frame) * channels]), f32::from(source[(start + frame) * channels]));
                product += a * b;
                energy += b * b;
            }
            product / energy.sqrt()
        };
        let best = |starts: &mut dyn Iterator<Item = usize>, step: usize| starts.map(|start| (score(start, step), start)).max_by(|a, b| a.0.total_cmp(&b.0)).map(|found| found.1);
        let rough = best(&mut starts.clone().step_by(COARSE), COARSE).unwrap_or(starts.start);
        best(&mut (rough.saturating_sub(COARSE).max(starts.start)..(rough + COARSE).min(starts.end)), 1).unwrap_or(rough)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 48_000;

    fn tone(frames: usize, channels: usize) -> VecDeque<i16> {
        (0..frames).flat_map(|frame| std::iter::repeat_n(((frame as f64 * 440. * std::f64::consts::TAU / f64::from(RATE)).sin() * 12_000.) as i16, channels)).collect()
    }

    fn played(speed: f64, channels: usize) -> Vec<i16> {
        let (mut stretch, mut source, mut output) = (Stretch::new(), tone(RATE as usize, channels), Vec::new());
        stretch.set(speed, &mut source, channels);
        let mut owed = stretch.owed(&source, channels);
        assert_eq!(owed, f64::from(RATE));
        loop {
            let line = stretch.line(&mut source, channels, RATE);
            if line.is_empty() {
                break;
            }
            output.extend(line.drain(..channels));
            let left = stretch.owed(&source, channels);
            assert!(left <= owed + 0.001, "the position went back from {owed} to {left}");
            owed = left;
        }
        assert_eq!(owed, 0.);
        output
    }

    #[test]
    fn changes_the_length_and_keeps_the_pitch() {
        for (speed, channels) in [(0.5, 1), (1.5, 1), (2., 1), (2., 2)] {
            let output = played(speed, channels);
            let left: Vec<i16> = output.iter().step_by(channels).copied().collect();
            let seconds = left.len() as f64 / f64::from(RATE);
            assert!((seconds - 1. / speed).abs() < 0.06, "{speed}: {seconds} s");
            let crossings = left.windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count() as f64;
            assert!((crossings / seconds - 440.).abs() < 6., "{speed}: {} Hz", crossings / seconds);
            let jump = left.windows(2).map(|pair| (i32::from(pair[0]) - i32::from(pair[1])).abs()).max();
            assert!(jump < Some(1200), "{speed}: {jump:?}");
        }
    }

    #[test]
    fn goes_back_to_the_untouched_samples_at_normal_speed() {
        let (mut stretch, mut source) = (Stretch::new(), tone(RATE as usize, 1));
        stretch.set(2., &mut source, 1);
        stretch.line(&mut source, 1, RATE).clear();
        stretch.set(1., &mut source, 1);
        assert!(!stretch.is_active());
        assert_eq!(source, tone(RATE as usize, 1).split_off(960));
    }

    #[test]
    fn plays_a_piece_shorter_than_one_step() {
        let (mut stretch, mut source) = (Stretch::new(), tone(500, 2));
        stretch.set(1.5, &mut source, 2);
        assert_eq!(stretch.line(&mut source, 2, RATE).len(), 1000);
        assert_eq!(stretch.owed(&source, 2), 500.);
        stretch.clear();
        assert_eq!((stretch.speed, stretch.owed(&source, 2)), (1.5, 0.));
    }
}
