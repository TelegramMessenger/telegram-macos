use movie_file::{Interleaving, Timeline};

fn decode_times(presentation_times: &[i64], probe: usize, frame_rate: f64) -> Vec<i64> {
    let mut timeline = Timeline::new(90000, frame_rate);
    timeline.resolve(&presentation_times[..probe], 0);
    presentation_times.iter().map(|&t| timeline.decode_time(t)).collect()
}

#[test]
fn test_frames_in_order_decode_when_they_are_shown() {
    assert_eq!(decode_times(&[0, 3000, 6000, 9000], 4, 30.0), vec![0, 3000, 6000, 9000]);
}

#[test]
fn test_reordered_frames_decode_before_they_are_shown() {
    assert_eq!(
        decode_times(&[0, 9000, 3000, 6000, 18000, 12000, 15000], 7, 30.0),
        vec![-3000, 0, 3000, 6000, 9000, 12000, 15000]
    );
    assert_eq!(decode_times(&[0, 12000, 6000, 3000, 9000], 5, 30.0), vec![-6000, -3000, 0, 3000, 6000]);
}

#[test]
fn test_decode_times_always_grow_when_reordering_starts_after_the_probe() {
    let times = decode_times(&[0, 3000, 6000, 18000, 9000, 12000, 15000], 3, 30.0);
    assert_eq!(times, vec![0, 3000, 6000, 18000, 18001, 18002, 18003]);
}

#[test]
fn test_an_unresolved_timeline_keeps_the_first_reorder_depth() {
    let mut timeline = Timeline::new(90000, 30.0);
    assert!(!timeline.is_resolved());
    timeline.resolve(&[3000, 9000, 6000], 0);
    assert!(timeline.is_resolved());
    timeline.resolve(&[], 0);
    assert_eq!(timeline.decode_time(3000), 0);
}

#[test]
fn test_frame_ticks_follow_the_frame_rate() {
    let expected: [(f64, i64); 11] = [
        (24.0, 3750),
        (24000.0 / 1001.0, 3754),
        (30.0, 3000),
        (30000.0 / 1001.0, 3003),
        (60.0, 1500),
        (0.0, 3000),
        (-1.0, 3000),
        (f64::NAN, 3000),
        (f64::INFINITY, 3000),
        (1e-30, 2147483647),
        (1e9, 1),
    ];
    for (rate, ticks) in expected {
        assert_eq!(Timeline::new(90000, rate).frame_ticks(), ticks, "{rate}");
    }
}

#[test]
fn test_header_reservation_grows_with_the_duration() {
    assert_eq!(Timeline::reserved_header_size(0.001, 30.0, 44100), 65915);
    assert_eq!(Timeline::reserved_header_size(60.0, 240.0, 44100), 402001);
}

#[test]
fn test_aac_decoder_configuration() {
    assert_eq!(Timeline::aac_decoder_configuration(44100, 2), [0x12, 0x10]);
    assert_eq!(Timeline::aac_decoder_configuration(48000, 1), [0x11, 0x88]);
    assert_eq!(Timeline::aac_decoder_configuration(1, 2), [0x12, 0x10]);
}

#[test]
fn test_video_and_audio_stay_within_one_second() {
    let mut state = Interleaving::new();
    state.last_video_time = 5.0;
    assert!(state.accepts_video());
    state.has_audio = true;
    assert!(!state.accepts_video());
    assert!(state.accepts_audio());
    state.last_audio_time = 4.0;
    assert!(state.accepts_video());
    state.last_audio_time = 6.5;
    assert!(!state.accepts_audio());
    state.video_finished = true;
    assert!(state.accepts_audio());
    state.last_audio_time = 0.0;
    state.audio_finished = true;
    assert!(state.accepts_video());
}

#[test]
fn test_a_stalled_encoder_gets_one_more_frame() {
    let mut state = Interleaving::new();
    for frame in 0..8 {
        assert!(!state.is_encoder_full());
        state.submit_frame(f64::from(frame));
    }
    assert_eq!(state.last_video_time, 7.0);
    assert!(!state.accepts_video());
    state.raise_limit(state.encoded_frames());
    assert!(state.accepts_video());
    state.submit_frame(8.0);
    let encoded = state.encoded_frames();
    state.finish_frame();
    state.submit_frame(9.0);
    state.raise_limit(encoded);
    assert!(state.is_encoder_full());
    state.withdraw_frame();
    assert!(state.accepts_video());
}

#[test]
fn pending_frames_are_bounded_even_if_the_encoder_stays_stuck() {
    let mut state = Interleaving::new();
    for frame in 0..64 {
        assert!(state.accepts_video());
        state.submit_frame(f64::from(frame));
        state.raise_limit(0);
    }
    assert!(!state.accepts_video());
    state.finish_frame();
    assert!(state.accepts_video());
}

#[test]
fn extreme_inputs_never_panic() {
    let mut tl = Timeline::new(i32::MAX, 1e-320);
    tl.resolve(&[i64::MIN, i64::MAX], i64::MAX);
    let _ = tl.decode_time(i64::MAX);
    let _ = tl.decode_time(i64::MIN);
    let _ = Timeline::reserved_header_size(f64::NAN, f64::INFINITY, i64::MAX);
    let _ = Timeline::reserved_header_size(1e300, 1e300, i64::MAX);
    let _ = Timeline::aac_decoder_configuration(i64::MIN, i64::MAX);
    let mut state = Interleaving::new();
    state.withdraw_frame();
    state.withdraw_frame();
    assert!(!state.is_encoder_full());
}
