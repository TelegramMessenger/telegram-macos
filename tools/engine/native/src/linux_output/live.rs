use super::*;
use std::{
    f32::consts::TAU,
    process::Command as Process,
    sync::atomic::{AtomicBool, AtomicUsize, Ordering},
    time::{Duration, Instant},
};

const RATE: usize = 48_000;
const LEAD: usize = 4_800;

struct Voice {
    next: usize,
    sent: usize,
    refused: usize,
    limit: usize,
    pattern: fn(usize) -> (i16, i16),
    channels: usize,
}

static VOICES: Mutex<BTreeMap<u32, Voice>> = Mutex::new(BTreeMap::new());

extern "C" fn feed(id: u32) {
    let mut voices = lock(&VOICES);
    let Some(voice) = voices.get_mut(&id) else { return };
    for _ in 0..16 {
        let wanted = client_output_need(id) / (voice.channels * 2);
        if wanted == 0 {
            break;
        }
        let mut bytes = Vec::with_capacity(wanted * voice.channels * 2);
        for _ in 0..wanted {
            let (left, right) = if voice.next < voice.limit { (voice.pattern)(voice.next) } else { (0, 0) };
            voice.next += 1;
            bytes.extend(left.to_le_bytes());
            if voice.channels == 2 {
                bytes.extend(right.to_le_bytes());
            }
        }
        let accepted = client_output_put(id, (&bytes[..]).into());
        if accepted < 0 {
            break;
        }
        voice.refused += bytes.len() - accepted as usize;
        voice.sent += wanted;
    }
}

fn voice(id: u32, channels: usize, limit: usize, pattern: fn(usize) -> (i16, i16)) {
    lock(&VOICES).insert(id, Voice { next: 0, sent: 0, refused: 0, limit, pattern, channels });
}

fn open_voice(id: u32, channels: u32, gain: f32, speed: f64) {
    assert_eq!(client_output_open(id, RATE as u32, channels, feed), 0, "no sound server: start one and set PULSE_SERVER");
    client_output_gain(id, gain);
    client_output_speed(id, speed);
    feed(id);
    client_output_run(id, true);
}

fn ramp(frame: usize) -> (i16, i16) {
    if frame < LEAD {
        return (-7, 7);
    }
    let left = ((frame - LEAD) % 20_000) as i16 + 1;
    (left, -left)
}

fn small(frame: usize) -> (i16, i16) {
    if frame < LEAD { (-7, 0) } else { (((frame - LEAD) % 5_000) as i16 + 1, 0) }
}

fn small_right(frame: usize) -> (i16, i16) {
    if frame < LEAD { (0, 7) } else { (0, -(((frame - LEAD) % 7_000) as i16 + 1)) }
}

fn old_sound(frame: usize) -> (i16, i16) {
    let value = (frame % 20_000) as i16 + 1;
    (value, value)
}

fn new_sound(frame: usize) -> (i16, i16) {
    let value = -((frame % 20_000) as i16 + 1);
    (value, value)
}

fn tone(frame: usize) -> (i16, i16) {
    let value = (12_000. * (TAU * 440. * (frame as f32 / RATE as f32)).sin()) as i16;
    (value, value)
}

struct Recorder {
    heard: Arc<Mutex<Vec<i16>>>,
    hangup: UnixStream,
}

impl Recorder {
    fn new() -> Self {
        awake();
        let mut server = server().unwrap();
        let source = env::var("SOUND_MONITOR").unwrap_or("nul.monitor".into());
        let reply: protocol::CreateRecordStreamReply = server
            .ask(&Command::CreateRecordStream(protocol::RecordStreamParams {
                sample_spec: protocol::SampleSpec { format: protocol::SampleFormat::S16Le, channels: 2, sample_rate: RATE as u32 },
                channel_map: protocol::ChannelMap::stereo(),
                source_name: Some(CString::new(source).unwrap()),
                buffer_attr: protocol::stream::BufferAttr { fragment_size: 1920, ..Default::default() },
                flags: protocol::stream::StreamFlags { adjust_latency: true, ..Default::default() },
                ..Default::default()
            }))
            .unwrap();
        server.connection.get_ref().set_read_timeout(None).unwrap();
        let hangup = server.connection.get_ref().try_clone().unwrap();
        let heard = Arc::new(Mutex::new(Vec::new()));
        let shared = heard.clone();
        thread::spawn(move || {
            let mut message = Vec::new();
            while let Ok(header) = protocol::read_descriptor(&mut server.connection) {
                message.resize(header.length as usize, 0);
                if server.connection.read_exact(&mut message).is_err() {
                    break;
                }
                if header.channel == reply.channel {
                    lock(&shared).extend(message.as_chunks::<2>().0.iter().copied().map(i16::from_le_bytes));
                }
            }
        });
        Recorder { heard, hangup }
    }

    fn finish(self) -> Vec<i16> {
        thread::sleep(Duration::from_millis(300));
        let _ = self.hangup.shutdown(Shutdown::Both);
        thread::sleep(Duration::from_millis(50));
        std::mem::take(&mut *lock(&self.heard))
    }
}

fn sound_start(samples: &[i16]) -> usize {
    samples.chunks(2).position(|frame| frame[0] > 0).unwrap_or(0)
}

fn mismatches(samples: &[i16], start: usize, frames: usize, expected: impl Fn(usize) -> (i16, i16)) -> usize {
    (0..frames)
        .filter(|&frame| {
            let at = (start + frame) * 2;
            samples.get(at..at + 2).is_none_or(|heard| (heard[0], heard[1]) != expected(frame))
        })
        .count()
}

fn say(text: impl AsRef<str>) {
    eprintln!("MEASURED {}", text.as_ref());
}

fn pactl(arguments: &[&str]) -> String {
    let program = env::var("PACTL").unwrap_or("pactl".into());
    let output = Process::new(program).args(arguments).output().unwrap();
    String::from_utf8_lossy(&output.stdout).trim().to_string()
}

fn wait_until(limit: Duration, mut done: impl FnMut() -> bool) -> bool {
    let start = Instant::now();
    while start.elapsed() < limit {
        if done() {
            return true;
        }
        thread::sleep(Duration::from_millis(20));
    }
    done()
}

fn awake() {
    static KEEPER: std::sync::Once = std::sync::Once::new();
    KEEPER.call_once(|| {
        voice(9999, 2, 0, ramp);
        open_voice(9999, 2, 1., 1.);
        thread::sleep(Duration::from_millis(1500));
    });
}

fn finish_voice(id: u32) -> usize {
    client_output_close(id);
    lock(&VOICES).remove(&id).map_or(0, |voice| voice.sent)
}

#[test]
#[ignore = "needs a sound server"]
fn live_1_the_monitor_hears_exactly_what_was_sent() {
    assert!(client_output_served());
    let seconds = env::var("SOUND_SECONDS").ok().and_then(|text| text.parse().ok()).unwrap_or(5);
    let frames = RATE * seconds;
    let recorder = Recorder::new();
    let started = Instant::now();
    voice(1, 2, frames, ramp);
    open_voice(1, 2, 1., 1.);
    let mut progress = Vec::new();
    assert!(wait_until(Duration::from_secs(seconds as u64 + 10), || {
        let next = lock(&VOICES)[&1].next;
        if progress.last().is_none_or(|last: &(f64, usize)| started.elapsed().as_secs_f64() - last.0 >= 0.5) {
            progress.push((started.elapsed().as_secs_f64(), next));
        }
        next >= frames + 4_800
    }));
    let wall = started.elapsed().as_secs_f64();
    say(format!("progress (seconds, frames fed): {:?}", progress.iter().take(8).map(|(at, next)| (format!("{at:.2}"), *next)).collect::<Vec<_>>()));
    let played = client_output_played(1);
    let sent = finish_voice(1);
    let heard = recorder.finish();
    let start = sound_start(&heard);
    let wrong = mismatches(&heard, start, frames - LEAD, |frame| ramp(frame + LEAD));
    let gaps = heard[start * 2..(start + frames - LEAD) * 2].chunks(2).filter(|frame| *frame == [0, 0]).count();
    say(format!("sent {sent} frames, heard from {start}: {wrong} frames differ, {gaps} silent frames inside, wall {wall:.3} s for {seconds} s of sound, played() {played:.3} s"));
    let first = |from: usize| heard[from * 2..from * 2 + 12].to_vec();
    say(format!("total heard {} frames, first heard {:?}, expected first {:?}", heard.len() / 2, first(start), (0..6).map(ramp).collect::<Vec<_>>()));
    let gap = heard[start * 2..].chunks(2).position(|frame| frame == [0, 0]);
    say(format!("first silent frame after the start: {gap:?}, around it {:?}", gap.map(|at| heard[(start + at).saturating_sub(3) * 2..(start + at + 3) * 2].to_vec())));
    assert_eq!((wrong, gaps), (0, 0));
    assert!(sent >= frames);
    assert!(heard.chunks(2).skip(start + frames - LEAD).take(RATE / 20).all(|frame| frame == [0, 0]));
}

#[test]
#[ignore = "needs a sound server"]
fn live_2_two_outputs_are_mixed_by_the_server_each_in_its_own_channel() {
    let recorder = Recorder::new();
    voice(2, 2, RATE * 3, small);
    voice(3, 2, RATE * 3, small_right);
    open_voice(2, 2, 1., 1.);
    thread::sleep(Duration::from_millis(500));
    open_voice(3, 2, 1., 1.);
    assert!(wait_until(Duration::from_secs(10), || lock(&VOICES)[&2].next >= RATE * 3 + 4_800 && lock(&VOICES)[&3].next >= RATE * 3 + 4_800));
    finish_voice(2);
    finish_voice(3);
    let heard = recorder.finish();
    let lefts = heard.chunks(2).map(|frame| frame[0]).filter(|value| *value > 0).collect::<Vec<_>>();
    let rights = heard.chunks(2).map(|frame| frame[1]).filter(|value| *value < 0).collect::<Vec<_>>();
    let wrong = |values: &[i16], pattern: fn(usize) -> (i16, i16), pick: fn((i16, i16)) -> i16| {
        values.iter().enumerate().filter(|(index, value)| **value != pick(pattern(*index + LEAD))).count()
    };
    say(format!("left {} frames, right {} frames, wrong {} and {}", lefts.len(), rights.len(), wrong(&lefts, small, |pair| pair.0), wrong(&rights, small_right, |pair| pair.1)));
    assert_eq!((lefts.len(), rights.len()), (RATE * 3 - LEAD, RATE * 3 - LEAD));
    assert_eq!((wrong(&lefts, small, |pair| pair.0), wrong(&rights, small_right, |pair| pair.1)), (0, 0));
}

#[test]
#[ignore = "needs a sound server"]
fn live_3_gain_is_per_output_and_exact() {
    let recorder = Recorder::new();
    voice(4, 2, RATE * 3, ramp);
    open_voice(4, 2, 0.5, 1.);
    assert!(wait_until(Duration::from_secs(10), || lock(&VOICES)[&4].next >= RATE * 3 + 4_800));
    finish_voice(4);
    let heard = recorder.finish();
    let start = sound_start(&heard);
    let half = |value: i16| i32::from((f32::from(value) * 0.5).round() as i16);
    let wrong = (0..RATE * 3 - LEAD)
        .filter(|&frame| {
            heard
                .get((start + frame) * 2..(start + frame) * 2 + 2)
                .is_none_or(|heard| (i32::from(heard[0]), i32::from(heard[1])) != (half(ramp(frame + LEAD).0), half(ramp(frame + LEAD).1)))
        })
        .count();
    say(format!("{} frames compared at the level 0.5, {wrong} differ", RATE * 3 - LEAD));
    assert_eq!(wrong, 0);
}

#[test]
#[ignore = "needs a sound server"]
fn live_3b_a_pause_keeps_the_order_and_loses_next_to_nothing() {
    let recorder = Recorder::new();
    voice(14, 2, RATE * 3, ramp);
    open_voice(14, 2, 1., 1.);
    thread::sleep(Duration::from_millis(1000));
    client_output_run(14, false);
    thread::sleep(Duration::from_millis(600));
    client_output_run(14, true);
    feed(14);
    assert!(wait_until(Duration::from_secs(10), || lock(&VOICES)[&14].next >= RATE * 3 + 4_800));
    finish_voice(14);
    let heard = recorder.finish();
    let values = heard.chunks(2).filter(|frame| frame[0] > 0).map(|frame| i32::from(frame[0])).collect::<Vec<_>>();
    let jumps = values.windows(2).map(|pair| (pair[1] - pair[0]).rem_euclid(20_000)).filter(|step| *step != 1).collect::<Vec<_>>();
    let longest = heard.chunks(2).fold((0, 0), |(longest, run), frame| if frame == [0, 0] { (longest.max(run + 1), run + 1) } else { (longest, 0) }).0;
    say(format!("{} of {} ramp frames heard, jumps {jumps:?}, longest silence {longest} frames", values.len(), RATE * 3 - LEAD));
    assert!(jumps.len() <= 1 && jumps.iter().all(|jump| *jump <= 600));
    assert!(values.len() + 600 >= RATE * 3 - LEAD);
    assert!(longest >= RATE / 2 - RATE / 20);
}

#[test]
#[ignore = "needs a sound server"]
fn live_4_after_a_seek_nothing_old_is_heard() {
    let recorder = Recorder::new();
    voice(5, 2, RATE * 5, old_sound);
    open_voice(5, 2, 1., 1.);
    thread::sleep(Duration::from_millis(800));
    client_output_flush(5);
    voice(5, 2, RATE * 2, new_sound);
    feed(5);
    assert!(wait_until(Duration::from_secs(10), || lock(&VOICES)[&5].next >= RATE * 2 + 4_800));
    finish_voice(5);
    let heard = recorder.finish();
    let values = heard.chunks(2).map(|frame| frame[0]).collect::<Vec<_>>();
    let first_new = values.iter().position(|value| *value < 0).unwrap();
    let old_after = values[first_new..].iter().filter(|value| **value > 0).count();
    let old_before = values[..first_new].iter().filter(|value| **value > 0).count();
    let new = values.iter().filter(|value| **value < 0).count();
    say(format!("old frames before the seek {old_before}, old frames after it {old_after}, new frames {new}"));
    assert_eq!((old_after, new), (0, RATE * 2));
    assert!(old_before > RATE / 2);
}

#[test]
#[ignore = "needs a sound server"]
fn live_4b_after_two_seeks_in_a_pause_the_sound_goes_on() {
    let recorder = Recorder::new();
    voice(15, 2, RATE, old_sound);
    open_voice(15, 2, 1., 1.);
    let mut plays = 0;
    for _ in 0..20 {
        thread::sleep(Duration::from_millis(200));
        lock(&VOICES).remove(&15);
        client_output_run(15, false);
        client_output_flush(15);
        assert!(wait_until(Duration::from_secs(2), || client_output_need(15) > 0));
        client_output_flush(15);
        voice(15, 2, RATE / 10, new_sound);
        feed(15);
        client_output_run(15, true);
        plays += usize::from(wait_until(Duration::from_secs(2), || lock(&VOICES)[&15].next >= RATE / 5));
    }
    finish_voice(15);
    let new = recorder.finish().chunks(2).filter(|frame| frame[0] < 0).count();
    say(format!("{plays} of 20 times the sound goes on, new frames {new}"));
    assert!(plays == 20 && new + 20 * 600 >= RATE * 2);
}

#[test]
#[ignore = "needs a sound server"]
fn live_5_a_faster_output_keeps_the_pitch() {
    let recorder = Recorder::new();
    let wanted = RATE * 6;
    voice(6, 2, wanted, tone);
    open_voice(6, 2, 1., 1.5);
    let started = Instant::now();
    let mut progress = Vec::new();
    assert!(wait_until(Duration::from_secs(10), || {
        let next = lock(&VOICES)[&6].next;
        if progress.last().is_none_or(|last: &(f64, usize)| started.elapsed().as_secs_f64() - last.0 >= 0.5) {
            progress.push((started.elapsed().as_secs_f64(), next));
        }
        next >= wanted
    }));
    say(format!("speed progress: {:?}", progress.iter().map(|(at, next)| (format!("{at:.2}"), *next)).collect::<Vec<_>>()));
    let refused = lock(&VOICES)[&6].refused;
    say(format!("refused bytes {refused}, played {:.3} s", client_output_played(6)));
    let sent = finish_voice(6);
    let heard = recorder.finish();
    let start = sound_start(&heard);
    let end = heard.chunks(2).rposition(|frame| frame != [0, 0]).unwrap();
    let frames = heard[start * 2..end * 2].chunks(2).filter(|frame| *frame != [0, 0]).count();
    let span = end - start;
    say(format!("nonzero per 0.25 s: {:?}", heard.chunks(2 * RATE / 4).map(|part| part.chunks(2).filter(|frame| *frame != [0, 0]).count()).collect::<Vec<_>>()));
    say(format!("total {} frames, sound from {start} to {end}, nonzero frames {}", heard.len() / 2, heard.chunks(2).filter(|frame| *frame != [0, 0]).count()));
    let crossings = heard[start * 2..end * 2].chunks(2).map(|frame| frame[0]).collect::<Vec<_>>().windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count();
    let pitch = crossings as f64 / (frames as f64 / RATE as f64);
    say(format!("the sound spans {span} frames of which {} are silent gaps (the machine is loaded)", span - frames));
    let ratio = wanted as f64 / frames as f64;
    say(format!("{sent} frames fed, {frames} frames heard of {wanted} given, ratio {ratio:.3}, pitch {pitch:.1} Hz"));
    assert!((ratio - 1.5).abs() < 0.03);
    assert!((pitch - 440.).abs() < 8.);
}

#[test]
#[ignore = "needs a sound server"]
fn live_6_the_default_output_is_watched_and_listed() {
    static CHANGES: AtomicUsize = AtomicUsize::new(0);
    extern "C" fn changed(_: u32) {
        CHANGES.fetch_add(1, Ordering::Relaxed);
    }
    assert_eq!(client_output_watch(90, changed), 0);
    let mut names = vec![0u8; 8192];
    let count = client_output_devices((&mut names[..]).into());
    let before = String::from_utf8_lossy(&names[..count as usize]).to_string();
    let second = pactl(&["load-module", "module-null-sink", "sink_name=second", "rate=48000"]);
    thread::sleep(Duration::from_millis(300));
    let new_default = pactl(&["set-default-sink", "second"]);
    let moved = wait_until(Duration::from_secs(3), || CHANGES.load(Ordering::Relaxed) >= 1);
    let after_count = client_output_devices((&mut names[..]).into());
    let after = String::from_utf8_lossy(&names[..after_count as usize]).to_string();
    pactl(&["set-default-sink", "nul"]);
    let back = wait_until(Duration::from_secs(3), || CHANGES.load(Ordering::Relaxed) >= 2);
    pactl(&["unload-module", &second]);
    client_output_unwatch(90);
    say(format!("devices before {before:?} after {after:?} switch answer {new_default:?} told {} times, switched {moved}, back {back}", CHANGES.load(Ordering::Relaxed)));
    assert!(before.contains("nul") && after.contains("second"));
    assert!(moved && back);
    assert!(after.lines().any(|line| line.starts_with("*\tsecond")));
}

#[test]
#[ignore = "needs a sound server"]
fn live_7_a_stream_follows_the_default_when_its_device_is_unplugged() {
    let second = pactl(&["load-module", "module-null-sink", "sink_name=second", "rate=48000"]);
    pactl(&["set-default-sink", "second"]);
    thread::sleep(Duration::from_millis(300));
    voice(7, 2, RATE * 60, ramp);
    open_voice(7, 2, 1., 1.);
    thread::sleep(Duration::from_millis(500));
    pactl(&["unload-module", &second]);
    thread::sleep(Duration::from_millis(800));
    let rescued = client_output_state(7);
    let sent_after_move = lock(&VOICES)[&7].sent;
    thread::sleep(Duration::from_millis(500));
    let still_fed = lock(&VOICES)[&7].sent > sent_after_move;
    say(format!("state after the device left {rescued}, still fed {still_fed}"));
    assert_eq!(rescued, LIVE);
    assert!(still_fed);
    finish_voice(7);
    pactl(&["set-default-sink", "nul"]);
}

#[test]
#[ignore = "needs a sound server"]
fn live_7b_a_stream_whose_last_device_is_gone_is_lost_and_says_so() {
    static TOLD: AtomicUsize = AtomicUsize::new(0);
    extern "C" fn told(id: u32) {
        TOLD.fetch_add(1, Ordering::Relaxed);
        feed(id);
    }
    voice(11, 2, RATE * 60, ramp);
    assert_eq!(client_output_open(11, RATE as u32, 2, told), 0);
    client_output_run(11, true);
    thread::sleep(Duration::from_millis(500));
    let before = TOLD.load(Ordering::Relaxed);
    for line in pactl(&["list", "short", "modules"]).lines().filter(|line| line.contains("module-null-sink")) {
        pactl(&["unload-module", line.split('\t').next().unwrap()]);
    }
    let lost = wait_until(Duration::from_secs(3), || client_output_state(11) == LOST);
    let put = client_output_put(11, (&[0u8; 8][..]).into());
    say(format!("after the last device left: state {}, lost {lost}, put answers {put}, told {} more times", client_output_state(11), TOLD.load(Ordering::Relaxed) - before));
    client_output_close(11);
    pactl(&["load-module", "module-null-sink", "sink_name=nul", "rate=48000", "channels=2", "format=s16le"]);
    thread::sleep(Duration::from_millis(300));
    pactl(&["set-default-sink", "nul"]);
    if env::var("SOUND_EXPECT_KILL").as_deref() != Ok("0") {
        assert!(lost && put < 0);
    }
}

#[test]
#[ignore = "needs a sound server"]
fn live_8_a_thousand_starts_and_stops_leave_nothing_behind() {
    fn status(field: &str) -> usize {
        std::fs::read_to_string("/proc/self/status")
            .unwrap()
            .lines()
            .find(|line| line.starts_with(field))
            .and_then(|line| line.split_whitespace().nth(1))
            .and_then(|value| value.parse().ok())
            .unwrap()
    }
    let descriptors = || std::fs::read_dir("/proc/self/fd").unwrap().count();
    awake();
    let baseline = lock(&OUTPUTS).len();
    voice(8, 2, RATE, ramp);
    let cycle = |id: u32| {
        assert_eq!(client_output_open(id, RATE as u32, 2, feed), 0);
        client_output_run(id, true);
        feed(id);
        client_output_run(id, false);
        client_output_close(id);
    };
    for _ in 0..50 {
        cycle(8);
    }
    thread::sleep(Duration::from_millis(500));
    let (memory, threads, files) = (status("VmRSS:"), status("Threads:"), descriptors());
    let started = Instant::now();
    for _ in 0..1000 {
        cycle(8);
    }
    let took = started.elapsed().as_secs_f64();
    thread::sleep(Duration::from_millis(1000));
    let (memory_after, threads_after, files_after) = (status("VmRSS:"), status("Threads:"), descriptors());
    say(format!(
        "1000 cycles in {took:.1} s: memory {memory} kB -> {memory_after} kB, threads {threads} -> {threads_after}, descriptors {files} -> {files_after}, outputs left {} of {baseline}",
        lock(&OUTPUTS).len()
    ));
    assert!(memory_after < memory + 4_096);
    assert!(threads_after <= threads + 1 && files_after <= files + 1);
    assert_eq!(lock(&OUTPUTS).len(), baseline);
}

#[test]
#[ignore = "needs a sound server"]
fn live_9_an_output_dropped_right_after_its_start_does_not_hang() {
    let started = Instant::now();
    for round in 0..200u32 {
        let id = 1000 + round;
        voice(id, 2, RATE, ramp);
        assert_eq!(client_output_open(id, RATE as u32, 2, feed), 0);
        client_output_run(id, true);
        if round % 2 == 0 {
            client_output_close(id);
            feed(id);
        } else {
            feed(id);
            client_output_close(id);
        }
        lock(&VOICES).remove(&id);
    }
    say(format!("200 outputs dropped at once after their start in {:.2} s", started.elapsed().as_secs_f64()));
    assert!(started.elapsed() < Duration::from_secs(20));
    let done = AtomicBool::new(false);
    thread::scope(|scope| {
        scope.spawn(|| {
            for round in 0..100u32 {
                let id = 2000 + round;
                voice(id, 1, RATE, small);
                if client_output_open(id, RATE as u32, 1, feed) == 0 {
                    client_output_run(id, true);
                    thread::spawn(move || client_output_close(id));
                    feed(id);
                }
            }
            done.store(true, Ordering::Relaxed);
        });
    });
    assert!(done.load(Ordering::Relaxed));
}
