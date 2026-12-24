use cpal::{
    Device, FromSample, Sample, SampleFormat, SizedSample, Stream, SupportedStreamConfig,
    platform::DeviceInner,
    traits::{DeviceTrait, HostTrait, StreamTrait},
};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::{HashMap, VecDeque},
    sync::{Arc, Condvar, LazyLock, Mutex, MutexGuard, PoisonError},
    thread,
    time::{Duration, Instant},
};
use windows::{
    Devices::Enumeration::{DeviceClass, DeviceInformation},
    Foundation::AsyncStatus,
    Security::Authorization::AppCapabilityAccess::{AppCapability, AppCapabilityAccessStatus},
    core::{HSTRING, Result},
};

const LONGEST_QUEUE: usize = 30;
const OPENING: Duration = Duration::from_secs(5);
const CHECK: Duration = Duration::from_millis(500);
const FIRST_SOUND: Duration = Duration::from_secs(10);
const STALLED: Duration = Duration::from_secs(2);
const LONGEST_SEARCH: Duration = Duration::from_secs(5);
const REPLACED: Duration = Duration::from_secs(2);

type Ready = extern "C" fn(u32);

#[derive(Clone, Copy, Debug, PartialEq)]
#[repr(u32)]
enum End {
    Denied = 1,
    Lost = 2,
    Unavailable = 3,
    Overrun = 4,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ClientRecorded {
    count: u32,
    end: u32,
    moved: bool,
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ClientOpened {
    rate: u32,
    end: u32,
}

#[derive(Default)]
struct Block {
    moved: bool,
    samples: VecDeque<i16>,
}

#[derive(Default)]
struct Queue {
    rate: u32,
    blocks: VecDeque<Block>,
    last: f32,
    position: f64,
    heard: Option<Instant>,
    end: Option<End>,
    opened: bool,
    lost: bool,
    closed: bool,
}

fn whole(sample: f32) -> i16 {
    (sample * 32_768.).round() as i16
}

impl Queue {
    fn follow(&mut self, rate: u32) {
        if self.rate == 0 {
            self.rate = rate;
        } else {
            self.blocks.push_back(Block { moved: true, ..Default::default() });
        }
        (self.last, self.position, self.heard, self.lost) = (0., 1., None, false);
    }

    fn write<T: Sample>(&mut self, input: &[T], channels: usize, rate: u32)
    where
        f32: FromSample<T>,
    {
        self.heard = Some(Instant::now());
        if self.end.is_some() || channels == 0 || rate == 0 || self.rate == 0 {
            return;
        }
        if self.blocks.is_empty() {
            self.blocks.push_back(Block::default());
        }
        let Some(block) = self.blocks.back_mut() else { return };
        let step = f64::from(rate) / f64::from(self.rate);
        for frame in input.chunks_exact(channels) {
            let sample = frame.iter().map(|sample| f32::from_sample(*sample)).sum::<f32>() / channels as f32;
            if rate == self.rate {
                block.samples.push_back(whole(sample));
                continue;
            }
            while self.position <= 1. {
                block.samples.push_back(whole(self.last + (sample - self.last) * self.position as f32));
                self.position += step;
            }
            self.position -= 1.;
            self.last = sample;
        }
        if self.blocks.iter().map(|block| block.samples.len()).sum::<usize>() > LONGEST_QUEUE * self.rate as usize {
            self.end = Some(End::Overrun);
        }
    }

    fn read(&mut self, output: &mut [i16]) -> ClientRecorded {
        while self.blocks.front().is_some_and(|block| block.samples.is_empty() && !block.moved) {
            self.blocks.pop_front();
        }
        let Some(block) = self.blocks.front_mut() else {
            return ClientRecorded { end: self.end.map_or(0, |end| end as u32), ..Default::default() };
        };
        let (count, moved) = (output.len().min(block.samples.len()), std::mem::take(&mut block.moved));
        for (value, sample) in output.iter_mut().zip(block.samples.drain(..count)) {
            *value = sample;
        }
        ClientRecorded { count: count as u32, end: 0, moved }
    }

    fn is_stalled(&self, opened: Instant) -> bool {
        self.lost || self.heard.map_or(opened.elapsed() > FIRST_SOUND, |heard| heard.elapsed() > STALLED)
    }
}

struct Recording {
    id: u32,
    ready: Ready,
    queue: Mutex<Queue>,
    changed: Condvar,
}

enum Next {
    Closed,
    Reopen,
    End(End),
}

static RECORDINGS: LazyLock<Mutex<HashMap<u32, Arc<Recording>>>> = LazyLock::new(Mutex::default);

fn is_denied() -> bool {
    let access = AppCapability::Create(&HSTRING::from("microphone")).and_then(|it| it.CheckAccess());
    access.is_ok_and(|access| matches!(access, AppCapabilityAccessStatus::DeniedBySystem | AppCapabilityAccessStatus::DeniedByUser))
}

fn name_of(endpoint: &str, class: DeviceClass) -> Result<Option<String>> {
    let endpoint = endpoint.to_lowercase();
    let (search, started) = (DeviceInformation::FindAllAsyncDeviceClass(class)?, Instant::now());
    while search.Status()? == AsyncStatus::Started && started.elapsed() < LONGEST_SEARCH {
        thread::sleep(Duration::from_millis(5));
    }
    for device in search.GetResults()? {
        if device.Id()?.to_string().to_lowercase().contains(&endpoint) {
            return Ok(Some(device.Name()?.to_string()));
        }
    }
    Ok(None)
}

fn only<T>(mut found: impl Iterator<Item = T>) -> Option<T> {
    found.next().filter(|_| found.next().is_none())
}

fn is_same(first: &Device, second: &Device) -> bool {
    let (DeviceInner::Wasapi(first), DeviceInner::Wasapi(second)) = (first.as_inner(), second.as_inner());
    first == second
}

fn find(endpoint: &str) -> Option<Device> {
    let host = cpal::default_host();
    if endpoint.is_empty() {
        return host.default_input_device();
    }
    let name = name_of(endpoint, DeviceClass::AudioCapture).ok()??;
    only(host.input_devices().ok()?.filter(|device| device.name().is_ok_and(|it| it == name)))
}

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(PoisonError::into_inner)
}

impl Recording {
    fn new(id: u32, ready: Ready) -> Arc<Self> {
        Arc::new(Self { id, ready, queue: Mutex::default(), changed: Condvar::new() })
    }

    fn wait(&self, time: Duration) -> bool {
        let queue = lock(&self.queue);
        let ended = |queue: &mut Queue| !(queue.closed || queue.lost || queue.end.is_some());
        let (queue, _) = self.changed.wait_timeout_while(queue, time, ended).unwrap_or_else(PoisonError::into_inner);
        !queue.closed
    }

    fn change(&self, body: impl FnOnce(&mut Queue)) {
        body(&mut lock(&self.queue));
        self.changed.notify_all();
    }

    fn build<T: SizedSample>(self: &Arc<Self>, device: &Device, format: &SupportedStreamConfig) -> Option<Stream>
    where
        f32: FromSample<T>,
    {
        let config = format.config();
        let (channels, rate) = (usize::from(config.channels), config.sample_rate.0);
        let (recorder, failed) = (self.clone(), self.clone());
        let heard = move |input: &[T], _: &cpal::InputCallbackInfo| {
            let mut queue = lock(&recorder.queue);
            if queue.closed {
                return;
            }
            queue.write(input, channels, rate);
            let ended = queue.end.is_some();
            drop(queue);
            if ended {
                recorder.changed.notify_all();
            } else {
                (recorder.ready)(recorder.id);
            }
        };
        let lost = move |_| failed.change(|queue| queue.lost = true);
        device.build_input_stream(&config, heard, lost, None).ok()
    }

    fn open(self: &Arc<Self>, device: &Device, format: &SupportedStreamConfig) -> Option<Stream> {
        let stream = match format.sample_format() {
            SampleFormat::F32 => self.build::<f32>(device, format),
            SampleFormat::I16 => self.build::<i16>(device, format),
            SampleFormat::U16 => self.build::<u16>(device, format),
            SampleFormat::I32 => self.build::<i32>(device, format),
            SampleFormat::U8 => self.build::<u8>(device, format),
            _ => None,
        }?;
        stream.play().ok()?;
        Some(stream)
    }

    fn replaced(&self, endpoint: &str, lost: &Device, was_heard: bool) -> Next {
        let started = Instant::now();
        while started.elapsed() < REPLACED {
            let is_back = was_heard && started.elapsed() >= CHECK;
            if find(endpoint).is_some_and(|device| is_back || !is_same(&device, lost)) {
                return Next::Reopen;
            }
            self.change(|queue| queue.lost = false);
            if !self.wait(CHECK) {
                return Next::Closed;
            }
        }
        Next::End(End::Lost)
    }

    fn listen(self: &Arc<Self>, endpoint: &str) -> Next {
        if is_denied() {
            return Next::End(End::Denied);
        }
        let Some(device) = find(endpoint) else { return Next::End(End::Unavailable) };
        let stream = device.default_input_config().ok().and_then(|format| {
            self.change(|queue| queue.follow(format.sample_rate().0));
            self.open(&device, &format)
        });
        let Some(stream) = stream else {
            return Next::End(if is_denied() { End::Denied } else { End::Unavailable });
        };
        self.change(|queue| queue.opened = true);
        let opened = Instant::now();
        while self.wait(CHECK) {
            let (end, stalled, was_heard) = {
                let queue = lock(&self.queue);
                (queue.end, queue.is_stalled(opened), queue.heard.is_some())
            };
            if let Some(end) = end {
                return Next::End(end);
            }
            if is_denied() {
                return Next::End(End::Denied);
            }
            if stalled {
                drop(stream);
                return self.replaced(endpoint, &device, was_heard);
            }
            if endpoint.is_empty() && find("").is_some_and(|current| !is_same(&current, &device)) {
                return Next::Reopen;
            }
        }
        Next::Closed
    }

    fn run(self: &Arc<Self>, endpoint: &str) {
        loop {
            match self.listen(endpoint) {
                Next::Closed => return,
                Next::Reopen => {}
                Next::End(end) => {
                    self.change(|queue| queue.end = Some(end));
                    if lock(&self.queue).opened {
                        (self.ready)(self.id);
                    }
                    return;
                }
            }
        }
    }
}

#[ffi_export]
pub fn client_microphone_open(id: u32, endpoint: char_p::Ref<'_>, ready: Ready) -> ClientOpened {
    let (recording, endpoint) = (Recording::new(id, ready), endpoint.to_str().to_owned());
    lock(&RECORDINGS).insert(id, recording.clone());
    let shared = recording.clone();
    if thread::Builder::new().name("microphone".into()).spawn(move || shared.run(&endpoint)).is_err() {
        lock(&RECORDINGS).remove(&id);
        return ClientOpened { rate: 0, end: End::Unavailable as u32 };
    }
    let waiting = |queue: &mut Queue| !queue.opened && queue.end.is_none();
    let (mut queue, _) = recording.changed.wait_timeout_while(lock(&recording.queue), OPENING, waiting).unwrap_or_else(PoisonError::into_inner);
    let end = queue.end.filter(|_| !queue.opened).or((!queue.opened).then_some(End::Unavailable));
    if let Some(end) = end {
        queue.closed = true;
        drop(queue);
        lock(&RECORDINGS).remove(&id);
        recording.changed.notify_all();
        return ClientOpened { rate: 0, end: end as u32 };
    }
    let rate = queue.rate;
    drop(queue);
    ready(id);
    ClientOpened { rate, end: 0 }
}

#[ffi_export]
pub fn client_microphone_read(id: u32, mut samples: slice::Mut<'_, i16>) -> ClientRecorded {
    let recording = lock(&RECORDINGS).get(&id).cloned();
    recording.map_or_else(ClientRecorded::default, |recording| lock(&recording.queue).read(&mut samples))
}

#[ffi_export]
pub fn client_microphone_close(id: u32) {
    let recording = lock(&RECORDINGS).remove(&id);
    if let Some(recording) = recording {
        recording.change(|queue| queue.closed = true);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU32, Ordering};

    static CALLS: AtomicU32 = AtomicU32::new(0);

    extern "C" fn ready(_: u32) {
        CALLS.fetch_add(1, Ordering::Relaxed);
    }

    fn queue(rate: u32) -> Queue {
        let mut queue = Queue::default();
        queue.follow(rate);
        queue
    }

    fn drain(queue: &mut Queue, size: usize) -> Vec<(bool, Vec<i16>)> {
        let mut parts = Vec::new();
        loop {
            let mut output = vec![9; size];
            let read = queue.read(&mut output);
            if read.count == 0 && !read.moved {
                return parts;
            }
            output.truncate(read.count as usize);
            parts.push((read.moved, output));
        }
    }

    #[test]
    fn channels_become_one_and_the_order_stays() {
        let mut queue = queue(48_000);
        queue.write(&[0.25f32, 0.75, 0.5, 0.], 2, 48_000);
        queue.write(&[-1f32, -0.5], 2, 48_000);
        assert_eq!(drain(&mut queue, 2), [(false, vec![16_384, 8_192]), (false, vec![-24_576])]);
    }

    #[test]
    fn loud_sound_is_limited_and_whole_numbers_stay_the_same() {
        let mut queue = queue(16_000);
        queue.write(&[i16::MIN, -1, 0, 12_345, i16::MAX], 1, 16_000);
        queue.write(&[-2f32, 2.], 1, 16_000);
        assert_eq!(drain(&mut queue, 8), [(false, vec![i16::MIN, -1, 0, 12_345, i16::MAX, i16::MIN, i16::MAX])]);
    }

    #[test]
    fn another_device_is_announced_and_keeps_the_first_rate() {
        for (rate, size) in [(16_000, 160), (44_100, 441), (96_000, 960)] {
            let mut queue = queue(48_000);
            queue.write(&[0.5f32], 1, 48_000);
            queue.follow(rate);
            for _ in 0..100 {
                queue.write(&vec![0.25f32; size], 1, rate);
            }
            let parts = drain(&mut queue, 1 << 20);
            assert_eq!((parts.len(), &parts[0], parts[1].0), (2, &(false, vec![16_384]), true));
            assert!(parts[1].1.len().abs_diff(48_000) <= 3, "{rate}: {}", parts[1].1.len());
            assert!(parts[1].1[6..].iter().all(|sample| *sample == 8_192));
        }
    }

    #[test]
    fn another_rate_interpolates_across_buffers() {
        let mut queue = queue(48_000);
        queue.follow(24_000);
        queue.write(&[0.1f32, 0.2], 1, 24_000);
        queue.write(&[0.3f32], 1, 24_000);
        let expected = [0.1f32, 0.15, 0.2, 0.25, 0.3].map(whole).to_vec();
        assert_eq!(drain(&mut queue, 16), [(true, expected)]);
    }

    #[test]
    fn a_silent_new_device_is_announced_before_its_sound() {
        let mut queue = queue(48_000);
        queue.follow(48_000);
        assert_eq!(drain(&mut queue, 4), [(true, vec![])]);
        queue.write(&[0f32], 1, 48_000);
        assert_eq!(drain(&mut queue, 4), [(false, vec![0])]);
    }

    #[test]
    fn the_end_comes_after_the_last_sample() {
        let mut queue = queue(48_000);
        queue.write(&[0.5f32], 1, 48_000);
        queue.end = Some(End::Lost);
        let mut output = [0; 4];
        assert_eq!(queue.read(&mut output), ClientRecorded { count: 1, end: 0, moved: false });
        assert_eq!(queue.read(&mut output), ClientRecorded { count: 0, end: End::Lost as u32, moved: false });
    }

    #[test]
    fn a_reader_that_never_comes_ends_the_recording() {
        let (mut queue, second) = (queue(8_000), vec![0f32; 8_000]);
        for _ in 0..40 {
            queue.write(&second, 1, 8_000);
        }
        assert_eq!(queue.end, Some(End::Overrun));
        assert_eq!(drain(&mut queue, 1 << 20)[0].1.len(), 31 * 8_000);
    }

    #[test]
    fn a_silent_line_is_lost_sooner_than_a_slow_start() {
        let past = |seconds| Instant::now().checked_sub(Duration::from_secs(seconds)).unwrap();
        let queue = |heard| Queue { heard, ..Default::default() };
        assert!(!queue(None).is_stalled(past(5)) && queue(None).is_stalled(past(11)));
        assert!(!queue(Some(past(1))).is_stalled(past(60)) && queue(Some(past(3))).is_stalled(past(60)));
        assert!(Queue { lost: true, ..Default::default() }.is_stalled(Instant::now()));
    }

    #[test]
    fn two_devices_with_one_name_are_not_guessed() {
        assert_eq!([only([1].into_iter()), only([1, 2].into_iter()), only([].into_iter())], [Some(1), None, None]);
    }

    #[test]
    fn an_unknown_device_fails_at_once_and_closing_is_harmless() {
        let started = Instant::now();
        let opened = client_microphone_open(7, c"{0.0.1.00000000}.{none}".into(), ready);
        assert!(opened.rate == 0 && [End::Denied as u32, End::Unavailable as u32].contains(&opened.end), "{opened:?}");
        assert!(started.elapsed() < OPENING);
        client_microphone_close(7);
        assert_eq!(client_microphone_read(7, (&mut [0i16; 8][..]).into()), ClientRecorded::default());
        assert_eq!(CALLS.load(Ordering::Relaxed), 0);
    }

    fn record(recording: &Recording, time: Duration) -> (f64, i32) {
        let (started, mut length, mut peak, mut output) = (Instant::now(), 0., 0, vec![0i16; 4_800]);
        while started.elapsed() < time {
            let read = lock(&recording.queue).read(&mut output);
            assert_eq!(read.end, 0, "{read:?}");
            if read.count == 0 {
                thread::sleep(Duration::from_millis(10));
                continue;
            }
            length += f64::from(read.count) / f64::from(lock(&recording.queue).rate);
            peak = output[..read.count as usize].iter().fold(peak, |peak, sample| peak.max(i32::from(*sample).abs()));
        }
        (length, peak)
    }

    #[test]
    #[ignore = "plays a very quiet tone on the default output"]
    fn ten_seconds_of_the_computers_own_sound_are_recorded() {
        let device = cpal::default_host().default_output_device().unwrap();
        let format = device.default_output_config().unwrap();
        let (config, mut phase) = (format.config(), 0f32);
        let (channels, step) = (usize::from(config.channels), 440. * std::f32::consts::TAU / config.sample_rate.0 as f32);
        let tone = move |output: &mut [f32], _: &cpal::OutputCallbackInfo| {
            for frame in output.chunks_mut(channels) {
                phase = (phase + step) % std::f32::consts::TAU;
                frame.fill(phase.sin() * 0.002);
            }
        };
        let player = device.build_output_stream(&config, tone, |_| {}, None).unwrap();
        player.play().unwrap();
        thread::sleep(Duration::from_millis(500));
        let recording = Recording::new(1, ready);
        recording.change(|queue| queue.follow(format.sample_rate().0));
        let _stream = recording.open(&device, &format).unwrap();
        let (length, peak) = record(&recording, Duration::from_secs(10));
        println!("{length:.3} s, peak {peak}, {format:?}");
        assert!((length - 10.).abs() < 0.2 && peak > 30);
        let names: Vec<_> = cpal::default_host().output_devices().unwrap().map(|device| device.name().unwrap()).collect();
        let search = DeviceInformation::FindAllAsyncDeviceClass(DeviceClass::AudioRender).unwrap();
        thread::sleep(Duration::from_secs(1));
        let found = search.GetResults().unwrap();
        assert!(found.Size().unwrap() > 0);
        for device in found {
            let (id, name) = (device.Id().unwrap().to_string(), device.Name().unwrap().to_string());
            let endpoint = id.split('#').find(|part| part.starts_with("{0.0.0.")).or_else(|| id.split('#').nth(2)).unwrap();
            assert_eq!(name_of(endpoint, DeviceClass::AudioRender).unwrap(), Some(name.clone()));
            assert!(names.contains(&name), "{name} isn't in {names:?}");
        }
    }

    #[test]
    #[ignore = "needs a microphone"]
    fn ten_seconds_of_a_microphone_are_recorded() {
        let opened = client_microphone_open(9, c"".into(), ready);
        assert_eq!(opened.end, 0);
        let recording = lock(&RECORDINGS).get(&9).cloned().unwrap();
        while lock(&recording.queue).heard.is_none() {
            assert_eq!(lock(&recording.queue).end, None);
            thread::sleep(Duration::from_millis(10));
        }
        let (length, peak) = record(&recording, Duration::from_secs(10));
        client_microphone_close(9);
        println!("{length:.3} s, peak {peak}, {opened:?}");
        assert!((length - 10.).abs() < 0.3 && peak > 0);
    }

    #[test]
    fn queue_ignores_zero_channels_or_zero_rate() {
        let mut queue = Queue::default();
        queue.write(&[0.5f32, -0.5], 2, 48_000);
        queue.follow(48_000);
        queue.write(&[0.5f32, -0.5], 0, 48_000);
        queue.write(&[0.5f32, -0.5], 2, 0);
        let mut out = [0i16; 4];
        assert_eq!(queue.read(&mut out).count, 0);
    }
}
