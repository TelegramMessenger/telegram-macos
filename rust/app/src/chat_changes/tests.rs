use super::*;
use loom_bridge::loom_bridge_free;

fn bytes(words: &[u64]) -> Vec<u8> {
    words.iter().flat_map(|w| w.to_ne_bytes()).collect()
}

fn words(bytes: &[u8]) -> Vec<u64> {
    bytes
        .chunks_exact(8)
        .map(|w| u64::from_ne_bytes(w.try_into().unwrap()))
        .collect()
}

fn session() -> u64 {
    let answer = open(0, &[]);
    assert_eq!(answer.state, 0);
    answer.id
}

fn row(id: u64) -> [u64; 6] {
    [id, 0, 0, 1, 1, 44.0f64.to_bits()]
}

fn arrival(count: u64) -> Vec<u8> {
    let mut input = vec![3, 1, count + 1];
    input.extend(row(0));
    input.extend([1, 0]);
    for id in 1..=count {
        input.extend(row(id));
    }
    input.extend(row(0));
    bytes(&input)
}

fn shown() -> Vec<u8> {
    bytes(&[
        12,
        12.0f64.to_bits(),
        500.0f64.to_bits(),
        1,
        1,
        0,
        1,
        1,
        40.0f64.to_bits(),
    ])
}

#[test]
fn invalid_inputs_and_handles_are_refused() {
    assert_ne!(open(0, &[1]).state, 0);
    let id = session();
    let mut live = [0; 8];
    let mut out = [0; 48];
    let ordinary = arrival(1);
    assert!(!classify(u64::MAX, &ordinary, &mut live));
    assert!(!classify(0, &ordinary, &mut live));
    assert!(!plan(id, &shown(), &mut out));
    assert!(!classify(id, &ordinary, &mut []));
    for size in 0..ordinary.len() {
        assert!(!classify(id, &ordinary[..size], &mut live));
    }
    for (index, bad) in [
        (0, 4),
        (1, 100),
        (2, u64::MAX),
        (3, 1),
        (4, 6),
        (4, 3 << 8),
        (4, 4 << 16),
        (4, 1 << 25),
        (9, u64::MAX),
        (10, 1),
    ] {
        let mut input = words(&ordinary);
        input[index] = bad;
        assert!(classify(id, &ordinary, &mut live));
        assert!(!classify(id, &bytes(&input), &mut live));
        assert!(!plan(id, &shown(), &mut out));
    }
    for size in 0..shown().len() {
        assert!(classify(id, &ordinary, &mut live));
        assert!(!plan(id, &shown()[..size], &mut out));
        assert!(!plan(id, &shown(), &mut out));
    }
    for (index, bad) in [(0, 99), (3, u64::MAX), (4, 3), (6, 2), (7, u64::MAX)] {
        let mut input = words(&shown());
        input[index] = bad;
        assert!(classify(id, &ordinary, &mut live));
        assert!(!plan(id, &bytes(&input), &mut out));
    }
    assert!(classify(id, &ordinary, &mut live));
    assert!(loom_bridge_free(id));
    assert!(!classify(id, &ordinary, &mut live));
    assert!(!plan(id, &shown(), &mut out));
}

#[test]
fn classify_and_plan_use_the_post_layout_height_once() {
    let id = session();
    let mut live = [0; 8];
    let mut out = [0; 48];
    assert!(classify(id, &arrival(1), &mut live));
    assert_eq!(u64::from_ne_bytes(live), 1);
    {
        let handle = find::<Mutex<ChangeSession>>(id).unwrap();
        let session = handle.lock().unwrap();
        let (changes, _) = session.pending.as_ref().unwrap();
        assert_eq!(changes.common_count, 1);
        assert_eq!(changes.arrivals, [1]);
        assert_eq!(
            changes.events,
            [telegram_chat_changes::HistoryChangeEvent::AppendedAtBottom(
                vec![1],
                HistoryRowDirection::Incoming
            )]
        );
    }
    assert!(plan(id, &shown(), &mut out));
    assert_eq!(words(&out), [1, 1, 0, 0, 1, 40.0f64.to_bits()]);
    assert!(!plan(id, &shown(), &mut out));
    assert!(classify(id, &arrival(0), &mut live));
    assert_eq!(u64::from_ne_bytes(live), EMPTY_MOTION);
    assert!(!plan(id, &bytes(&[12, 0, 0, 0, 0, 0]), &mut out));
    assert!(loom_bridge_free(id));
}

#[test]
fn large_motion_fits_the_row_buffer_and_short_output_does_not_replay() {
    let id = session();
    let mut live = [0; 8];
    let mut input = arrival(1024);
    let mut context = vec![12, 0, 400.0f64.to_bits(), 1, 1, 0, 1024];
    for key in 1..=1024 {
        context.extend([key, 1.0f64.to_bits()]);
    }
    let context = bytes(&context);
    assert!(classify(id, &input, &mut live));
    assert_eq!(u64::from_ne_bytes(live), 1);
    assert!(!plan(id, &context, &mut [0; 32]));
    assert!(!plan(id, &context, &mut input));
    assert!(classify(id, &input, &mut live));
    assert!(plan(id, &context, &mut input));
    let out = words(&input);
    assert_eq!(out[..4], [1, 1024, 0, 0]);
    let mut keys = Vec::new();
    for pair in out[4..2052].chunks_exact(2) {
        keys.push(pair[0]);
        assert_eq!(pair[1], 400.0f64.to_bits());
    }
    keys.sort_unstable();
    assert_eq!(keys, (1..=1024).collect::<Vec<_>>());
    assert!(loom_bridge_free(id));
}

#[test]
fn nested_merge_does_not_replace_the_outer_viewport_or_arrivals() {
    let outer = session();
    let inner = session();
    let mut live = [0; 8];
    let mut out = [0; 48];
    let mut own = words(&arrival(1));
    own[12] = (1 << 8) | (1 << 16);
    assert!(classify(outer, &bytes(&own), &mut live));
    let mut deletion = vec![0, 2, 1];
    deletion.extend(row(0));
    deletion.extend(row(1));
    deletion.extend([1, 1]);
    deletion.extend(row(0));
    assert!(classify(inner, &bytes(&deletion), &mut live));
    assert_eq!(u64::from_ne_bytes(live), 0);
    assert!(plan(inner, &bytes(&[12, 0, 0, 0, 1, 1, 0]), &mut out));
    assert_eq!(words(&out)[..5], [1, 0, 0, 1, 1]);
    assert!(loom_bridge_free(inner));
    let mut context = words(&shown());
    context[1] = 100.0f64.to_bits();
    assert!(plan(outer, &bytes(&context), &mut out));
    assert_eq!(words(&out), [1, 1, 0, 0, 1, 88.0f64.to_bits()]);
    assert!(loom_bridge_free(outer));
}

#[test]
fn arrival_uses_the_after_viewport_and_the_engine_follow_decision() {
    let id = session();
    let mut live = [0; 8];
    let mut out = [0; 48];
    for (flags, expected) in [(12, [0, 0, 0, 0]), (14, [5, 0, 1, 0]), (15, [0, 0, 0, 0])] {
        assert!(classify(id, &arrival(1), &mut live));
        assert_eq!(u64::from_ne_bytes(live), 1);
        assert!(plan(id, &bytes(&[flags, 0, 0, 0, 0, 0]), &mut out));
        assert_eq!(words(&out)[..4], expected);
        if expected[2] == 1 {
            assert_eq!(words(&out)[4], 1);
        }
    }
    assert!(loom_bridge_free(id));
}
