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

const PEAK_SAMPLES: usize = 100;

#[derive(Clone, Debug, Default)]
pub struct Levels {
    peaks: Vec<i16>,
    peak: Loudest<PEAK_SAMPLES>,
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
        let length = count as f64 + self.peak.count as f64 / PEAK_SAMPLES as f64;
        let roundoff = 2.0 * f64::EPSILON * length;
        let place = |part: f64| count.min((length * 1f64.min(part).max(0.0) + roundoff) as usize);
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
    if count == 0 {
        return None;
    }
    let width = peaks.len() / count;
    let extra = peaks.len() % count;
    let mut remainder = 0;
    let mut start = 0;
    let mut samples = Vec::with_capacity(count);
    for _ in 0..count {
        remainder += extra;
        let mut end = start + width;
        if remainder >= count {
            remainder -= count;
            end += 1;
        }
        samples.push(peaks[start..end].iter().copied().fold(0, i16::max));
        start = end;
    }
    let sum: i64 = samples.iter().map(|sample| i64::from(*sample)).sum();
    if sum == 0 {
        return None;
    }
    let ceiling = ((sum as f64 * 1.8 / count as f64) as i64).clamp(2500, i64::from(i16::MAX)) as i16;
    samples.iter_mut().for_each(|sample| *sample = ceiling.min(*sample));
    Some(Waveform { samples, peak: i32::from(ceiling) })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trim_measures_the_cut_against_the_entire_recording() {
        let mut sound = vec![0; 126 * 960];
        sound[50_300..50_400].fill(4000);
        let mut levels = Levels::default();
        for packet in sound.chunks_exact(960) {
            levels.add(packet, |_| {});
        }
        assert_eq!(levels.peak_count(), 60);
        let cut = 1.05 / 2.52;
        let mut earlier = levels.clone();
        earlier.trim(0.0, 50_399.0 / sound.len() as f64);
        assert_eq!(earlier.peaks().len(), 503);
        let mut after = levels.clone();
        after.trim(cut, 1.0);
        for buckets in [100, 400] {
            assert_eq!(waveform(after.peaks(), buckets), None);
        }
        levels.trim(0.0, cut);
        assert_eq!(levels.peaks().len(), 504);
        assert_eq!(levels.peaks().last(), Some(&4000));
    }
}
