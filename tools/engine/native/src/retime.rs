use std::{collections::VecDeque, f32::consts::TAU};

pub(crate) const SLOWEST: f64 = 0.2;
pub(crate) const FASTEST: f64 = 4.;
const LANES: usize = 16;

pub(crate) struct Retime {
    channels: usize,
    half: usize,
    reach: usize,
    window: Vec<f32>,
    input: Vec<i16>,
    ready: VecDeque<i16>,
    next: f64,
    tail: Vec<f32>,
    follow: Vec<f32>,
    started: bool,
}

impl Retime {
    pub(crate) fn new(rate: u32, channels: usize) -> Self {
        let half = (rate as usize / 100).max(8);
        let window = (0..half * 2).map(|index| 0.5 - 0.5 * (TAU * index as f32 / (half * 2) as f32).cos()).collect();
        Retime { channels, half, reach: half / 2, window, input: Vec::new(), ready: VecDeque::new(), next: 0., tail: Vec::new(), follow: Vec::new(), started: false }
    }

    pub(crate) fn push(&mut self, samples: &[i16]) {
        self.input.extend_from_slice(samples);
    }

    pub(crate) fn clear(&mut self) {
        self.input.clear();
        self.ready.clear();
        self.restart();
    }

    pub(crate) fn restart(&mut self) {
        self.next = 0.;
        self.started = false;
        self.tail.clear();
        self.follow.clear();
    }

    fn frames(&self) -> usize {
        self.input.len() / self.channels
    }

    pub(crate) fn queued(&self) -> usize {
        self.frames() + self.ready.len() / self.channels
    }

    pub(crate) fn plain(&mut self, frames: usize, output: &mut Vec<i16>) -> usize {
        self.restart();
        let from_ready = (self.ready.len() / self.channels).min(frames);
        output.extend(self.ready.drain(..from_ready * self.channels));
        let rest = (frames - from_ready).min(self.frames());
        output.extend(self.input.drain(..rest * self.channels));
        from_ready + rest
    }

    pub(crate) fn needed(&self, speed: f64, frames: usize) -> usize {
        let speed = speed.clamp(SLOWEST, FASTEST);
        let ready = self.ready.len() / self.channels;
        if frames <= ready {
            return 0;
        }
        let blocks = (frames - ready).div_ceil(self.half);
        let last = self.next + (blocks - 1) as f64 * self.half as f64 * speed;
        let required = last.ceil() as usize + self.reach + self.half * 2;
        required.saturating_sub(self.frames())
    }

    pub(crate) fn stretched(&mut self, speed: f64, frames: usize, output: &mut Vec<i16>) -> usize {
        let speed = speed.clamp(SLOWEST, FASTEST);
        while self.ready.len() / self.channels < frames && self.block(speed) {}
        let count = (self.ready.len() / self.channels).min(frames);
        output.extend(self.ready.drain(..count * self.channels));
        count
    }

    fn mono(&self, frame: usize) -> f32 {
        let base = frame * self.channels;
        self.input[base..base + self.channels].iter().map(|sample| f32::from(*sample)).sum::<f32>() / self.channels as f32
    }

    fn block(&mut self, speed: f64) -> bool {
        let (half, channels) = (self.half, self.channels);
        let start = if self.started { self.choose() } else { Some(0) };
        let Some(start) = start else { return false };
        if self.frames() < start + half * 2 {
            return false;
        }
        for frame in 0..half {
            for channel in 0..channels {
                let sample = f32::from(self.input[(start + frame) * channels + channel]);
                let heard = if self.started { self.tail[frame * channels + channel] + sample * self.window[frame] } else { sample };
                self.ready.push_back(heard.round().clamp(-32768., 32767.) as i16);
            }
        }
        self.tail.clear();
        for frame in 0..half {
            for channel in 0..channels {
                self.tail.push(f32::from(self.input[(start + half + frame) * channels + channel]) * self.window[half + frame]);
            }
        }
        self.follow = (0..half).map(|frame| self.mono(start + half + frame)).collect();
        self.next = if self.started { self.next + half as f64 * speed } else { half as f64 * speed };
        self.started = true;
        let keep = (self.next as usize).saturating_sub(self.reach).min(self.frames());
        self.input.drain(..keep * channels);
        self.next -= keep as f64;
        true
    }

    fn choose(&self) -> Option<usize> {
        let nominal = self.next.round() as usize;
        let (low, high) = (nominal.saturating_sub(self.reach), nominal + self.reach);
        if self.frames() < high + self.half * 2 {
            return None;
        }
        let count = high - low + 1;
        let blocks = count.div_ceil(LANES);
        let mut heard = Vec::with_capacity(blocks * LANES + self.half);
        heard.extend((low..high + self.half).map(|frame| self.mono(frame)));
        heard.resize(blocks * LANES + self.half, 0.);
        let scores = (0..blocks).map(|block| scores(&heard[block * LANES..], &self.follow)).collect::<Vec<_>>();
        (low..).zip(&scores.as_flattened()[..count]).max_by(|a, b| a.1.total_cmp(b.1)).map(|best| best.0)
    }
}

fn scores(heard: &[f32], follow: &[f32]) -> [f32; LANES] {
    let (mut dots, mut energies) = ([0f32; LANES], [1f32; LANES]);
    for (values, reference) in heard.windows(LANES).zip(follow) {
        for lane in 0..LANES {
            dots[lane] += values[lane] * reference;
            energies[lane] += values[lane] * values[lane];
        }
    }
    std::array::from_fn(|lane| dots[lane] / energies[lane].sqrt())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(from: usize, frames: usize, hertz: f32, channels: usize) -> Vec<i16> {
        (from..from + frames).flat_map(|frame| std::iter::repeat_n((12_000. * (TAU * hertz * (frame as f32 / 48_000.)).sin()) as i16, channels)).collect()
    }

    fn crossings(samples: &[i16], channels: usize) -> usize {
        samples.chunks(channels).map(|frame| frame[0]).collect::<Vec<_>>().windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count()
    }

    fn run(speed: f64, seconds: usize, hertz: f32, channels: usize) -> (Vec<i16>, usize) {
        let mut retime = Retime::new(48_000, channels);
        let (mut output, mut fed) = (Vec::new(), 0);
        for _ in 0..seconds * 100 {
            let wanted = retime.needed(speed, 480);
            retime.push(&sine(fed, wanted, hertz, channels));
            fed += wanted;
            let _ = retime.stretched(speed, 480, &mut output);
        }
        (output, fed - retime.queued())
    }

    #[test]
    fn a_tone_keeps_its_pitch_and_takes_the_time_of_the_speed() {
        for speed in [0.2, 0.5, 0.8, 1.25, 1.5, 2., 3.] {
            let (output, fed) = run(speed, 4, 440., 2);
            let seconds = output.len() as f64 / 2. / 48_000.;
            assert!((seconds - 4.).abs() < 0.02, "{speed}: {seconds}");
            assert!((fed as f64 / 48_000. / seconds - speed).abs() < 0.02 * speed, "{speed}: fed {fed}");
            let pitch = crossings(&output[2 * 48_000..], 2) as f64 / (seconds - 1.);
            assert!((pitch - 440.).abs() < 6., "{speed}: {pitch}");
        }
    }

    #[test]
    fn the_first_best_places_are_the_ones_of_the_plain_formula() {
        let mut noise = 7u32;
        for (rate, channels) in [(4_000, 1), (8_000, 2), (44_100, 1), (48_000, 2)] {
            let mut retime = Retime::new(rate, channels);
            let samples = (0..rate as usize * channels).map(|index| {
                noise = noise.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                if index % 9_000 < 6_000 { (noise >> 17) as i16 - 16_384 } else { 0 }
            });
            retime.push(&samples.collect::<Vec<_>>());
            for speed in [1.5, 0.5, 2., 4.] {
                for _ in 0..4 {
                    assert!(retime.block(speed));
                    let nominal = retime.next.round() as usize;
                    let score = |start: usize| {
                        let heard = (start..).map(|frame| retime.mono(frame)).zip(&retime.follow);
                        let (dot, energy) = heard.fold((0f32, 1f32), |(dot, energy), (value, reference)| (dot + value * reference, energy + value * value));
                        dot / energy.sqrt()
                    };
                    let places = nominal.saturating_sub(retime.reach)..=nominal + retime.reach;
                    assert_eq!(retime.choose(), places.max_by(|a, b| score(*a).total_cmp(&score(*b))), "{rate} {channels} {speed}");
                }
            }
        }
    }

    #[test]
    fn a_steady_level_stays_steady() {
        let mut retime = Retime::new(48_000, 1);
        retime.push(&[3_000; 48_000]);
        let mut output = Vec::new();
        assert_eq!(retime.stretched(1.5, 20_000, &mut output), 20_000);
        assert!(output.iter().all(|sample| (i32::from(*sample) - 3_000).abs() <= 1));
    }

    #[test]
    fn speed_one_hands_the_samples_over_untouched_and_restarts_the_stretch() {
        let mut retime = Retime::new(48_000, 2);
        let samples = (0..4_000).map(|value| value as i16).collect::<Vec<_>>();
        retime.push(&samples);
        let mut output = Vec::new();
        assert_eq!(retime.plain(1_000, &mut output), 1_000);
        assert_eq!(output, samples[..2_000]);
        assert_eq!(retime.queued(), 1_000);
        retime.clear();
        assert_eq!((retime.queued(), retime.needed(1., 480) > 0), (0, true));
    }

    #[test]
    fn without_enough_input_nothing_is_invented() {
        let mut retime = Retime::new(48_000, 1);
        retime.push(&[1; 300]);
        let mut output = Vec::new();
        assert_eq!(retime.stretched(2., 480, &mut output), 0);
        assert_eq!(output, Vec::<i16>::new());
        assert_eq!(retime.queued(), 300);
    }

    #[test]
    fn the_input_asked_for_is_enough_for_the_output_asked_for() {
        for speed in [SLOWEST, 0.7, 1., 1.3, FASTEST] {
            let mut retime = Retime::new(44_100, 2);
            let mut output = Vec::new();
            for round in 0..60 {
                let wanted = 100 + round * 13;
                let more = retime.needed(speed, wanted);
                retime.push(&vec![500; more * 2]);
                assert_eq!(retime.stretched(speed, wanted, &mut output), wanted, "speed {speed} round {round}");
            }
        }
    }
}
