use portable_sound_queue::{CopySpan, Output, Queue, Render};
use std::collections::HashMap;
use std::io::{self, BufRead};
use std::time::{Duration, Instant};

struct Clock {
    now: f64,
    speed: f64,
    anchor_seconds: f64,
    anchor_time: f64,
    reached: f64,
    limit: f64,
    notifications: usize,
}

impl Clock {
    fn new() -> Self {
        Self {
            now: 0.0, speed: 0.0, anchor_seconds: 0.0, anchor_time: 0.0,
            reached: 0.0, limit: f64::INFINITY, notifications: 0,
        }
    }

    fn set_rate_at(&mut self, rate: f64, seconds: f64) {
        if seconds.is_finite() {
            self.reached = seconds;
            self.limit = f64::INFINITY;
            self.anchor(seconds);
        } else {
            let at = self.seconds();
            self.anchor(at);
        }
        if rate.is_finite() { self.speed = 0.0_f64.max(rate); }
        self.notifications += 1;
    }

    fn follow(&mut self, end: f64, position: impl FnOnce(f64) -> f64) -> bool {
        let estimate = self.running();
        let resumed = end > self.limit && self.reached.max(estimate) >= self.limit;
        self.anchor(position(estimate));
        self.limit = end;
        resumed
    }

    fn hold(&mut self, held: bool) {
        let at = self.seconds();
        self.anchor(at);
        self.limit = if held { at } else { f64::INFINITY };
    }

    fn anchor(&mut self, value: f64) {
        self.anchor_seconds = value;
        self.anchor_time = self.now;
    }

    fn running(&self) -> f64 {
        self.anchor_seconds + (self.now - self.anchor_time) * self.speed
    }

    fn seconds(&mut self) -> f64 {
        self.reached = self.reached.max(self.running().min(self.limit));
        self.reached
    }

    fn rate(&mut self) -> f64 {
        if self.limit.is_finite() && self.seconds() >= self.limit { 0.0 } else { self.speed }
    }
}

struct Pcm {
    width: usize,
    chunks: HashMap<u64, std::sync::Arc<[u8]>>,
    output: Vec<u8>,
}

impl Output for Pcm {
    type Token = u64;

    fn copy(&mut self, span: CopySpan<u64>) {
        let n = span.frames * self.width;
        let s = span.source_frame * self.width;
        let d = span.destination_frame * self.width;
        self.output[d..d+n].copy_from_slice(&self.chunks[&span.token][s..s+n]);
    }

    fn retire(&mut self, token: u64) {
        assert!(self.chunks.remove(&token).is_some());
    }
}

struct State {
    queue: Queue<u64>,
    clock: Clock,
    pcm: Pcm,
    muted: bool,
    level: f32,
    room: usize,
    gains: usize,
    flushes: usize,
    next: u64,
}

impl State {
    fn new(rate: i64, channels: usize, capacity: usize) -> Self {
        Self {
            queue: Queue::new(rate).unwrap(), clock: Clock::new(),
            pcm: Pcm { width: channels*2, chunks: HashMap::new(), output: vec![0xCC; capacity] },
            muted: false, level: 1.0, room: 0, gains: 0, flushes: 0, next: 0,
        }
    }

    fn append(&mut self, pcm: std::sync::Arc<[u8]>, seconds: f64) {
        let id = self.next;
        self.next += 1;
        if self.queue.append(id, pcm.len()/self.pcm.width, seconds) {
            assert!(self.pcm.chunks.insert(id, pcm).is_none());
        }
    }

    fn render(&mut self, count: isize, paint: bool) -> (usize, usize) {
        if paint { self.pcm.output.fill(0xCC); }
        let space = (count.max(0) as usize).min(self.pcm.output.len());
        self.pcm.output[..space].fill(0);
        let room = self.queue.render(space / self.pcm.width,
            self.clock.now, self.clock.speed, || self.clock.seconds(), &mut self.pcm);
        let frames = match room {
            Render::Empty => 0,
            Render::Starved { notify, release_clock } => {
                if release_clock { self.clock.hold(false); }
                if notify { self.clock.notifications += 1; }
                0
            }
            Render::Filled { frames, follow } => {
                let resumed = self.clock.follow(follow.until, |estimate| {
                    self.queue.finish_follow(follow, estimate)
                });
                if follow.starting || resumed { self.clock.notifications += 1; }
                frames
            }
        };
        self.room += 1;
        (frames * self.pcm.width, space)
    }

    fn tick(&mut self) {
        let released = self.queue.tick(self.clock.now, self.clock.speed, |release, read| {
            if release { self.clock.hold(false); }
            if read { self.clock.seconds() } else { f64::NAN }
        }, &mut self.pcm);
        if released { self.clock.notifications += 1; }
        self.room += 1;
    }

    fn operation(&mut self, op: &str, random_noninitial: bool) -> Option<(usize, usize)> {
        let (kind, args) = op.split_at(1);
        match kind {
            "a" => {
                let (size, data) = args.split_once('@').unwrap();
                let (timestamp, seed) = data.split_once(':').unwrap();
                let size = size.parse().unwrap();
                let ts = float(timestamp);
                if random_noninitial && ts.abs() < 1e15 { self.clock.seconds(); }
                self.append(payload(size, seed.parse().unwrap()), ts);
            }
            "r" => return Some(self.render(args.parse().unwrap(), true)),
            "t" => self.tick(),
            "x" => self.queue.close(&mut self.pcm),
            "f" => {
                if self.queue.flush(self.clock.speed, || self.clock.now, &mut self.pcm) {
                    self.clock.hold(true);
                }
                self.flushes += 1;
                self.room += 1;
            }
            "h" => { self.queue.hold(Some(self.clock.now)); self.clock.hold(true); }
            "p" => self.queue.pause(),
            "m" => self.queue.measure_again(),
            "u" => self.queue.forget(),
            "q" => {
                if self.queue.play_silently() {
                    self.clock.hold(false);
                    self.clock.notifications += 1;
                }
            }
            "s" => {
                let (at, rate) = args.split_once(':').unwrap();
                if random_noninitial { self.clock.seconds(); }
                self.clock.set_rate_at(float(rate), float(at));
            }
            "v" => {
                let (level, muted) = args.split_once(':').unwrap();
                self.muted = muted == "1";
                self.level = f32::from_bits(u32::from_str_radix(level, 16).unwrap());
                self.gains += 2;
            }
            _ => panic!("unknown operation: {op}"),
        }
        None
    }
}

fn float(s: &str) -> f64 { f64::from_bits(u64::from_str_radix(s, 16).unwrap()) }

fn payload(n: usize, seed: u8) -> std::sync::Arc<[u8]> {
    (0..n).map(|i| seed.wrapping_add((i as u8).wrapping_mul(29)))
        .collect::<Vec<_>>().into()
}

fn nibble(x: u8) -> u8 {
    match x {
        b'0'..=b'9' => x-b'0',
        b'a'..=b'f' => x-b'a'+10,
        _ => panic!("bad hex"),
    }
}

fn compare(source: impl BufRead) {
    let mut previous = i64::MIN;
    let mut active = None;
    let mut records = 0;
    let mut renders = 0;
    let mut exact_bytes = 0;
    let mut full = false;
    for entry in source.lines() {
        let line = entry.unwrap();
        if line.starts_with('#') {
            if line.ends_with("pcm=bytes") { full = true; }
            continue;
        }
        assert!(full, "the trace must contain full PCM, not a digest");
        let parts: Vec<_> = line.split('\t').collect();
        assert_eq!(parts.len(), 15);
        let id: i64 = parts[0].parse().unwrap();
        let step: i64 = parts[1].parse().unwrap();
        if id != previous {
            let capacity = match id { -1 => 64, -2 => 128, _ => 8192 };
            active = Some(State::new(parts[2].parse().unwrap(), parts[3].parse().unwrap(), capacity));
            previous = id;
        }
        let s = active.as_mut().unwrap();
        s.clock.now = float(parts[4]);
        let context = (id, step, parts[5]);
        let mut rendered = None;
        for op in parts[5].split(',') {
            if let Some(render) = s.operation(op, id >= 0 && step >= 0) {
                rendered = Some(render);
            }
        }
        if let Some((filled, space)) = rendered {
            renders += 1;
            exact_bytes += space;
            assert_eq!(filled, parts[6].parse::<usize>().unwrap(), "{context:?} filled");
            assert_eq!(space * 2, parts[7].len(), "{context:?} length");
            for (i, (actual, pair)) in s.pcm.output[..space].iter()
                .zip(parts[7].as_bytes().chunks_exact(2)).enumerate()
            {
                let expected = nibble(pair[0])*16 + nibble(pair[1]);
                assert_eq!(*actual, expected, "{context:?} PCM byte {i}");
            }
            match s.pcm.output.get(space) {
                Some(tail) => assert_eq!(*tail, u8::from_str_radix(parts[8], 16).unwrap(), "{context:?} guard"),
                None => assert_eq!(parts[8], "-", "{context:?} missing guard"),
            }
        } else {
            assert_eq!(&parts[6..9], &["-", "-", "-"], "{context:?} nonrender");
        }
        assert_eq!(s.clock.seconds().to_bits(), float(parts[9]).to_bits(), "{context:?} clock.seconds");
        assert_eq!(s.clock.rate().to_bits(), float(parts[10]).to_bits(), "{context:?} clock.rate");
        assert_eq!(s.clock.speed.to_bits(), float(parts[11]).to_bits(), "{context:?} requested");
        assert_eq!(u8::from(s.queue.has_room()), parts[12].parse::<u8>().unwrap(), "{context:?} room");
        let gain = if s.muted { 0.0 } else { s.level };
        assert_eq!(gain.to_bits(), u32::from_str_radix(parts[13], 16).unwrap(), "{context:?} gain");
        let expected_counts: Vec<_> = parts[14].split(',').map(|x| x.parse::<usize>().unwrap()).collect();
        assert_eq!([s.clock.notifications,s.room,s.gains,s.flushes].as_slice(), expected_counts.as_slice(), "{context:?} observers");
        records += 1;
    }
    assert!(records > 0 && renders > 0);
    println!("full PCM and clock parity: {records} records, {renders} renders, {exact_bytes} bytes");
}

struct Workload(&'static str, usize, usize, usize, f64, usize, usize, usize);
const WORK: &[Workload] = &[
    Workload("mono_20ms", 1, 960, 960, 1.0, 4000, 0, 0),
    Workload("stereo_10ms", 2, 480, 480, 1.0, 8000, 0, 0),
    Workload("stereo_fragmented_10ms", 2, 32, 480, 1.0, 8000, 0, 0),
    Workload("stereo_gaps_10ms", 2, 480, 480, 1.25, 8000, 480, 11),
];

fn bench(w: &Workload, calls: usize) -> (Duration, Duration, usize) {
    let Workload(_, channels, chunk, callback, rate, _, gap, skip) = *w;
    let mut s = State::new(48_000, channels, callback*channels*2);
    let at = |frame: usize| frame as f64 / 48_000.0;
    let payload = payload(chunk*channels*2, 1);
    s.clock.set_rate_at(rate, 0.0);
    let cap = s.pcm.output.len();
    let mut next = 0;
    let mut sum = 0;
    let mut render_time = Duration::ZERO;
    let start = Instant::now();
    for i in 0..calls {
        s.clock.now = at(i*callback)/rate;
        while next < i*callback+48_000 {
            if skip == 0 || (next/chunk) % skip != 0 {
                s.append(payload.clone(), at(next));
            } else { next += gap; }
            next += chunk;
        }
        let before = Instant::now();
        let (filled, _) = s.render(cap as isize, false);
        render_time += before.elapsed();
        sum += filled + usize::from(s.pcm.output[0]);
        if i%23 == 0 { s.tick(); }
    }
    (render_time, start.elapsed(), sum)
}

fn main() {
    let args: Vec<_> = std::env::args().collect();
    if args.get(1).is_some_and(|s| s == "bench") {
        for w in WORK.iter().filter(|w| args.get(2).is_none_or(|s| s == w.0)) {
            _ = bench(w, 500);
            let results: Vec<_> = (0..9).map(|_| bench(w, w.5)).collect();
            let time = |field: fn(&(Duration, Duration, usize)) -> Duration| {
                let mut values: Vec<_> = results.iter().map(|x| field(x).as_secs_f64()*1e6/w.5 as f64).collect();
                values.sort_unstable_by(f64::total_cmp);
                values[4]
            };
            assert!(results.iter().all(|x| x.2 == results[0].2));
            println!("{} callbacks_per_sample={} render_median_us={:.5} pipeline_median_us={:.5} checksum={}",
                w.0,w.5,time(|x| x.0),time(|x| x.1),results[0].2);
        }
    } else {
        compare(io::stdin().lock());
    }
}

#[test]
fn unchanged_swift_golden_matches_pcm_and_clock_exactly() {
    compare(std::io::Cursor::new(include_bytes!("../tests/swift.tsv")));
}
