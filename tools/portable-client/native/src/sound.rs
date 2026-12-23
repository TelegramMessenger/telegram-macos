use crate::stretch::Stretch;
use cpal::{
    FromSample, OutputCallbackInfo, SampleFormat, SizedSample, Stream, StreamConfig,
    traits::{DeviceTrait, HostTrait, StreamTrait},
};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::VecDeque,
    sync::{
        Arc, Mutex, MutexGuard, PoisonError,
        mpsc::{Receiver, Sender, channel},
    },
    thread,
};

const OPENING: i32 = 0;
const READY: i32 = 1;
const FAILED: i32 = 2;
const LONGEST: usize = 30;

struct Track {
    state: i32,
    paused: bool,
    rate: u32,
    channels: usize,
    samples: VecDeque<i16>,
    fraction: f64,
    pushed: usize,
    delay: f64,
    volume: f32,
    stretch: Stretch,
}

impl Track {
    fn new(rate: u32, channels: usize) -> Self {
        Track { state: OPENING, paused: false, rate, channels, samples: VecDeque::new(), fraction: 0., pushed: 0, delay: 0., volume: 1., stretch: Stretch::new() }
    }

    fn push(&mut self, samples: impl IntoIterator<Item = i16>) {
        let before = self.samples.len();
        self.samples.extend(samples);
        self.pushed += (self.samples.len() - before) / self.channels;
    }

    fn queued(&self) -> f64 {
        self.stretch.owed(&self.samples, self.channels)
    }

    fn played(&self) -> f64 {
        self.pushed as f64 - self.queued()
    }

    fn fill<T: SizedSample + FromSample<f32>>(&mut self, output: &mut [T], channels: usize, rate: u32) {
        let step = f64::from(self.rate) / f64::from(rate);
        for frame in output.chunks_mut(channels) {
            let line = if self.paused {
                None
            } else if self.stretch.is_active() {
                Some(self.stretch.line(&mut self.samples, self.channels, self.rate))
            } else {
                Some(&mut self.samples)
            };
            let Some(line) = line.filter(|line| line.len() >= self.channels) else {
                frame.fill(T::from_sample(0.));
                continue;
            };
            let sample = |frame: usize, channel: usize| line.get(frame * self.channels + channel.min(self.channels - 1)).map_or(0., |v| f32::from(*v) / 32768.);
            for (channel, value) in frame.iter_mut().enumerate() {
                let (from, to) = (sample(0, channel), sample(1, channel));
                *value = T::from_sample((from + (to - from) * self.fraction as f32) * self.volume);
            }
            self.fraction += step;
            let whole = (self.fraction as usize).min(line.len() / self.channels);
            self.fraction -= self.fraction.floor();
            line.drain(..whole * self.channels);
        }
    }
}

struct Output {
    track: Arc<Mutex<Track>>,
    _stop: Sender<()>,
}

static OUTPUT: Mutex<Option<Output>> = Mutex::new(None);

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

fn with<R>(body: impl FnOnce(&mut Track) -> R) -> Option<R> {
    let output = lock(&OUTPUT);
    let track = output.as_ref()?.track.clone();
    drop(output);
    let mut track = lock(&track);
    Some(body(&mut track))
}

fn build<T: SizedSample + FromSample<f32>>(device: &cpal::Device, config: &StreamConfig, rate: u32, track: &Arc<Mutex<Track>>) -> Option<Stream> {
    let (channels, player, failed) = (usize::from(config.channels), track.clone(), track.clone());
    let write = move |output: &mut [T], info: &OutputCallbackInfo| {
        let time = info.timestamp();
        let mut track = lock(&player);
        track.delay = time.playback.duration_since(&time.callback).map_or(0., |v| v.as_secs_f64().min(0.5));
        track.fill(output, channels, rate);
    };
    device.build_output_stream(config, write, move |_| lock(&failed).state = FAILED, None).ok()
}

fn open(track: &Arc<Mutex<Track>>) -> Option<Stream> {
    let device = cpal::default_host().default_output_device()?;
    let supported = device.default_output_config().ok()?;
    let (format, rate, config) = (supported.sample_format(), supported.sample_rate().0, supported.config());
    let stream = match format {
        SampleFormat::F32 => build::<f32>(&device, &config, rate, track),
        SampleFormat::I16 => build::<i16>(&device, &config, rate, track),
        SampleFormat::U16 => build::<u16>(&device, &config, rate, track),
        SampleFormat::I32 => build::<i32>(&device, &config, rate, track),
        SampleFormat::U8 => build::<u8>(&device, &config, rate, track),
        _ => None,
    }?;
    stream.play().ok()?;
    Some(stream)
}

fn run(track: &Arc<Mutex<Track>>, stop: &Receiver<()>) {
    let stream = open(track);
    {
        let mut track = lock(track);
        if track.state == OPENING {
            track.state = if stream.is_some() { READY } else { FAILED };
        }
    }
    let _ = stop.recv();
}

#[ffi_export]
pub fn client_sound_start(rate: u32, channels: u32) -> bool {
    if !(4000..=192_000).contains(&rate) || !(1..=2).contains(&channels) {
        return false;
    }
    let (track, (stop, stopped)) = (Arc::new(Mutex::new(Track::new(rate, channels as usize))), channel());
    let shared = track.clone();
    *lock(&OUTPUT) = Some(Output { track, _stop: stop });
    thread::Builder::new().name("sound".into()).spawn(move || run(&shared, &stopped)).is_ok()
}

#[ffi_export]
pub fn client_sound_state() -> i32 {
    with(|track| track.state).unwrap_or(FAILED)
}

#[ffi_export]
pub fn client_sound_push(samples: slice::Ref<'_, i16>) -> bool {
    with(|track| {
        let limit = track.rate as usize * track.channels * LONGEST;
        if samples.len() % track.channels != 0 || track.samples.len() + samples.len() > limit {
            return false;
        }
        track.push(samples.iter().copied());
        true
    })
    .unwrap_or(false)
}

#[ffi_export]
pub fn client_sound_pause(paused: bool) {
    with(|track| track.paused = paused);
}

#[ffi_export]
pub fn client_sound_adjust(speed: f64, volume: f32) {
    if speed.is_finite() && volume.is_finite() {
        with(|track| {
            track.stretch.set(speed.clamp(0.25, 4.), &mut track.samples, track.channels);
            track.volume = volume.clamp(0., 1.);
        });
    }
}

#[ffi_export]
pub fn client_sound_clear() {
    with(|track| {
        track.samples.clear();
        track.stretch.clear();
        (track.fraction, track.pushed) = (0., 0);
    });
}

#[ffi_export]
pub fn client_sound_played() -> f64 {
    with(|track| (track.played() / f64::from(track.rate) - track.delay * track.stretch.speed).max(0.)).unwrap_or(0.)
}

#[ffi_export]
pub fn client_sound_queued() -> f64 {
    with(|track| track.queued() / f64::from(track.rate)).unwrap_or(0.)
}

#[ffi_export]
pub fn client_sound_stop() {
    *lock(&OUTPUT) = None;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resamples_and_counts_what_was_played() {
        let mut track = Track::new(24_000, 1);
        track.push([0, 16_384, 0, -16_384, 0, 0]);
        let mut output = [0f32; 16];
        track.fill(&mut output, 2, 48_000);
        assert_eq!(&output[..8], &[0., 0., 0.25, 0.25, 0.5, 0.5, 0.25, 0.25]);
        assert_eq!((track.played(), track.samples.len()), (4., 2));
        track.paused = true;
        track.fill(&mut output, 2, 48_000);
        assert_eq!((output, track.played()), ([0.; 16], 4.));
    }

    #[test]
    fn stops_at_the_end_of_the_samples() {
        let mut track = Track::new(48_000, 2);
        track.push([100; 6]);
        let mut output = [1i16; 20];
        track.fill(&mut output, 2, 48_000);
        assert_eq!((track.played(), track.samples.len()), (3., 0));
        assert_eq!(&output[6..], &[0; 14]);
    }

    #[test]
    fn counts_source_time_and_applies_the_volume_at_another_speed() {
        let mut track = Track::new(48_000, 1);
        track.push([10_000; 48_000]);
        track.stretch.set(2., &mut track.samples, 1);
        track.volume = 0.5;
        let mut output = [0f32; 12_000];
        track.fill(&mut output, 1, 48_000);
        assert!((track.played() - 24_000.).abs() < 2., "{}", track.played());
        assert!(output.iter().all(|v| (v - 10_000. / 65_536.).abs() < 0.001));
        let mut rest = [0f32; 24_000];
        track.fill(&mut rest, 1, 48_000);
        assert_eq!((track.played(), track.queued()), (48_000., 0.));
    }
}
