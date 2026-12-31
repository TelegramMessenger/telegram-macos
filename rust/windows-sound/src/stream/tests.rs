use super::*;
use std::f64::consts::TAU;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::SeqCst};

#[derive(Default)]
struct Log {
    written: Mutex<Vec<Vec<u8>>>,
    refuses: AtomicBool,
    plays_forever: AtomicBool,
    keeps_buffers: AtomicBool,
    stopped: AtomicBool,
    waits: AtomicU32,
    released: AtomicU32,
    closes: AtomicU32,
}

struct Fake(Arc<Log>);

impl Driver for Fake {
    type Block = ();

    fn block(&self, _: usize) -> Option<()> {
        Some(())
    }

    fn done(&self, _: &()) -> bool {
        !self.0.plays_forever.load(SeqCst)
    }

    fn write(&self, _: &mut (), pcm: &[u8]) -> bool {
        let accepted = !self.0.refuses.load(SeqCst);
        if accepted {
            held(&self.0.written).push(pcm.to_vec());
        }
        accepted
    }

    fn reset(&self) {}

    fn release(&self, _: &mut ()) -> Released {
        if self.0.keeps_buffers.load(SeqCst) {
            return released(33);
        }
        self.0.released.fetch_add(1, SeqCst);
        released(0)
    }

    fn close(&self) -> Released {
        self.0.closes.fetch_add(1, SeqCst);
        released(0)
    }

    fn set_stopped(&self, stopped: bool) {
        self.0.stopped.store(stopped, SeqCst);
    }

    fn wait(&self, _: u32) -> Woken {
        self.0.waits.fetch_add(1, SeqCst);
        if self.0.stopped.load(SeqCst) { Woken::Stop } else { Woken::Timeout }
    }

    fn nap(&self) {}
}

fn open() -> (Stream<Fake>, Arc<Log>) {
    let log = Arc::new(Log::default());
    let stream = Stream::new(44_100, 2, || Some(Fake(log.clone()))).unwrap();
    (stream, log)
}

fn feed(stream: &Stream<Fake>, speed: f64, gain: f32, byte: u8) -> bool {
    let count = stream.need(speed, gain);
    stream.write(&vec![byte; count])
}

#[test]
fn a_format_the_device_cannot_play_opens_no_device() {
    for (rate, channels) in [(0, 2), (44_100, 0), (44_100, 3)] {
        assert!(Stream::<Fake>::new(rate, channels, || panic!("opened")).is_none());
    }
}

#[test]
fn a_write_to_a_dead_device_fails() {
    let (stream, log) = open();
    log.plays_forever.store(true, SeqCst);
    for _ in 0..SLOTS {
        assert!(feed(&stream, 1.0, 1.0, 0));
    }
    assert!(!feed(&stream, 1.0, 1.0, 0));
    assert_eq!(log.waits.load(SeqCst), 10);
}

#[test]
fn a_failed_write_is_told_once() {
    let (stream, log) = open();
    log.refuses.store(true, SeqCst);
    assert!(!feed(&stream, 1.0, 1.0, 0));
    log.refuses.store(false, SeqCst);
    assert!(feed(&stream, 1.0, 1.0, 0));
    assert_eq!(held(&log.written).len(), 1);
}

#[test]
fn an_interrupt_stops_writes_until_the_stream_is_prepared_again() {
    let (stream, log) = open();
    stream.interrupt();
    assert!(!feed(&stream, 1.0, 1.0, 0));
    assert!(log.stopped.load(SeqCst));
    assert!(stream.prepare());
    assert!(feed(&stream, 1.0, 1.0, 0));
    assert!(!log.stopped.load(SeqCst));
}

#[test]
fn a_seek_leaves_nothing_behind() {
    let (stream, log) = open();
    for _ in 0..3 {
        assert!(feed(&stream, 2.0, 1.0, 1));
    }
    stream.reset();
    held(&log.written).clear();
    for _ in 0..3 {
        assert!(feed(&stream, 2.0, 1.0, 2));
    }
    assert!(held(&log.written).iter().flatten().all(|&byte| byte == 2));
}

#[test]
fn stretching_keeps_pitch_and_rate() {
    let (stream, log) = open();
    let mut frame = 0;
    for _ in 0..200 {
        let count = stream.need(1.5, 0.5);
        let input: Vec<u8> = (frame..frame + count / 4)
            .flat_map(|frame| {
                let sample = (18_000.0 * (TAU * 440.0 * frame as f64 / 44_100.0).sin()) as i16;
                [sample, sample].map(i16::to_le_bytes)
            })
            .flatten()
            .collect();
        frame += count / 4;
        assert!(stream.write(&input));
    }
    let left: Vec<i16> =
        held(&log.written).iter().flat_map(|pcm| pcm.as_chunks::<4>().0).map(|f| i16::from_le_bytes([f[0], f[1]])).collect();
    let steady = &left[2000..];
    let crossings = steady.windows(2).filter(|pair| pair[0] <= 0 && pair[1] > 0).count();
    let pitch = crossings as f64 * 44_100.0 / steady.len() as f64;
    let rate = frame as f64 / (1.5 * left.len() as f64);
    let peak = steady.iter().map(|sample| sample.unsigned_abs()).max().unwrap();
    assert!((415.0..465.0).contains(&pitch), "{pitch}");
    assert!((0.94..1.08).contains(&rate), "{rate}");
    assert!((7_000..11_000).contains(&peak), "{peak}");
}

#[test]
fn close_keeps_buffers_the_driver_plays() {
    let (stream, log) = open();
    log.keeps_buffers.store(true, SeqCst);
    stream.close();
    assert_eq!((log.released.load(SeqCst), log.closes.load(SeqCst)), (0, 0));
    assert!(!feed(&stream, 1.0, 1.0, 0));
    assert!(!stream.prepare());
}

#[test]
fn close_ends_the_device_when_the_driver_is_gone() {
    for gone in [2, 5, 6] {
        assert_eq!(released(gone), Released::Yes);
    }
    assert_eq!((released(33), released(1)), (Released::Playing, Released::No));
    let (stream, log) = open();
    stream.close();
    assert_eq!((log.released.load(SeqCst), log.closes.load(SeqCst)), (4, 1));
}
