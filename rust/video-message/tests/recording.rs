#![forbid(unsafe_code)]
use telegram_video_message::{Effect::*, Event::*, Machine, Phase, Take};

fn recording() -> Machine {
    let mut m = Machine::new("a");
    assert_eq!(m.handle(Start), [Publish(Phase::Starting), OpenCapture]);
    assert_eq!(m.handle(Ready), [Publish(Phase::Recording), Begin("a".into())]);
    m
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
    assert!(m.handle(Joined(1, Some(Take { path: "cut".into(), seconds: 1. }))).is_empty());
    assert!(m.trimming());
    assert_eq!(
        m.handle(Joined(2, Some(Take { path: "second".into(), seconds: 2. }))),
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
