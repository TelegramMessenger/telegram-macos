#![forbid(unsafe_code)]
use std::collections::{BTreeMap, BTreeSet};
use telegram_video_message::{Effect, Effect::*, Event, Event::*, Machine, Phase, SHORTEST, Take};

fn take(path: &str, seconds: f64) -> Take {
    Take { path: path.into(), seconds }
}

fn run<'a>(machine: &mut Machine, events: impl IntoIterator<Item = Event<'a>>) -> Vec<Effect> {
    let mut last = Vec::new();
    for event in events {
        last = machine.handle(event);
    }
    last
}

fn recording_seconds(seconds: f64) -> Machine {
    let mut m = Machine::new("a");
    run(&mut m, [Start, Ready, Prepared, Elapsed(seconds)]);
    m
}

fn recording() -> Machine {
    let mut m = Machine::new("a");
    assert_eq!(m.handle(Start), [Publish(Phase::Starting), OpenCapture]);
    assert_eq!(m.handle(Ready), [Publish(Phase::Recording), Begin("a".into())]);
    m
}

fn recording_after(segments: &[f64]) -> Machine {
    let mut m = Machine::new("0");
    run(&mut m, [Start, Ready, Prepared]);
    for (index, &seconds) in segments.iter().enumerate() {
        run(&mut m, [Elapsed(seconds), Pause, Ended(seconds)]);
        if index > 0 {
            let completed = m.completed();
            run(&mut m, [Joined(index as i64, Some(take("joined", completed)))]);
        }
        let next = format!("{}", index + 1);
        run(&mut m, [Resume(&next), Prepared]);
    }
    run(&mut m, [Elapsed(2.)]);
    m
}

struct Steps(u64);

impl Steps {
    fn next(&mut self, count: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 33) % count as u64) as usize
    }
}

#[test]
fn stop_waits_for_the_writer() {
    let mut m = recording();
    m.handle(Elapsed(0.5));
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping)]);
    assert_eq!(m.handle(Prepared), [End]);
    assert_eq!(m.handle(Ended(0.5)), [Publish(Phase::Finished), CloseCapture]);
    assert!(m.handle(Ended(2.)).is_empty());
    assert_eq!(m.total(), 0.5);
    m.handle(Cancel);
    assert!(m.result().is_none());
}

#[test]
fn stale_trim_does_not_remove_a_new_file() {
    let mut m = recording();
    for e in [Prepared, Pause, Ended(3.), Trim(0.0..1.0, "cut"), Trim(1.0..3.0, "second")] {
        m.handle(e);
    }
    assert!(m.handle(Joined(1, Some(take("cut", 1.)))).is_empty());
    assert!(m.trimming());
    assert_eq!(
        m.handle(Joined(2, Some(take("second", 2.)))),
        [Remove(vec!["cut".into()]), Publish(Phase::Paused)]
    );
    assert_eq!(m.files(), ["a", "second"]);
    assert_eq!(m.completed(), 2.);
}

#[test]
fn failed_join_keeps_the_first_longest_take() {
    let mut m = recording();
    for e in [Prepared, Pause, Ended(3.), Resume("b"), Prepared, Pause, Ended(3.)] {
        m.handle(e);
    }
    assert_eq!(m.handle(Joined(1, None)), [Publish(Phase::Paused), NotStored { seconds: Some(3.), sent: false }]);
    assert_eq!(m.result().unwrap().path, "a");
    assert_eq!(m.handle(DeviceLost), [CloseCapture]);
    assert!(m.handle(Resume("c")).is_empty());
}

#[test]
fn resume_recognizes_the_same_file_in_two_spellings() {
    let mut m = Machine::new("é");
    for e in [Start, Ready, Prepared, Pause, Ended(2.), Resume("e\u{301}")] {
        m.handle(e);
    }
    assert_eq!(m.files(), ["é"]);
    assert!(m.original_take());
    assert_eq!(m.handle(Failure), [Publish(Phase::Paused), CloseCapture, NotStored { seconds: Some(2.), sent: false }]);
}

#[test]
fn a_recording_is_sent_as_its_original_file() {
    let mut m = Machine::new("a");
    assert_eq!(m.handle(Start), [Publish(Phase::Starting), OpenCapture]);
    assert_eq!(m.handle(Start), []);
    assert_eq!(m.handle(Ready), [Publish(Phase::Recording), Begin("a".into())]);
    assert_eq!(run(&mut m, [Prepared, Elapsed(1.5)]), []);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), End]);
    assert_eq!(m.handle(Ended(1.6)), [Publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result(), Some(&take("a", 1.6)));
    assert!(m.original_take());
}

#[test]
fn pause_and_resume_join_every_segment() {
    let mut m = recording_seconds(3.);
    assert_eq!(m.handle(Pause), [End]);
    assert_eq!(m.handle(Resume("b")), []);
    assert_eq!(m.handle(Ended(3.)), [Publish(Phase::Paused)]);
    assert_eq!(m.handle(Resume("b")), [AbandonJoin, Publish(Phase::Recording), Begin("b".into())]);
    assert!(!m.original_take());
    run(&mut m, [Prepared, Elapsed(2.)]);
    assert_eq!(m.total(), 5.);
    assert_eq!(
        run(&mut m, [Pause, Ended(2.)]),
        [Join { id: 1, paths: vec!["a".into(), "b".into()], range: None, path: "a.joined0.mp4".into() }]
    );
    assert_eq!(m.handle(Joined(1, Some(take("j", 5.)))), [Publish(Phase::Paused)]);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), AbandonJoin, Publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result().map(|t| t.seconds), Some(5.));
}

#[test]
fn resume_after_a_join_removes_only_the_joined_file() {
    let mut m = recording_seconds(3.);
    run(
        &mut m,
        [
            Pause,
            Ended(3.),
            Resume("b"),
            Prepared,
            Elapsed(1.),
            Pause,
            Ended(1.),
            Joined(1, Some(take("a.joined0.mp4", 4.))),
        ],
    );
    assert_eq!(
        m.handle(Resume("c")),
        [AbandonJoin, Remove(vec!["a.joined0.mp4".into()]), Publish(Phase::Recording), Begin("c".into())]
    );
    assert_eq!(m.files(), ["a", "b", "c"]);
}

#[test]
fn stop_while_a_pause_is_pending_keeps_the_last_segment() {
    let mut m = recording_seconds(3.);
    run(&mut m, [Pause]);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping)]);
    assert_eq!(m.handle(Ended(3.)), [Publish(Phase::Finished), CloseCapture]);
}

#[test]
fn pauses_and_stops_wait_for_the_writer() {
    let mut first = Machine::new("a");
    run(&mut first, [Start, Ready]);
    assert_eq!(first.handle(Pause), []);
    assert_eq!(first.phase(), Phase::Recording);
    for is_pause in [true, false] {
        let mut m = recording_seconds(3.);
        run(&mut m, [Pause, Ended(3.), Resume("b")]);
        assert!(!m.handle(if is_pause { Pause } else { Stop }).contains(&End));
        assert_eq!(m.handle(Prepared), [End]);
        assert_eq!(
            m.handle(Ended(0.)).last(),
            Some(if is_pause { &Publish(Phase::Paused) } else { &CloseCapture })
        );
        assert_eq!(m.result(), Some(&take("a", 3.)));
    }
}

#[test]
fn stopping_while_starting_releases_capture_without_beginning() {
    let mut m = Machine::new("a");
    assert_eq!(m.handle(Start), [Publish(Phase::Starting), OpenCapture]);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), Publish(Phase::Stopped), AbandonJoin, CloseCapture]);
    assert_eq!(run(&mut m, [Ready, Prepared]), []);
    assert_eq!(m.phase(), Phase::Stopped);
    assert!(m.result().is_none());
}

#[test]
fn the_limit_pauses_the_recording_once() {
    assert_eq!(telegram_video_message::LIMIT, 60.);
    let mut m = recording_seconds(59.9);
    assert_eq!(m.phase(), Phase::Recording);
    assert_eq!(m.handle(Elapsed(60.)), [End]);
    assert_eq!(m.handle(Elapsed(60.1)), []);
    assert_eq!(m.handle(Ended(60.)), [Publish(Phase::Paused)]);
    assert_eq!(m.result(), Some(&take("a", 60.)));
    assert_eq!(m.handle(Resume("b")), []);
    assert_eq!(m.phase(), Phase::Paused);
    let stopped = m.handle(Stop);
    assert_eq!(&stopped[stopped.len() - 2..], [Publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result().map(|t| t.seconds), Some(60.));
}

#[test]
fn the_limit_counts_every_segment() {
    let mut m = recording_seconds(40.);
    run(&mut m, [Pause, Ended(40.), Resume("b"), Prepared]);
    assert_eq!(m.handle(Elapsed(19.)), []);
    assert_eq!(m.handle(Elapsed(20.)), [End]);
}

#[test]
fn cancel_releases_the_capture_in_every_phase() {
    let prefixes: &[&[Event]] = &[
        &[],
        &[Start],
        &[Start, Ready],
        &[Start, Ready, Prepared, Elapsed(2.)],
        &[Start, Ready, Prepared, Elapsed(2.), Pause],
        &[Start, Ready, Prepared, Elapsed(2.), Pause, Ended(2.)],
        &[Start, Ready, Prepared, Elapsed(2.), Stop],
    ];
    for &prefix in prefixes {
        let mut m = Machine::new("a");
        for e in prefix {
            let ev = match e {
                Start => Start,
                Ready => Ready,
                Prepared => Prepared,
                Elapsed(s) => Elapsed(*s),
                Pause => Pause,
                Ended(s) => Ended(*s),
                Stop => Stop,
                _ => unreachable!(),
            };
            m.handle(ev);
        }
        assert_eq!(m.handle(Cancel), [Publish(Phase::Stopped), AbandonJoin, CloseCapture]);
        assert_eq!(run(&mut m, [Ready, Prepared, Ended(2.)]), []);
        assert_eq!(m.phase(), Phase::Stopped);
        assert!(m.result().is_none());
    }
}

#[test]
fn a_recording_under_half_a_second_is_dropped() {
    let mut m = recording_seconds(0.4);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), Publish(Phase::Stopped), AbandonJoin, CloseCapture]);
    let mut late = recording_seconds(0.6);
    run(&mut late, [Stop]);
    assert_eq!(late.handle(Ended(0.3)).first(), Some(&Publish(Phase::Stopped)));
}

#[test]
fn half_a_second_boundary_drops_shorter_and_keeps_exact() {
    assert_eq!(SHORTEST, 0.5);
    let mut short = recording_seconds(0.49);
    assert_eq!(short.handle(Stop), [Publish(Phase::Stopping), Publish(Phase::Stopped), AbandonJoin, CloseCapture]);
    assert_eq!(short.handle(Ended(0.49)), []);
    assert!(short.result().is_none());

    let mut exact = recording_seconds(0.5);
    assert_eq!(exact.handle(Stop), [Publish(Phase::Stopping), End]);
    assert_eq!(exact.handle(Ended(0.5)), [Publish(Phase::Finished), CloseCapture]);
    assert_eq!(exact.result(), Some(&take("a", 0.5)));
}

#[test]
fn a_refused_permission_fails_the_start() {
    let mut m = Machine::new("a");
    run(&mut m, [Start]);
    assert_eq!(m.handle(Failure), [Publish(Phase::Failed), AbandonJoin, CloseCapture]);
    assert_eq!(run(&mut m, [Ready, Stop, Cancel]), []);
}

#[test]
fn an_unplugged_camera_keeps_what_was_recorded() {
    let mut m = recording_seconds(2.);
    assert_eq!(m.handle(DeviceLost), [End]);
    assert_eq!(m.handle(Ended(2.)), [Publish(Phase::Paused), CloseCapture]);
    assert_eq!(m.result(), Some(&take("a", 2.)));
    for _ in 0..2 {
        assert_eq!(m.handle(Resume("b")), []);
        assert_eq!(m.phase(), Phase::Paused);
    }
    let stopped = m.handle(Stop);
    assert_eq!(&stopped[stopped.len() - 2..], [Publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result(), Some(&take("a", 2.)));
    let mut starting = Machine::new("a");
    run(&mut starting, [Start]);
    assert_eq!(starting.handle(DeviceLost).first(), Some(&Publish(Phase::Failed)));
}

#[test]
fn a_restored_take_opens_the_camera_only_to_go_on() {
    for (seconds, phase) in [(0., Phase::Idle), (f64::NAN, Phase::Idle), (3., Phase::Paused), (60., Phase::Paused)] {
        let mut m = Machine::new("a");
        m.handle(Restore(vec![take("a", seconds)]));
        assert_eq!(m.phase(), phase);
        assert_eq!(
            m.handle(Resume("b")),
            if seconds == 3. { vec![AbandonJoin, Publish(Phase::Starting), OpenCapture] } else { vec![] }
        );
    }
    for kind in 0..4 {
        let mut m = Machine::new("a");
        m.handle(Restore(vec![take("a", 3.)]));
        m.handle(Resume("b"));
        let effects = match kind {
            0 => m.handle(Pause),
            1 => m.handle(DeviceLost),
            2 => m.handle(Failure),
            _ => m.handle(Stop),
        };
        let expected = match kind {
            0 => vec![Publish(Phase::Paused)],
            3 => vec![Publish(Phase::Stopping), Publish(Phase::Finished), CloseCapture],
            _ => vec![Publish(Phase::Paused), CloseCapture],
        };
        assert_eq!(effects, expected);
        assert_eq!(m.result(), Some(&take("a", 3.)));
        if kind == 0 {
            assert_eq!(run(&mut m, [Resume("b"), Pause]), [Publish(Phase::Paused)]);
        }
        assert_eq!(m.handle(Ready), []);
        assert_eq!(
            m.handle(Resume("b")),
            if kind == 0 { vec![AbandonJoin, Publish(Phase::Recording), Begin("b".into())] } else { vec![] }
        );
    }
    let mut m = Machine::new("a");
    m.handle(Restore(vec![take("a", 3.)]));
    m.handle(Resume("b"));
    assert_eq!(m.handle(Ready), [Publish(Phase::Recording), Begin("b".into())]);
    assert_eq!(
        run(&mut m, [Prepared, Elapsed(2.), Pause, Ended(2.)]),
        [Join { id: 1, paths: vec!["a".into(), "b".into()], range: None, path: "a.joined0.mp4".into() }]
    );
    assert_eq!((m.segments().len(), m.is_ending()), (2, false));
    let mut sent = Machine::new("a");
    run(&mut sent, [Restore(vec![take("a", 3.)]), Resume("b"), Ready, Prepared, Elapsed(2.), Stop]);
    assert!(sent.is_ending());
    assert_eq!(
        sent.handle(Ended(2.)),
        [Join { id: 1, paths: vec!["a".into(), "b".into()], range: None, path: "a.joined0.mp4".into() }]
    );
    assert!(!sent.is_ending());
    let mut parts = Machine::new("a");
    assert_eq!(
        parts.handle(Restore(m.segments().to_vec())),
        [Join { id: 1, paths: vec!["a".into(), "b".into()], range: None, path: "a.joined0.mp4".into() }]
    );
    assert_eq!(parts.handle(Start), []);
    assert_eq!(parts.phase(), Phase::Pausing);
    let mut failed = parts.clone();
    assert_eq!(failed.handle(Joined(1, None)).first(), Some(&Publish(Phase::Failed)));
    assert!(failed.result().is_none());
    assert_eq!(parts.handle(Joined(1, Some(take("j", 5.)))), [Publish(Phase::Paused)]);
}

#[test]
fn a_write_error_fails_the_recording() {
    for extra in [None, Some(Stop), Some(Pause)] {
        let mut m = recording_seconds(3.);
        if let Some(ev) = extra {
            m.handle(ev);
        }
        assert_eq!(
            m.handle(Failure),
            [Publish(Phase::Failed), AbandonJoin, CloseCapture, NotStored { seconds: None, sent: false }]
        );
        assert_eq!(m.handle(Ended(3.)), []);
    }
    let mut m = recording_seconds(3.);
    run(&mut m, [Pause, Ended(3.), Resume("b"), Prepared, Elapsed(1.), Stop, Ended(1.)]);
    assert_eq!(
        m.handle(Joined(1, None)),
        [Publish(Phase::Finished), CloseCapture, NotStored { seconds: Some(3.), sent: true }]
    );
    assert_eq!(m.result(), Some(&take("a", 3.)));
}

#[test]
fn a_trim_replaces_the_recording() {
    let mut m = recording_seconds(3.);
    run(&mut m, [Pause, Ended(3.)]);
    for bad in [-1.0..2.0, 1.0..4.0, 1.0..1.0] {
        assert_eq!(m.handle(Trim(bad, "t")), []);
    }
    assert_eq!(
        m.handle(Trim(1.0..2.0, "t")),
        [Join { id: 1, paths: vec!["a".into()], range: Some(1.0..2.0), path: "t".into() }]
    );
    assert!(m.trimming());
    assert_eq!(m.handle(Joined(7, Some(take("t", 1.)))), []);
    assert_eq!(m.handle(Joined(1, Some(take("t", 1.)))), [Publish(Phase::Paused)]);
    assert_eq!(m.completed(), 1.);
    assert!(!m.original_take());
    assert_eq!(m.handle(Trim(0.0..1.0, "u")).len(), 1);
    assert_eq!(m.handle(Joined(2, None)), []);
    assert_eq!(m.result().map(|t| t.path.as_str()), Some("t"));
}

#[test]
fn a_trim_shorter_than_a_message_can_be_is_refused_and_the_take_stays() {
    let mut m = recording_seconds(3.);
    run(&mut m, [Pause, Ended(3.)]);
    assert_eq!(m.handle(Trim(1.0..1.3, "t")), []);
    assert!(!m.trimming());
    assert_eq!(m.completed(), 3.);
    assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), AbandonJoin, Publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result(), Some(&take("a", 3.)));
}

#[test]
fn sending_a_missing_movie_after_reported_progress_is_a_write_error() {
    for pause_first in [false, true] {
        let mut m = recording_after(&[3.]);
        if pause_first {
            m.handle(Pause);
        }
        m.handle(Stop);
        assert_eq!(
            m.handle(Ended(0.)),
            [Publish(Phase::Finished), CloseCapture, NotStored { seconds: Some(3.), sent: true }]
        );
        assert_eq!(m.result(), Some(&take("0", 3.)));
        assert!(m.handle(Ended(0.)).is_empty());
    }
    let mut m = recording_seconds(2.);
    m.handle(Stop);
    assert_eq!(m.handle(Ended(0.)).first(), Some(&Publish(Phase::Stopped)));
    assert_eq!(m.result(), None);
    let mut empty = recording_seconds(3.);
    run(&mut empty, [Pause, Ended(3.), Resume("b"), Prepared, Pause]);
    assert_eq!(empty.handle(Ended(0.)), [Publish(Phase::Paused)]);
}

#[test]
fn a_missing_resumed_movie_is_reported_at_preview_before_sending() {
    for seconds in [0., 2.] {
        let mut m = recording_after(&[3.]);
        assert_eq!(m.handle(Pause), [End]);
        let preview = m.handle(Ended(seconds));
        if seconds == 0. {
            assert_eq!(preview, [Publish(Phase::Paused), NotStored { seconds: Some(3.), sent: false }]);
        } else {
            assert_eq!(m.handle(Joined(1, Some(take("joined", 5.)))), [Publish(Phase::Paused)]);
        }
        assert_eq!(m.handle(Ended(0.)), []);
        assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), AbandonJoin, Publish(Phase::Finished), CloseCapture]);
        assert_eq!(m.result().unwrap().seconds, 3. + seconds);
    }
}

#[test]
fn a_write_error_after_a_pause_keeps_the_finished_segment() {
    for pause in [false, true] {
        let mut m = recording_after(&[3.]);
        if pause {
            m.handle(Pause);
        }
        assert_eq!(
            m.handle(Failure),
            [Publish(Phase::Paused), CloseCapture, NotStored { seconds: Some(3.), sent: false }]
        );
        assert_eq!(m.result(), Some(&take("0", 3.)));
        assert_eq!(m.total(), 3.);
        assert_eq!(run(&mut m, [Failure, Ended(2.), Resume("2")]), []);
        assert_eq!(m.handle(Stop), [Publish(Phase::Stopping), AbandonJoin, Publish(Phase::Finished), CloseCapture]);
        assert_eq!(m.result(), Some(&take("0", 3.)));
    }
}

#[test]
fn a_write_error_while_sending_sends_the_finished_segment_and_says_so() {
    let mut m = recording_after(&[3.]);
    m.handle(Stop);
    assert_eq!(
        m.handle(Failure),
        [Publish(Phase::Finished), CloseCapture, NotStored { seconds: Some(3.), sent: true }]
    );
    assert_eq!(m.result(), Some(&take("0", 3.)));
}

#[test]
fn a_write_error_joins_every_finished_segment() {
    let mut m = recording_after(&[3., 4.]);
    assert_eq!(
        m.handle(Failure),
        [Join { id: 2, paths: vec!["0".into(), "1".into()], range: None, path: "0.joined1.mp4".into() }]
    );
    assert_eq!(m.phase(), Phase::Pausing);
    let (mut stopped, mut failed) = (m.clone(), m.clone());
    assert_eq!(
        m.handle(Joined(2, Some(take("j", 7.)))),
        [Publish(Phase::Paused), CloseCapture, NotStored { seconds: Some(7.), sent: false }]
    );
    assert_eq!(m.result(), Some(&take("j", 7.)));
    assert_eq!(
        run(&mut stopped, [Stop, Joined(2, Some(take("j", 7.)))]),
        [Publish(Phase::Finished), CloseCapture, NotStored { seconds: Some(7.), sent: true }]
    );
    assert_eq!(
        failed.handle(Joined(2, None)),
        [Publish(Phase::Paused), CloseCapture, NotStored { seconds: Some(4.), sent: false }]
    );
    assert_eq!(failed.result(), Some(&take("1", 4.)));
}

#[test]
fn an_end_that_comes_after_the_error_is_ignored() {
    for is_stop in [false, true] {
        let mut m = recording_after(&[3., 4.]);
        assert_eq!(m.handle(if is_stop { Stop } else { Pause }).last(), Some(&End));
        assert_eq!(
            m.handle(Failure),
            [Join { id: 2, paths: vec!["0".into(), "1".into()], range: None, path: "0.joined1.mp4".into() }]
        );
        assert_eq!(m.handle(Ended(2.)), []);
        assert_eq!(m.total(), 7.);
        assert_eq!(
            m.handle(Joined(2, Some(take("j", 7.)))).last(),
            Some(&NotStored { seconds: Some(7.), sent: is_stop })
        );
    }
}

#[test]
fn a_failed_join_keeps_the_longest_segment() {
    for (segments, kept) in [(&[3., 50.][..], 1usize), (&[4., 3.], 0), (&[3., 3.], 0), (&[0.2, 4.], 1)] {
        let mut m = recording_after(segments);
        run(&mut m, [Pause, Ended(2.)]);
        let expected = take(&format!("{kept}"), segments[kept]);
        assert_eq!(
            m.handle(Joined(2, None)),
            [Publish(Phase::Paused), NotStored { seconds: Some(expected.seconds), sent: false }]
        );
        assert_eq!(m.result(), Some(&expected));
        assert_eq!(m.total(), expected.seconds);
        assert_eq!(m.handle(Resume("next")), [AbandonJoin, Publish(Phase::Recording), Begin("next".into())]);
    }
    let mut full = recording_after(&[40.]);
    run(&mut full, [Elapsed(20.), Ended(20.), Joined(1, None)]);
    assert_eq!(full.handle(Resume("next")).last(), Some(&Begin("next".into())));
    let mut short = recording_after(&[0.3]);
    assert_eq!(
        run(&mut short, [Pause, Ended(0.3), Joined(1, None)]),
        [Publish(Phase::Failed), AbandonJoin, CloseCapture, NotStored { seconds: None, sent: false }]
    );
}

#[test]
fn failed_join_of_two_parts_keeps_longer_then_sends_it_on_failure() {
    let mut m = recording_after(&[2.]);
    assert_eq!(m.handle(Pause), [End]);
    assert_eq!(
        m.handle(Ended(3.)),
        [Join { id: 1, paths: vec!["0".into(), "1".into()], range: None, path: "0.joined0.mp4".into() }]
    );
    assert_eq!(m.handle(Joined(1, None)), [Publish(Phase::Paused), NotStored { seconds: Some(3.), sent: false }]);
    assert_eq!(m.result(), Some(&take("1", 3.)));
    assert_eq!(m.handle(Resume("2")), [AbandonJoin, Publish(Phase::Recording), Begin("2".into())]);
    assert_eq!(run(&mut m, [Prepared, Elapsed(5.), Stop]), [Publish(Phase::Stopping), End]);
    assert_eq!(
        m.handle(Failure),
        [Publish(Phase::Finished), CloseCapture, NotStored { seconds: Some(3.), sent: true }]
    );
    assert_eq!(m.result(), Some(&take("1", 3.)));
}

#[test]
fn a_recording_with_nothing_to_send_is_lost_aloud() {
    for (segments, extra) in [
        (&[][..], None),
        (&[], Some(Stop)),
        (&[], Some(Pause)),
        (&[0.3], None),
        (&[0.3], Some(Stop)),
    ] {
        let mut m = recording_after(segments);
        if let Some(ev) = extra {
            m.handle(ev);
        }
        assert_eq!(
            m.handle(Failure),
            [Publish(Phase::Failed), AbandonJoin, CloseCapture, NotStored { seconds: None, sent: false }]
        );
        assert!(m.result().is_none());
    }
}

#[test]
fn an_error_without_an_open_file_loses_nothing() {
    let mut paused = recording_after(&[3.]);
    run(&mut paused, [Pause, Ended(2.)]);
    let mut joining = paused.clone();
    run(&mut paused, [Joined(1, Some(take("j", 5.)))]);
    assert_eq!(paused.handle(Failure), [CloseCapture]);
    assert_eq!(paused.result(), Some(&take("j", 5.)));
    assert_eq!(joining.handle(Failure), []);
    assert_eq!(joining.handle(Joined(1, Some(take("j", 5.)))), [Publish(Phase::Paused), CloseCapture]);
}

#[test]
fn every_loss_is_said_once_and_keeps_what_is_whole() {
    enum Reply {
        Prepared,
        Ended(f64),
        Joined(i64, Option<Take>),
    }
    let mut steps = Steps(1);
    struct LossRun {
        machine: Machine,
        replies: Vec<Reply>,
        notices: Vec<Option<f64>>,
        whole: Vec<f64>,
        is_unsaid: bool,
        is_writing: bool,
    }
    impl LossRun {
        fn send(&mut self, event: Event, steps: &mut Steps, round: usize) {
            if matches!(event, Failure) && self.is_writing {
                self.is_unsaid = true;
                self.is_writing = false;
                self.replies.clear();
            }
            if let Ended(seconds) = event {
                self.is_writing = false;
                self.whole.push(seconds);
            }
            if matches!(event, Joined(_, None)) {
                self.is_unsaid = true;
            }
            for effect in self.machine.handle(event) {
                match effect {
                    Begin(_) => {
                        self.is_writing = true;
                        self.replies.push(Reply::Prepared);
                    }
                    End => {
                        let s = [0.2, 3., 10.][steps.next(3)];
                        self.replies.push(Reply::Ended(s));
                    }
                    Join { id, path, .. } => {
                        let t = if steps.next(3) == 0 {
                            None
                        } else {
                            Some(Take { path, seconds: self.machine.completed() })
                        };
                        self.replies.push(Reply::Joined(id, t));
                    }
                    NotStored { seconds, .. } => {
                        assert!(self.is_unsaid, "round {round}");
                        self.is_unsaid = false;
                        self.notices.push(seconds);
                    }
                    _ => {}
                }
            }
        }
        fn step_reply(&mut self, steps: &mut Steps, round: usize) {
            if self.replies.is_empty() {
                return;
            }
            match self.replies.remove(0) {
                Reply::Prepared => self.send(Prepared, steps, round),
                Reply::Ended(s) => self.send(Ended(s), steps, round),
                Reply::Joined(id, t) => self.send(Joined(id, t), steps, round),
            }
        }
    }
    let mut endings: BTreeMap<(u8, bool), usize> = BTreeMap::new();
    for round in 1..=20_000 {
        let mut run = LossRun {
            machine: Machine::new("0"),
            replies: Vec::new(),
            notices: Vec::new(),
            whole: Vec::new(),
            is_unsaid: false,
            is_writing: false,
        };
        run.send(Start, &mut steps, round);
        run.send(Ready, &mut steps, round);
        let count = 4 + steps.next(16);
        for index in 1..=count {
            match steps.next(8) {
                0..3 => run.step_reply(&mut steps, round),
                3 => run.send(Elapsed(3.), &mut steps, round),
                4 => run.send(Pause, &mut steps, round),
                5 | 6 => {
                    let path = format!("{index}");
                    run.send(Resume(&path), &mut steps, round);
                }
                _ => {
                    if steps.next(3) == 0 {
                        run.send(Failure, &mut steps, round);
                    }
                }
            }
        }
        run.send(Elapsed(3.), &mut steps, round);
        run.send(Stop, &mut steps, round);
        while !run.replies.is_empty() {
            run.step_reply(&mut steps, round);
        }
        assert!(!run.is_unsaid, "round {round}");
        assert_eq!(run.machine.phase() == Phase::Failed, run.notices.last() == Some(&None), "round {round}");
        if run.machine.phase() == Phase::Failed {
            assert!(!run.whole.iter().any(|&s| s >= SHORTEST), "round {round}");
        }
        *endings.entry((run.machine.phase() as u8, !run.notices.is_empty())).or_default() += 1;
    }
    for key in [(Phase::Finished as u8, false), (Phase::Finished as u8, true), (Phase::Failed as u8, true)] {
        assert!(endings.get(&key).copied().unwrap_or(0) > 500, "{key:?}");
    }
}

#[test]
fn every_sequence_ends_and_keeps_its_files() {
    enum Reply {
        Ready,
        Prepared,
        Ended(f64),
        Joined(i64, Option<Take>),
    }
    struct Recorder {
        machine: Machine,
        replies: Vec<Reply>,
        removed: BTreeSet<String>,
        opened: usize,
        closed: usize,
        is_writing: bool,
        is_prepared: bool,
        seconds: f64,
        fails_join: bool,
        problems: Vec<String>,
    }
    impl Recorder {
        fn new() -> Self {
            Self {
                machine: Machine::new("original"),
                replies: Vec::new(),
                removed: BTreeSet::new(),
                opened: 0,
                closed: 0,
                is_writing: false,
                is_prepared: false,
                seconds: 0.,
                fails_join: false,
                problems: Vec::new(),
            }
        }
        fn send(&mut self, event: Event) {
            for effect in self.machine.handle(event) {
                match effect {
                    OpenCapture => {
                        self.opened += 1;
                        self.replies.push(Reply::Ready);
                    }
                    CloseCapture => self.closed += 1,
                    Begin(path) => {
                        if self.is_writing {
                            self.problems.push("two files at once".into());
                        }
                        if self.removed.contains(&path) {
                            self.problems.push("a removed file is written again".into());
                        }
                        self.is_writing = true;
                        self.is_prepared = false;
                        self.seconds = 0.;
                        self.replies.push(Reply::Prepared);
                    }
                    End => {
                        if !self.is_writing || !self.is_prepared {
                            self.problems.push("the end of a file that isn't written".into());
                        }
                        self.replies.push(Reply::Ended(self.seconds));
                    }
                    Join { id, paths, path, .. } => {
                        if paths.iter().any(|p| self.removed.contains(p)) {
                            self.problems.push("a removed file is joined".into());
                        }
                        let t = if self.fails_join {
                            None
                        } else {
                            Some(Take { path, seconds: SHORTEST.max(self.machine.total()) })
                        };
                        self.replies.push(Reply::Joined(id, t));
                    }
                    Remove(paths) => self.removed.extend(paths),
                    AbandonJoin | Publish(_) | NotStored { .. } => {}
                }
            }
            if let Some(result) = self.machine.result()
                && self.removed.contains(&result.path)
            {
                self.problems.push("the result was removed".into());
            }
            if matches!(self.machine.phase(), Phase::Paused | Phase::Finished) && self.machine.result().is_none() {
                self.problems.push("missing result".into());
            }
        }
        fn reply(&mut self) {
            if self.replies.is_empty() {
                return;
            }
            match self.replies.remove(0) {
                Reply::Ready => self.send(Ready),
                Reply::Prepared => {
                    self.is_prepared = true;
                    self.send(Prepared);
                }
                Reply::Ended(s) => {
                    self.is_writing = false;
                    self.send(Ended(s));
                }
                Reply::Joined(id, t) => self.send(Joined(id, t)),
            }
        }
    }
    let mut endings: BTreeMap<u8, usize> = BTreeMap::new();
    for seed in 1..=40_000u64 {
        let is_restored = seed > 20_000;
        let mut steps = Steps(seed);
        let mut recorder = Recorder::new();
        recorder.fails_join = steps.next(8) == 0;
        if !is_restored {
            recorder.send(Start);
        } else if steps.next(2) == 0 {
            recorder.send(Restore(vec![take("original", 3.)]));
        } else {
            recorder.send(Restore(vec![take("original", 3.), take("part", 2.)]));
        }
        recorder.reply();
        let count = 3 + steps.next(12);
        for index in 0..count {
            match steps.next(24) {
                0..8 => recorder.reply(),
                8..13 if recorder.is_prepared && recorder.is_writing => {
                    recorder.seconds = [0.1, 0.4, 2., 30., 60.][steps.next(5)];
                    let s = recorder.seconds;
                    recorder.send(Elapsed(s));
                }
                13..16 => recorder.send(Pause),
                16..19 => {
                    let path = format!("resumed{index}");
                    recorder.send(Resume(&path));
                }
                19..22 => {
                    let upper = recorder.machine.result().map_or(1., |t| t.seconds) / 2.;
                    let path = format!("trimmed{index}");
                    recorder.send(Trim(0.0..upper, &path));
                }
                22 => recorder.send(DeviceLost),
                23 if steps.next(4) == 0 => recorder.send(Cancel),
                _ => {}
            }
        }
        recorder.send(Stop);
        for _ in 0..8 {
            recorder.reply();
        }
        assert!(recorder.problems.is_empty(), "seed {seed}: {:?}", recorder.problems);
        assert!(matches!(recorder.machine.phase(), Phase::Finished | Phase::Stopped | Phase::Failed), "seed {seed}");
        assert!(recorder.opened == 1 || (is_restored && recorder.opened == 0), "seed {seed}");
        assert!(recorder.closed > 0, "seed {seed}");
        *endings.entry(recorder.machine.phase() as u8).or_default() += 1;
    }
    for phase in [Phase::Finished, Phase::Stopped, Phase::Failed] {
        assert!(endings.get(&(phase as u8)).copied().unwrap_or(0) > 500, "{phase:?}");
    }
}
