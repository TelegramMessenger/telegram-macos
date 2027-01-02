#![forbid(unsafe_code)]

use telegram_media_checks::{ReadAction as A, ReadBuffer, ReadEvent as E, ReadQueue};

fn buffer(buffered: bool) -> ReadBuffer {
    ReadBuffer { buffered, capacity: i64::MAX, count: 0 }
}

#[test]
fn latest_seek_waits_for_the_old_read_and_ignores_its_result() {
    for buffered in [true, false] {
        for event in [E::Frame, E::End, E::Failed, E::Busy] {
            let mut q = ReadQueue::default();
            let b = buffer(buffered);
            assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
            assert_eq!(q.apply(E::Start, 0, &b, 0.0).1, A::Read);
            for _ in 0..2 {
                assert_eq!(q.apply(E::Seek, 0, &b, 0.0).0, A::Accept);
                assert!(q.seeking);
                assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
            }
            assert_eq!(q.generation, 2);
            assert_eq!(q.apply(event, 0, &b, 0.0), (A::Idle, A::Seek, 0.0));
            assert_eq!(q.apply(E::Timer, 0, &b, 0.0).0, A::Idle);
            assert!(!q.seeking);
            let effect = if buffered { A::Failed } else { A::KeepValues };
            assert_eq!(q.apply(E::Refused, 2, &b, 0.0).0, effect);
            assert!(q.failed);
            assert_eq!(q.apply(E::Seek, 2, &b, 0.0).0, if buffered { A::Idle } else { A::Accept });
        }
    }
}

#[test]
fn capacity_is_clamped_and_one_take_opens_one_slot() {
    for (buffered, limit) in [(false, 32), (true, 4)] {
        for (requested, actual) in [
            (i64::MIN, 1),
            (0, 1),
            (1, 1),
            (limit - 1, limit - 1),
            (limit, limit),
            (limit + 1, limit),
            (i64::MAX, limit),
        ] {
            let mut q = ReadQueue::default();
            let mut b = buffer(buffered);
            b.capacity = requested;
            assert_eq!(q.apply(E::Start, 0, &b, 0.0).1, A::Read);
            for i in 1..=actual {
                assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
                let work = if i == actual { A::Idle } else { A::Read };
                assert_eq!(q.apply(E::Frame, 0, &b, 0.0), (A::Value, work, 0.0));
                b.count += 1;
            }
            assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
            assert_eq!(q.apply(E::Take, 0, &b, 0.0), (A::Value, A::Read, 0.0));
            assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
        }
    }
}

#[test]
fn streaming_drops_queued_frames_on_failure_but_prefetch_drains_them() {
    for buffered in [true, false] {
        let mut q = ReadQueue::default();
        let mut b = buffer(buffered);
        q.apply(E::Start, 0, &b, 0.0);
        q.apply(E::Frame, 0, &b, 0.0);
        b.count = 1;
        assert_eq!(q.apply(E::Failed, 0, &b, 0.0).0, if buffered { A::Failed } else { A::KeepValues });
        assert!(q.failed);
        assert_eq!(q.apply(E::Take, 0, &b, 0.0).0, if buffered { A::Failed } else { A::Value });
        b.count = 0;
        assert_eq!(q.apply(E::Take, 0, &b, 0.0).0, A::Failed);
    }
}

#[test]
fn a_waiter_gets_the_frame_directly_and_a_second_subscriber_gets_busy() {
    let mut q = ReadQueue::default();
    let mut b = buffer(true);
    b.capacity = 1;
    assert_eq!(q.apply(E::Subscribe, 0, &b, 0.0), (A::Waiting, A::Read, 0.0));
    assert!(q.waiting);
    assert_eq!(q.apply(E::Subscribe, 0, &b, 0.0), (A::Busy, A::Idle, 0.0));
    assert_eq!(q.apply(E::Frame, 0, &b, 0.0), (A::Value, A::Read, 0.0));
    assert!(!q.waiting);
    assert_eq!(q.apply(E::End, 0, &b, 0.0), (A::End, A::Idle, 0.0));
    for e in [E::Subscribe, E::Take] {
        assert_eq!(q.apply(e, 0, &b, 0.0), (A::End, A::Idle, 0.0));
    }
}

#[test]
fn a_retry_is_exclusive_and_is_cancelled_by_seek_or_close() {
    for (buffered, initial) in [(false, 0.002), (true, 0.001)] {
        for event in [E::Seek, E::Close] {
            let mut q = ReadQueue::default();
            let mut b = buffer(buffered);
            assert_eq!(q.apply(E::Start, 0, &b, 0.0).1, A::Read);
            for attempt in 0..40 {
                let delay = (initial * 2.0f64.powi(attempt)).min(0.032);
                assert_eq!(q.apply(E::Busy, 0, &b, 0.5), (A::Retry, A::Idle, delay));
                assert!(q.scheduled);
                assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Idle);
                assert_eq!(q.apply(E::Timer, 0, &b, 0.0).0, A::Accept);
                assert!(!q.scheduled);
                assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Read);
            }
            assert_eq!(q.apply(E::Frame, 0, &b, 0.0).1, A::Read);
            b.count = 1;
            assert_eq!(q.apply(E::Busy, 0, &b, 0.5), (A::Retry, A::Idle, initial));
            assert_eq!(q.apply(event, 0, &b, 0.0).0, A::Accept);
            assert_eq!(q.apply(E::Timer, 0, &b, 0.0).0, A::Idle);
        }
    }
}

#[test]
fn an_inflight_seek_cannot_finish_a_later_one_after_wraparound() {
    let mut q = ReadQueue { generation: u64::MAX - 1, ..ReadQueue::default() };
    let b = buffer(true);
    for seen in [u64::MAX - 1, u64::MAX] {
        assert_eq!(q.apply(E::Seek, seen, &b, 0.0).0, A::Accept);
        assert!(q.seeking);
        let expected = if seen == u64::MAX { A::Idle } else { A::Seek };
        assert_eq!(q.apply(E::Pump, seen, &b, 0.0).1, expected);
    }
    assert_eq!(q.generation, 0);
    assert_eq!(q.apply(E::Refused, u64::MAX, &b, 0.0).0, A::Idle);
    assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Seek);
    assert!(!q.seeking);
    assert_eq!(q.apply(E::Sought, 0, &b, 0.0).0, A::Accept);
    assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Read);
}

#[test]
fn retry_jitter_has_the_same_limits_before_and_after_the_cap() {
    for (buffered, initial) in [(true, 0.001), (false, 0.002)] {
        let b = buffer(buffered);
        for attempt in [0, 1, 4, 5, 29, 30, 31, i64::MAX] {
            let base = if attempt >= 5 { 0.032 } else { initial * 2.0f64.powi(attempt as i32) };
            for (jitter, factor) in [(-1.0, 0.75), (0.0, 0.75), (0.5, 1.0), (1.0, 1.25), (2.0, 1.25), (f64::NAN, 0.75)]
            {
                let mut q = ReadQueue { active: true, pending: true, attempt, ..ReadQueue::default() };
                assert_eq!(q.apply(E::Busy, 0, &b, jitter), (A::Retry, A::Idle, base * factor));
                assert_eq!(q.attempt, attempt.saturating_add(1));
            }
        }
    }
}

#[test]
fn a_late_timer_cannot_consume_the_retry_after_a_seek() {
    let mut q = ReadQueue::default();
    let b = buffer(true);
    assert_eq!(q.apply(E::Subscribe, 0, &b, 0.0), (A::Waiting, A::Read, 0.0));
    assert_eq!(q.apply(E::Busy, 0, &b, 0.5).0, A::Retry);
    assert_eq!(q.apply(E::Seek, 0, &b, 0.0).0, A::Accept);
    assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Seek);
    assert_eq!(q.apply(E::Sought, 1, &b, 0.0).0, A::Accept);
    assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Read);
    assert_eq!(q.apply(E::Busy, 1, &b, 0.5), (A::Retry, A::Idle, 0.001));
    assert_eq!(q.apply(E::Timer, 0, &b, 0.0).0, A::Idle);
    assert!(q.scheduled && q.waiting);
    assert_eq!(q.apply(E::Timer, 1, &b, 0.0).0, A::Accept);
    assert_eq!(q.apply(E::Pump, 0, &b, 0.0).1, A::Read);
    assert_eq!(q.apply(E::Frame, 1, &b, 0.0).0, A::Value);
    assert!(!q.waiting);
}
