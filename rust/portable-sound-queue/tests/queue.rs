use portable_sound_queue::{CopySpan, Output, Queue, Render};

#[derive(Default)]
struct Trace {
    copies: Vec<CopySpan<u64>>,
    retired: Vec<u64>,
}

impl Output for Trace {
    type Token = u64;

    fn copy(&mut self, span: CopySpan<u64>) {
        assert!(!self.retired.contains(&span.token));
        self.copies.push(span);
    }

    fn retire(&mut self, token: u64) {
        assert!(!self.retired.contains(&token));
        self.retired.push(token);
    }
}

fn filled(render: Render) -> (usize, portable_sound_queue::Follow) {
    match render {
        Render::Filled { frames, follow } => (frames, follow),
        other => panic!("unexpected {other:?}"),
    }
}

#[test]
fn gap_and_partial_consumption_preserve_the_original_payload_offset() {
    let mut q = Queue::new(1_000).unwrap();
    let mut output = Trace::default();
    assert!(q.append(1, 4, 0.010));

    let (n, follow) = filled(q.render(12, 0.0, 1.0, || 0.0, &mut output));
    assert_eq!(n, 12);
    assert!(follow.starting);
    assert_eq!(follow.until, 0.012);
    assert_eq!(q.finish_follow(follow, 0.0), 0.0);
    assert_eq!(
        output.copies,
        [CopySpan { token: 1, source_frame: 0, destination_frame: 10, frames: 2 }],
    );
    assert!(output.retired.is_empty());

    let (n, follow) = filled(q.render(4, 0.0, 1.0, || panic!("driving"), &mut output));
    assert_eq!(n, 2);
    assert!(!follow.starting);
    assert_eq!(follow.until, 0.014);
    q.finish_follow(follow, 0.0);
    assert_eq!(
        output.copies[1],
        CopySpan { token: 1, source_frame: 2, destination_frame: 0, frames: 2 },
    );
    assert_eq!(output.retired, [1]);
}

#[test]
fn a_gap_keeps_its_last_millisecond_across_device_buffers() {
    let mut q = Queue::new(48_000).unwrap();
    let mut output = Trace::default();
    assert!(q.append(1, 1024, 0.021));
    let (n, follow) = filled(q.render(960, 0.0, 1.0, || 0.0, &mut output));
    assert_eq!(n, 960);
    assert!(output.copies.is_empty());
    q.finish_follow(follow, 0.0);

    let (n, _) = filled(q.render(960, 0.020, 1.0, || panic!("driving"), &mut output));
    assert_eq!(n, 960);
    assert_eq!(output.copies, [CopySpan { token: 1, source_frame: 0, destination_frame: 48, frames: 912 }]);
}

#[test]
fn stale_and_unread_chunks_are_retired_once_even_when_closed_repeatedly() {
    let mut q = Queue::new(1_000).unwrap();
    let mut output = Trace::default();
    assert!(q.append(1, 9, -0.02));
    assert!(q.append(2, 20, -0.005));
    assert!(q.append(3, 10, 0.100));
    let (_, follow) = filled(q.render(4, 0.0, 1.0, || 0.0, &mut output));
    q.finish_follow(follow, 0.0);
    assert_eq!(output.retired, [1]);
    assert_eq!(
        output.copies,
        [CopySpan { token: 2, source_frame: 5, destination_frame: 0, frames: 4 }],
    );
    q.close(&mut output);
    q.close(&mut output);
    assert_eq!(output.retired, [1, 2, 3]);
    assert!(!q.has_room());
    assert!(!q.append(4, 1, 0.0));
    assert_eq!(q.render(4, 0.0, 1.0, || panic!("closed"), &mut output), Render::Empty);
}

#[test]
fn hold_expires_only_at_the_swift_threshold_and_releases_before_drop() {
    let mut q = Queue::new(1_000).unwrap();
    let mut output = Trace::default();
    assert!(q.append(1, 4, 1.0));
    q.hold(Some(1.0));
    assert!(!q.tick(1.29, 1.0, |_, _| panic!("held"), &mut output));
    assert!(q.tick(1.31, 1.0, |release, read| {
        assert!(release && read);
        1.01
    }, &mut output));
    assert_eq!(output.retired, [1]);
}

#[test]
fn malformed_frames_cannot_enter_the_queue_or_overflow_it() {
    assert!(Queue::<u64>::new(0).is_none());
    let mut q = Queue::new(48_000).unwrap();
    assert!(!q.append(1, 0, 0.0));
    assert!(!q.append(2, usize::MAX, 1.0));
    for at in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 1e99, -1e99] {
        assert!(!q.append(3, 4, at));
    }
    assert!(q.has_room());
    assert!(q.append(4, 48_000, 0.0));
    assert!(!q.has_room());
}
