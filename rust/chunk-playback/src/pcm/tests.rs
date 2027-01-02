use super::*;

#[test]
fn retry_interval_grows_up_to_one_minute_and_shortens_on_device_change() {
    let mut retry = Retry { opened: 0.0, ..Retry::default() };
    let mut asked = vec![];
    for second in 0..=250 {
        if retry.due(f64::from(second)) {
            retry.opened = f64::from(second);
            asked.push(second);
        }
    }
    assert_eq!(asked, [2, 6, 14, 30, 62, 122, 182, 242]);
    retry.hurry();
    assert!(!retry.due(242.5));
    assert!(retry.due(243.0));
}

fn hex(bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return "-".into();
    }
    let mut out = String::new();
    for byte in bytes {
        use std::fmt::Write;
        write!(out, "{byte:02x}").unwrap();
    }
    out
}

fn read(storage: &[u8], span: Span, out: &mut [u8]) {
    out[..span.first].copy_from_slice(&storage[span.offset..span.offset + span.first]);
    out[span.first..span.count].copy_from_slice(&storage[..span.count - span.first]);
}

#[test]
fn all_recorded_ring_replies_include_every_byte_across_wrap_truncation_and_clear() {
    let mut ring = Ring::default();
    let mut storage = vec![];
    let mut steps = 0;
    for line in include_str!("ring.tsv").lines().filter(|s| s.starts_with("ring\tbytes")) {
        let cols: Vec<_> = line.split('\t').collect();
        let args: Vec<_> = cols[3].split(',').collect();
        let n = |i: usize| args[i].parse::<usize>().unwrap();
        let size = storage.len();
        let detail = match args[0] {
            "init" => {
                ring = Ring::default();
                storage = vec![0; n(1)];
                "-".into()
            }
            "put" => {
                let input: Vec<_> = (0..args[2].len())
                    .step_by(2)
                    .map(|i| u8::from_str_radix(&args[2][i..i + 2], 16).unwrap())
                    .collect();
                let span = ring.put(n(1).min(input.len()), size);
                storage[span.offset..span.offset + span.first].copy_from_slice(&input[..span.first]);
                storage[..span.count - span.first].copy_from_slice(&input[span.first..span.count]);
                span.count.to_string()
            }
            "get" => {
                let mut out = vec![0xcd; n(2)];
                let span = ring.take(n(1).min(out.len()), size);
                read(&storage, span, &mut out);
                format!("{}:{}", span.count, hex(&out))
            }
            "drop" => {
                ring.take(n(1), size);
                "-".into()
            }
            "clear" => {
                ring = Ring::default();
                "-".into()
            }
            _ => panic!("{line}"),
        };
        let mut unread = vec![0; ring.used];
        let mut view = ring;
        read(&storage, view.take(ring.used, storage.len()), &mut unread);
        assert_eq!(format!("{},{},{detail}", ring.used, hex(&unread)), cols[4], "{line}");
        steps += 1;
    }
    assert_eq!(steps, 114);
}

#[test]
fn recorded_clock_corrections_and_low_notifications_include_the_thousandth_callback() {
    let mut q = Queue { playing: true, ..Queue::default() };
    let (mut now, mut speed, mut low, mut updates) = (0.0_f64, 0.0_f64, 0, 0);
    let mut steps = 0;
    let mut corrected = 0;
    for line in include_str!("ring.tsv").lines().filter(|s| s.starts_with("ring\tcallback")) {
        let cols: Vec<_> = line.split('\t').collect();
        let args: Vec<_> = cols[3].split(',').collect();
        let n = |i: usize| args[i].parse::<usize>().unwrap();
        let mut filled = 0;
        match args[0] {
            "start" => {
                q.append(n(1) * FRAME, CAPACITY, 0);
            }
            "render" => {
                for _ in 0..n(2) {
                    let result = q.render(n(1), n(1), None, 12).unwrap_or_else(|| {
                        corrected += 1;
                        q.render(n(1), n(1), Some(now), 12).unwrap()
                    });
                    match result.clock {
                        Clock::Anchor(t) => {
                            speed = 1.5;
                            now = t;
                            updates += 1;
                        }
                        Clock::Correct(t) => {
                            now = t;
                            updates += 1;
                        }
                        Clock::None => {}
                        _ => panic!("{line}"),
                    }
                    if let Some(t) = result.hold {
                        speed = 0.0;
                        now = t;
                    }
                    filled += result.span.count;
                    low += i32::from(result.low);
                }
            }
            _ => panic!("{line}"),
        }
        let answer = format!("{},{filled},{:x},{:x},{low},{updates}", q.ring.used, now.to_bits(), speed.to_bits());
        assert_eq!(answer, cols[4], "{line}");
        steps += 1;
    }
    assert_eq!((steps, corrected), (7, 1));
}

fn render(p: &mut Renderer, requested: usize, time: Option<f64>) -> Order {
    p.step(Event::Render { requested, writable: requested, time }, 0)
}

fn output() -> Renderer {
    let mut p = Renderer::new(1.5, 0.5);
    assert_eq!(p.step(Event::Start, 0).action, Action::Open);
    assert_eq!(p.step(Event::Start, 0).action, Action::None);
    p.step(Event::Opened { now: 0.0, started: true }, 0);
    p.step(Event::Running, 0);
    p
}

#[test]
fn the_clock_is_read_only_when_needed_and_a_short_first_callback_can_also_hold_it() {
    let mut p = output();
    p.queue.append(40, CAPACITY, 44100);
    let out = render(&mut p, 60, None);
    assert_eq!(out.span.count, 40);
    assert_eq!(out.clock, Clock::Anchor(1.0));
    assert_eq!(out.hold, Some(44110.0 / RATE));
    assert!(out.low);
    assert!(!render(&mut p, 1, None).low);
    assert_eq!(p.step(Event::Finished, 0).clock, Clock::Resume);
    assert_eq!(p.step(Event::Pause { output: true }, 0).clock, Clock::Pause);
    assert_eq!(p.step(Event::Running, 0).clock, Clock::Resume);
    p.queue.append(4, CAPACITY, 90);
    assert!(render(&mut p, 8, None).hold.is_none());
}

#[test]
fn silent_playback_skips_only_elapsed_samples_and_keeps_one_before_the_clock_is_set() {
    let mut p = output();
    p.queue.append(44100 * FRAME, CAPACITY, 44100);
    assert_eq!(render(&mut p, 0, None).clock, Clock::Anchor(1.0));
    p.step(Event::Silent, 0);
    let old = p.store();
    assert_eq!(render(&mut p, FRAME, None).action, Action::Time);
    assert_eq!(p.store(), old);
    assert_eq!(render(&mut p, FRAME, Some(1.5)).span.offset, 22050 * FRAME);
    p.step(Event::Silent, 0);
    p.step(Event::Retimed(2.0), 0);
    let out = render(&mut p, FRAME, Some(2.0));
    assert_eq!(out.clock, Clock::Anchor(88199.0 / RATE));
    assert_eq!(out.rate, 2.0);
    assert_eq!(out.span.count, FRAME);
    assert_eq!(p.queue.ring.used, 0);
}

#[test]
fn a_five_second_ring_asks_for_more_at_two_seconds() {
    let mut p = output();
    assert_eq!(p.step(Event::Setup, 0).span.count, 882_000);
    p.step(Event::Begin, 0);
    p.queue.append(352_804, 882_000, 0);
    assert_eq!(p.step(Event::Request, 0).action, Action::None);
    assert!(render(&mut p, 4, None).low);
    assert_eq!(p.step(Event::Request, 0).action, Action::Read);
}

#[test]
fn a_read_keeps_its_original_size_and_the_tail_returns_at_the_low_watermark() {
    let mut p = output();
    p.step(Event::Begin, 0);
    p.queue.append(LOW, CAPACITY, 99);
    assert_eq!(p.step(Event::Request, 0).action, Action::Read);
    assert_eq!(p.step(Event::Request, 0).action, Action::None);
    render(&mut p, FRAME, None);
    let bytes = CAPACITY - LOW + 7 * FRAME;
    let chunk = p.step(Event::Samples { bytes, index: Some(-20), tapping: true }, 0);
    assert_eq!(chunk.action, Action::RestartTap);
    assert_eq!(chunk.span.count, CAPACITY - LOW);
    assert_eq!(chunk.sample, -20);
    assert_eq!(chunk.end, -20 + frames(CAPACITY - LOW));
    let out = p.step(Event::Enqueue { bytes, index: chunk.sample }, 0);
    assert_eq!(out.span.offset, LOW);
    assert_eq!(out.span.count, CAPACITY - LOW);
    assert_eq!(p.step(Event::Request, 7 * FRAME).action, Action::None);
    assert!(!render(&mut p, CAPACITY - LOW - FRAME - 1, None).low);
    assert!(render(&mut p, 1, None).low);
    let out = p.step(Event::Request, 7 * FRAME);
    assert_eq!(out.action, Action::Copy);
    assert_eq!(out.span.count, 7 * FRAME);
    assert_eq!(p.queue.end, -20 + frames(bytes));
    let tap = p.step(Event::Prime(5), 0);
    assert_eq!(tap.span.count, LOW + 7 * FRAME);
    assert_eq!(tap.end, p.queue.end);
    assert_eq!(tap.sample, tap.end - frames(tap.span.count));
    assert_eq!(p.step(Event::Prime(5), 0).action, Action::None);
}

#[test]
fn device_restart_and_output_loss_do_not_discard_pcm() {
    let mut p = output();
    p.queue.append(100, CAPACITY, 9);
    render(&mut p, 16, None);
    let pause = p.step(Event::Pause { output: true }, 0);
    assert_eq!(pause.action, Action::Schedule);
    assert_eq!(pause.delay, 3.0);
    assert_eq!(p.step(Event::Idle, 0).action, Action::Stop);
    assert_eq!(p.step(Event::Play { output: true, silent: false }, 0).action, Action::Restart);
    p.step(Event::Restarted(true), 0);
    p.step(Event::Running, 0);
    assert_eq!(p.step(Event::Changed { silent: false, stopped_at: Some(0.9) }, 0).action, Action::Wait);
    assert_eq!(p.step(Event::Lost { wait: true }, 0).clock, Clock::Pause);
    assert_eq!(p.step(Event::Silence { output: false }, 0).delay, 0.1);
    assert_eq!(p.step(Event::Retry(0.9), 0).action, Action::None);
    assert_eq!(p.step(Event::Retry(1.0), 0).action, Action::Try);
    assert_eq!(p.step(Event::Changed { silent: true, stopped_at: None }, 0).action, Action::Missed);
    p.step(Event::Opened { now: 2.0, started: true }, 0);
    let first = render(&mut p, FRAME, None);
    assert_eq!(first.span.offset, 16);
    assert_eq!(first.clock, Clock::Anchor(13.0 / RATE));
    p.step(Event::Pause { output: true }, 0);
    assert_eq!(p.step(Event::Flush, 0).clock, Clock::ResetPaused);
    assert_eq!(p.queue.ring.used, 0);
    assert_eq!(p.step(Event::Stop { output: true }, 0).action, Action::Close);
    assert_eq!(p.step(Event::Changed { silent: false, stopped_at: Some(10.0) }, 0).action, Action::None);
}

#[test]
fn partial_or_forged_positions_cannot_address_the_hosts_storage() {
    let mut p = output();
    p.queue.append(8, CAPACITY, -77);
    render(&mut p, 4, None);
    p.step(Event::Silent, 0);
    p.step(Event::Begin, 0);
    p.step(Event::Request, 0);
    p.step(Event::Prime(i64::MAX), 0);
    let words = p.store();
    assert_eq!(Renderer::restore(words).unwrap().store(), words);
    for (field, invalid) in [(0, CAPACITY), (1, CAPACITY + 1), (4, 1000), (10, CAPACITY + 1)] {
        let mut bad = words;
        bad[field] = invalid as u64;
        assert!(Renderer::restore(bad).is_none());
    }
}
