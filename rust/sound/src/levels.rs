#[derive(Clone, Debug, Default)]
struct Loudest<const SIZE: usize> {
    value: i16,
    count: usize,
}

impl<const SIZE: usize> Loudest<SIZE> {
    fn add(&mut self, mut sound: &[i16], mut whole: impl FnMut(i16)) {
        while !sound.is_empty() {
            let (now, rest) = sound.split_at(sound.len().min(SIZE - self.count));
            self.value = now.iter().fold(self.value, |loudest, sample| loudest.max(sample.saturating_abs()));
            self.count += now.len();
            sound = rest;
            if self.count == SIZE {
                whole(self.value);
                *self = Self::default();
            }
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct Levels {
    peaks: Vec<i16>,
    peak: Loudest<100>,
    level: Loudest<1200>,
}

impl Levels {
    pub fn add(&mut self, sound: &[i16], mut report: impl FnMut(f32)) {
        self.peak.add(sound, |peak| self.peaks.push(peak));
        self.level.add(sound, |level| report(f32::from(level) / 4000.0));
    }

    pub fn peaks(&self) -> &[i16] {
        &self.peaks
    }

    pub fn peak_count(&self) -> usize {
        self.peak.count
    }

    pub fn trim(&mut self, start: f64, end: f64) {
        let count = self.peaks.len();
        let place = |part: f64| count.min((count as f64 * 1f64.min(part).max(0.0)) as usize);
        let (lower, upper) = (place(start), place(end));
        self.peaks.truncate(upper);
        self.peaks.drain(..lower.min(upper));
        self.peak = Loudest::default();
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Waveform {
    pub samples: Vec<i16>,
    pub peak: i32,
}

pub fn waveform(peaks: &[i16], buckets: usize) -> Option<Waveform> {
    let count = buckets.min(peaks.len());
    let edge = |index: usize| (index as u128 * peaks.len() as u128 / count as u128) as usize;
    let mut samples: Vec<i16> = (0..count)
        .map(|index| peaks[edge(index)..edge(index + 1)].iter().fold(0, |loudest, peak| loudest.max(*peak)))
        .collect();
    let sum: i64 = samples.iter().map(|sample| i64::from(*sample)).sum();
    if sum == 0 {
        return None;
    }
    let ceiling = ((sum as f64 * 1.8 / count as f64) as i64).clamp(2500, i64::from(i16::MAX)) as i16;
    samples.iter_mut().for_each(|sample| *sample = ceiling.min(*sample));
    Some(Waveform { samples, peak: i32::from(ceiling) })
}
