use cpal::{
    FromSample, OutputCallbackInfo, SampleFormat, SampleRate, SizedSample, Stream, StreamConfig, SupportedStreamConfig,
    traits::{DeviceTrait, HostTrait, StreamTrait},
};
#[cfg(any(test, not(target_os = "android")))]
use cpal::SupportedStreamConfigRange;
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
    played: u64,
    delay: f64,
}

impl Track {
    fn new(rate: u32, channels: usize) -> Self {
        Track { state: OPENING, paused: false, rate, channels, samples: VecDeque::new(), fraction: 0., played: 0, delay: 0. }
    }

    fn sample(&self, frame: usize, channel: usize) -> f32 {
        self.samples.get(frame * self.channels + channel).map_or(0., |v| f32::from(*v) / 32768.)
    }

    fn mixed(&self, frame: usize, channel: usize, outputs: usize) -> f32 {
        match (self.channels, outputs) {
            (1, _) => self.sample(frame, 0),
            (_, 1) => (self.sample(frame, 0) + self.sample(frame, 1)) / 2.,
            _ if channel < self.channels => self.sample(frame, channel),
            _ => 0.,
        }
    }

    fn fill<T: SizedSample + FromSample<f32>>(&mut self, output: &mut [T], channels: usize, rate: u32) {
        if self.paused || self.samples.len() < self.channels {
            output.fill(T::from_sample(0.));
            return;
        }
        let available = self.samples.len() / self.channels;
        let out_frames = output.len() / channels;
        if self.rate == rate && self.fraction == 0. {
            let take = available.min(out_frames);
            let (front, _) = self.samples.as_slices();
            let front_frames = front.len() / self.channels;
            let linear = take.min(front_frames);
            match (self.channels, channels) {
                (2, 2) => {
                    for (dst, src) in output[..linear * 2].chunks_exact_mut(2).zip(front[..linear * 2].chunks_exact(2)) {
                        dst[0] = T::from_sample(f32::from(src[0]) / 32768.);
                        dst[1] = T::from_sample(f32::from(src[1]) / 32768.);
                    }
                }
                (1, 2) => {
                    for (dst, &src) in output[..linear * 2].chunks_exact_mut(2).zip(&front[..linear]) {
                        let s = T::from_sample(f32::from(src) / 32768.);
                        dst[0] = s;
                        dst[1] = s;
                    }
                }
                (2, 1) => {
                    for (dst, src) in output[..linear].iter_mut().zip(front[..linear * 2].chunks_exact(2)) {
                        *dst = T::from_sample((f32::from(src[0]) / 32768. + f32::from(src[1]) / 32768.) / 2.);
                    }
                }
                (1, 1) => {
                    for (dst, &src) in output[..linear].iter_mut().zip(&front[..linear]) {
                        *dst = T::from_sample(f32::from(src) / 32768.);
                    }
                }
                _ => {
                    for (consumed, frame) in output[..linear * channels].chunks_exact_mut(channels).enumerate() {
                        for (channel, value) in frame.iter_mut().enumerate() {
                            *value = T::from_sample(self.mixed(consumed, channel, channels));
                        }
                    }
                }
            }
            for (offset, frame) in output[linear * channels..take * channels].chunks_exact_mut(channels).enumerate() {
                let consumed = linear + offset;
                for (channel, value) in frame.iter_mut().enumerate() {
                    *value = T::from_sample(self.mixed(consumed, channel, channels));
                }
            }
            if take * channels < output.len() {
                output[take * channels..].fill(T::from_sample(0.));
            }
            if take > 0 {
                self.samples.drain(..take * self.channels);
                self.played += take as u64;
            }
            return;
        }
        let step = f64::from(self.rate) / f64::from(rate);
        let mut consumed = 0usize;
        let (front, _) = self.samples.as_slices();
        let front_frames = front.len() / self.channels;
        for frame in output.chunks_mut(channels) {
            if consumed >= available {
                frame.fill(T::from_sample(0.));
                continue;
            }
            let frac = self.fraction as f32;
            if consumed + 1 < front_frames && self.channels == 2 && channels == 2 {
                let base = consumed * 2;
                let (l0, r0) = (f32::from(front[base]) / 32768., f32::from(front[base + 1]) / 32768.);
                let (l1, r1) = (f32::from(front[base + 2]) / 32768., f32::from(front[base + 3]) / 32768.);
                frame[0] = T::from_sample(l0 + (l1 - l0) * frac);
                frame[1] = T::from_sample(r0 + (r1 - r0) * frac);
            } else if consumed + 1 < front_frames && self.channels == 1 && channels == 2 {
                let s0 = f32::from(front[consumed]) / 32768.;
                let s1 = f32::from(front[consumed + 1]) / 32768.;
                let s = T::from_sample(s0 + (s1 - s0) * frac);
                frame[0] = s;
                frame[1] = s;
            } else {
                for (channel, value) in frame.iter_mut().enumerate() {
                    let (from, to) = (self.mixed(consumed, channel, channels), self.mixed(consumed + 1, channel, channels));
                    *value = T::from_sample(from + (to - from) * frac);
                }
            }
            self.fraction += step;
            let whole = (self.fraction as usize).min(available - consumed);
            self.fraction -= self.fraction.floor();
            consumed += whole;
        }
        if consumed > 0 {
            self.samples.drain(..consumed * self.channels);
            self.played += consumed as u64;
        }
    }
}

struct Output {
    track: Arc<Mutex<Track>>,
    _stop: Sender<()>,
}

static OUTPUT: Mutex<Option<Output>> = Mutex::new(None);

pub(crate) fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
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

#[cfg(any(test, not(target_os = "android")))]
fn at_rate(ranges: impl IntoIterator<Item = SupportedStreamConfigRange>, usual: &SupportedStreamConfig, rate: u32) -> Option<SupportedStreamConfig> {
    let same = |range: &SupportedStreamConfigRange| range.channels() == usual.channels() && range.sample_format() == usual.sample_format();
    ranges.into_iter().filter(same).find_map(|range| range.try_with_sample_rate(SampleRate(rate)))
}

fn start(device: &cpal::Device, supported: &SupportedStreamConfig, track: &Arc<Mutex<Track>>) -> Option<Stream> {
    let (format, rate, config) = (supported.sample_format(), supported.sample_rate().0, supported.config());
    let stream = match format {
        SampleFormat::F32 => build::<f32>(device, &config, rate, track),
        SampleFormat::I16 => build::<i16>(device, &config, rate, track),
        SampleFormat::U16 => build::<u16>(device, &config, rate, track),
        SampleFormat::I32 => build::<i32>(device, &config, rate, track),
        SampleFormat::U8 => build::<u8>(device, &config, rate, track),
        _ => None,
    }?;
    stream.play().ok()?;
    Some(stream)
}

#[cfg(target_os = "android")]
fn open(track: &Arc<Mutex<Track>>) -> Option<Stream> {
    let device = cpal::default_host().default_output_device()?;
    start(&device, &SupportedStreamConfig::new(2, SampleRate(48_000), cpal::SupportedBufferSize::Unknown, SampleFormat::F32), track)
}

#[cfg(not(target_os = "android"))]
fn open(track: &Arc<Mutex<Track>>) -> Option<Stream> {
    let device = cpal::default_host().default_output_device()?;
    let rate = lock(track).rate;
    let usual = device.default_output_config().ok()?;
    let wanted = device.supported_output_configs().ok().and_then(|ranges| at_rate(ranges, &usual, rate));
    wanted.and_then(|wanted| start(&device, &wanted, track)).or_else(|| start(&device, &usual, track))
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

fn start_with(rate: u32, channels: u32, spawn: impl FnOnce(Arc<Mutex<Track>>, Receiver<()>) -> bool) -> bool {
    if !(4000..=192_000).contains(&rate) || !(1..=2).contains(&channels) {
        return false;
    }
    *lock(&OUTPUT) = None;
    let (track, (stop, stopped)) = (Arc::new(Mutex::new(Track::new(rate, channels as usize))), channel());
    let shared = track.clone();
    if !spawn(shared, stopped) {
        return false;
    }
    *lock(&OUTPUT) = Some(Output { track, _stop: stop });
    true
}

#[ffi_export]
pub fn client_sound_start(rate: u32, channels: u32) -> bool {
    start_with(rate, channels, |shared, stopped| thread::Builder::new().name("sound".into()).spawn(move || run(&shared, &stopped)).is_ok())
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
        track.samples.extend(samples.iter());
        true
    })
    .unwrap_or(false)
}

#[ffi_export]
pub fn client_sound_pause(paused: bool) {
    with(|track| track.paused = paused);
}

#[ffi_export]
pub fn client_sound_clear() {
    with(|track| {
        track.samples.clear();
        (track.fraction, track.played) = (0., 0);
    });
}

#[ffi_export]
pub fn client_sound_played() -> f64 {
    with(|track| (track.played as f64 / f64::from(track.rate) - track.delay).max(0.)).unwrap_or(0.)
}

#[ffi_export]
pub fn client_sound_queued() -> f64 {
    with(|track| (track.samples.len() / track.channels) as f64 / f64::from(track.rate)).unwrap_or(0.)
}

#[ffi_export]
pub fn client_sound_stop() {
    *lock(&OUTPUT) = None;
}

#[cfg(test)]
mod tests {
    use super::*;
    use cpal::SupportedBufferSize;

    #[test]
    fn a_device_is_asked_for_the_rate_of_the_track() {
        let range = |channels, format, from, to| {
            SupportedStreamConfigRange::new(channels, SampleRate(from), SampleRate(to), SupportedBufferSize::Unknown, format)
        };
        let usual = range(2, SampleFormat::F32, 44_100, 44_100).with_max_sample_rate();
        let ranges = [
            range(1, SampleFormat::F32, 48_000, 48_000),
            range(2, SampleFormat::I16, 48_000, 48_000),
            range(2, SampleFormat::F32, 44_100, 44_100),
            range(2, SampleFormat::F32, 47_000, 50_000),
        ];
        let voice = at_rate(ranges, &usual, 48_000).unwrap();
        assert_eq!((voice.channels(), voice.sample_format(), voice.sample_rate().0), (2, SampleFormat::F32, 48_000));
        assert_eq!(at_rate(ranges, &usual, 44_100), Some(usual.clone()));
        assert_eq!(at_rate(ranges, &usual, 22_050), None);
    }

    #[test]
    fn resamples_and_counts_what_was_played() {
        let mut track = Track::new(24_000, 1);
        track.samples.extend([0, 16_384, 0, -16_384, 0, 0]);
        let mut output = [0f32; 16];
        track.fill(&mut output, 2, 48_000);
        assert_eq!(&output[..8], &[0., 0., 0.25, 0.25, 0.5, 0.5, 0.25, 0.25]);
        assert_eq!((track.played, track.samples.len()), (4, 2));
        track.paused = true;
        track.fill(&mut output, 2, 48_000);
        assert_eq!((output, track.played), ([0.; 16], 4));
    }

    #[test]
    fn stereo_fits_outputs_with_other_channel_counts() {
        let mut track = Track::new(48_000, 2);
        track.samples.extend([8_192, 16_384].repeat(3));
        let (mut mono, mut stereo, mut surround) = ([1f32; 1], [1f32; 2], [1f32; 6]);
        track.fill(&mut mono, 1, 48_000);
        track.fill(&mut stereo, 2, 48_000);
        track.samples.extend([8_192, 16_384]);
        track.fill(&mut surround, 6, 48_000);
        assert_eq!((mono, stereo, surround), ([0.375], [0.25, 0.5], [0.25, 0.5, 0., 0., 0., 0.]));
    }

    #[test]
    fn mono_reaches_every_channel() {
        let mut track = Track::new(48_000, 1);
        track.samples.extend([8_192; 2]);
        let mut output = [1f32; 6];
        track.fill(&mut output, 6, 48_000);
        assert_eq!(output, [0.25; 6]);
    }

    #[test]
    fn stops_at_the_end_of_the_samples() {
        let mut track = Track::new(48_000, 2);
        track.samples.extend([100; 6]);
        let mut output = [1i16; 20];
        track.fill(&mut output, 2, 48_000);
        assert_eq!((track.played, track.samples.len()), (3, 0));
        assert_eq!(&output[6..], &[0; 14]);
    }

    fn fill_reference<T: SizedSample + FromSample<f32>>(track: &mut Track, output: &mut [T], channels: usize, rate: u32) {
        let step = f64::from(track.rate) / f64::from(rate);
        for frame in output.chunks_mut(channels) {
            if track.paused || track.samples.len() < track.channels {
                frame.fill(T::from_sample(0.));
                continue;
            }
            for (channel, value) in frame.iter_mut().enumerate() {
                let (from, to) = (track.mixed(0, channel, channels), track.mixed(1, channel, channels));
                *value = T::from_sample(from + (to - from) * track.fraction as f32);
            }
            track.fraction += step;
            let whole = (track.fraction as usize).min(track.samples.len() / track.channels);
            track.fraction -= track.fraction.floor();
            track.samples.drain(..whole * track.channels);
            track.played += whole as u64;
        }
    }

    #[test]
    fn fill_matches_per_frame_reference_across_rates_and_channels() {
        for &src_ch in &[1usize, 2] {
            for &dst_ch in &[1usize, 2, 4] {
                for &(src_rate, dst_rate) in &[(48_000, 48_000), (24_000, 48_000), (44_100, 48_000), (48_000, 44_100)] {
                    let mut fast = Track::new(src_rate, src_ch);
                    let mut slow = Track::new(src_rate, src_ch);
                    for i in 0..300 {
                        let sample = ((i * 971) % 60_000) as i32 - 30_000;
                        fast.samples.push_back(sample as i16);
                        slow.samples.push_back(sample as i16);
                    }
                    fast.samples.drain(..src_ch * 17);
                    slow.samples.drain(..src_ch * 17);
                    for i in 0..400 {
                        let sample = ((i * 523) % 60_000) as i32 - 30_000;
                        fast.samples.push_back(sample as i16);
                        slow.samples.push_back(sample as i16);
                    }
                    for chunk_frames in [64usize, 128, 256, 256] {
                        let mut out_fast = vec![9.0f32; chunk_frames * dst_ch];
                        let mut out_slow = vec![9.0f32; chunk_frames * dst_ch];
                        fast.fill(&mut out_fast, dst_ch, dst_rate);
                        fill_reference(&mut slow, &mut out_slow, dst_ch, dst_rate);
                        assert_eq!(out_fast, out_slow, "src_ch={src_ch} dst_ch={dst_ch} {src_rate}->{dst_rate}");
                        assert_eq!((fast.played, fast.samples.len(), fast.fraction.to_bits()), (slow.played, slow.samples.len(), slow.fraction.to_bits()));
                    }
                }
            }
        }
    }

    #[test]
    fn failed_spawn_clears_output_instead_of_leaving_opening() {
        assert!(!start_with(48_000, 2, |_, _| false));
        assert_eq!(client_sound_state(), FAILED);
        assert!(start_with(48_000, 2, |_, _| true));
        assert_eq!(client_sound_state(), OPENING);
        assert!(!start_with(48_000, 2, |_, _| false));
        assert_eq!(client_sound_state(), FAILED);
        client_sound_stop();
    }
}
