use super::*;
use Status::{Finished, Full, Waiting};
use Track::{Audio, Video};

fn frame(start: f64, duration: f64) -> Frame {
    Frame { start, duration, end: start + duration }
}

fn bits(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).unwrap())
}

fn encoded(value: f64) -> String {
    format!("{:x}", value.to_bits())
}

fn status(s: &str) -> Option<Status> {
    let (kind, value) = s.split_once(':')?;
    let value = bits(value);
    Some(match kind {
        "wait" => Waiting(value),
        "full" => Full(value),
        "end" => Finished(value),
        _ => panic!("{s}"),
    })
}

fn describe(answer: Option<Status>) -> String {
    let (kind, n) = match answer {
        Some(Waiting(n)) => ("wait", n),
        Some(Full(n)) => ("full", n),
        Some(Finished(n)) => ("end", n),
        None => return "absent".into(),
    };
    format!("{kind}:{}", encoded(n))
}

#[derive(Default)]
struct Host {
    queue: Option<Queue>,
    positions: Vec<Option<f64>>,
    primed: Option<Frame>,
    updates: usize,
    credits: usize,
}

impl Host {
    fn append(&mut self, frame: Frame) {
        if let Some(slot) = self.queue.as_mut().and_then(|q| q.push(frame)) {
            assert!(self.positions[slot].replace(frame.start).is_none());
            self.updates += 1;
        }
    }

    fn reply(&mut self, input: &str) -> String {
        let mut answer = String::from("-");
        let mut request = None;
        let words = input.split(',').collect::<Vec<_>>();
        let track = |t: &str| if t == "a" { Audio } else { Video };
        let sample = |start, duration, end| Frame { start: bits(start), duration: bits(duration), end: bits(end) };
        match words.as_slice() {
            ["init", t, capacity, duration] => {
                let t = track(t);
                assert_eq!(t.capacity(), capacity.parse::<usize>().unwrap());
                *self = Self {
                    queue: Some(Queue::new(t, bits(duration))),
                    positions: vec![None; t.capacity()],
                    ..Self::default()
                };
            }
            ["prime", start, duration, end] => self.primed = Some(sample(start, duration, end)),
            ["put", t, start, duration, end] => {
                if self.queue.as_ref().is_some_and(|q| q.track == track(t)) {
                    self.append(sample(start, duration, end));
                }
            }
            ["pop"] => {
                let queue = self.queue.as_mut();
                answer = match queue {
                    Some(q) => match q.take() {
                        Some(slot) => {
                            self.credits += 1;
                            format!("frame:{}", encoded(self.positions[slot].take().unwrap()))
                        }
                        None if q.ended() => "finished".into(),
                        None => "empty".into(),
                    },
                    None => "empty".into(),
                };
            }
            ["poll", time] => {
                let first = self.primed.is_some();
                if let Some(frame) = self.primed.take() {
                    self.append(frame);
                }
                let (state, until) = self.queue.as_mut().map_or((Waiting(0.0), None), |q| q.poll(bits(time), first));
                answer = describe(Some(state));
                request = until;
            }
            ["fail"] => {
                self.queue = None;
                self.updates += 1;
            }
            ["eof"] => {
                if let Some(queue) = &mut self.queue {
                    queue.finish();
                    self.updates += 1;
                }
            }
            ["eof-other"] => {}
            _ => panic!("{input}"),
        }
        let position = request.map(encoded).unwrap_or_else(|| "-".into());
        let present = self.queue.as_ref().is_some_and(Queue::has_frames);
        format!(
            "{answer},{position},{},{},{},{}",
            self.updates,
            self.credits,
            u8::from(present),
            u8::from(self.queue.is_none())
        )
    }
}

#[test]
fn recorded_swift_frames_watermarks_limits_and_seeks() {
    let mut host = Host::default();
    let mut count = 0;
    for row in include_str!("../../../tests/decoded.txt").lines() {
        let (input, expected) = row.split_once('|').unwrap();
        let reply = if let Some(pair) = input.strip_prefix("limit,") {
            let (video, audio) = pair.split_once(',').unwrap();
            describe(limiting(status(video), status(audio)))
        } else if let Some(seek) = input.strip_prefix("seek,") {
            let [start, end, target] = <[f64; 3]>::try_from(seek.split(',').map(bits).collect::<Vec<_>>()).unwrap();
            let frame = Frame { start, end, duration: end - start };
            frame.seek_time(Video, target).map(encoded).unwrap_or_else(|| "skip".into())
        } else {
            host.reply(input)
        };
        assert_eq!(reply, expected, "row {count}: {input}");
        count += 1;
    }
    assert_eq!(count, 674);
}

#[test]
fn a_seek_never_rewinds_video_or_drops_partial_audio() {
    let f = frame(7.0, 1.0 / 30.0);
    assert_eq!(f.seek_time(Audio, f.end), None);
    assert_eq!(f.seek_time(Audio, 7.01), Some(7.0));
    assert_eq!(f.seek_time(Video, 7.01), Some(7.01));
    assert_eq!(frame(f.end, f.duration).seek_time(Video, 7.01), Some(f.end));
    assert_eq!(frame(7.0, f64::NAN).seek_time(Video, 7.01), None);
}

#[test]
fn low_water_follows_the_first_remaining_frame() {
    let mut q = Queue::new(Video, 30.0);
    let short = 1.0 / 240.0;
    let end = short + 1.0 / 30.0;
    q.push(frame(0.0, short));
    q.push(frame(short, 1.0 / 30.0));
    assert_eq!(q.poll(0.0, false).0, Full(end - 2.0 * short));
    assert_eq!(q.take(), Some(0));
    assert_eq!(q.poll(0.0, false).0, Full(end - 0.03));
    assert_eq!(q.take(), Some(1));
    assert_eq!(q.poll(end, false).0, Waiting(0.0));

    let mut audio = Queue::new(Audio, 30.0);
    for rate in [50.0, 200.0, 100.0, 50.0] {
        let duration = 1.0 / rate;
        audio.push(frame(3.0 - duration, duration));
        for time in [0.0, 0.25, 0.5] {
            assert_eq!(audio.poll(time, false).0, Full(3.0 - 2.0_f64.min(128.0 * duration)));
        }
        assert!(audio.take().is_some());
        assert_eq!(audio.poll(0.0, false).0, Full(1.0));
    }
}

#[test]
fn the_primed_frame_counts_and_the_first_poll_still_requests_a_refill() {
    for start in [0.0, 7.0] {
        let mut video = Queue::new(Video, 30.0);
        let f = frame(start, 1.0 / 30.0);
        assert_eq!(video.push(f), Some(0));
        assert_eq!(video.poll(start, true), (Full(f.end - 0.03), Some(start + 0.15)));
        assert_eq!(video.poll(start, false), (Full(f.end - 0.03), None));
        assert_eq!(video.take(), Some(0));
        assert!(!video.has_frames());
    }
    let mut audio = Queue::new(Audio, 0.0);
    audio.push(frame(0.0, 0.01));
    assert_eq!(audio.poll(0.0, true), (Waiting(1.0 / 128.0), Some(3.0)));
}

#[test]
fn refill_at_the_threshold_has_a_positive_deadline_but_never_passes_the_last_sample() {
    for (track, count, rate, high, now) in [(Audio, 100, 50.0, 3.0, 10.75), (Video, 2, 120.0, 0.15, 11.98)] {
        let mut q = Queue::new(track, 30.0);
        assert_eq!(q.poll(0.0, true).0, Waiting(0.0));
        for i in 0..count {
            q.push(frame(i as f64 / rate, 1.0 / rate));
        }
        let end = count as f64 / rate;
        assert_eq!(q.poll(0.0, false), (Full(end), Some(high)));
        assert_eq!(q.poll(end / 4.0, false).0, Full(end));
        assert_eq!(q.poll(end, false).0, Waiting(0.0));

        let mut q = Queue::new(track, 30.0);
        q.push(frame(11.98, 0.02));
        assert_eq!(q.take(), Some(0));
        assert_eq!(q.poll(now, false), (Full(12.0), Some(now + high)));
        assert_eq!(q.poll(12.0, false).0, Waiting(0.0));
        q.finish();
        assert_eq!(q.poll(12.0, false), (Finished(12.0), None));
    }
}

#[test]
fn slots_follow_decode_order_while_the_end_tracks_presentation_time() {
    let mut q = Queue::new(Video, 30.0);
    for (slot, i) in [301, 300, 299, 298].into_iter().enumerate() {
        assert_eq!(q.push(frame(i as f64 / 30.0, 1.0 / 30.0)), Some(slot));
    }
    assert!(!q.can_read(11.0));
    assert_eq!(q.push(frame(303.0 / 30.0, 1.0 / 30.0)), None);
    assert_eq!(q.take(), Some(0));
    assert!(q.can_read(11.0));
    assert_eq!(q.push(frame(9.0, 1.0 / 30.0)), Some(0));
    q.finish();
    assert_eq!([q.take(), q.take(), q.take(), q.take(), q.take()], [Some(1), Some(2), Some(3), Some(0), None]);
    let (Finished(end), None) = q.poll(10.0, false) else { panic!("missing video end") };
    assert!((end - 302.0 / 30.0).abs() < 1e-6);
}
