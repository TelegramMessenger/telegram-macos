use telegram_hls_playback::{
    Average, Buffer, Estimator, Key, Level, NetworkClass, Part, Stats, Store, Track,
    abr::{Conditions, Limits, Progress, prefer_disk},
    bar, part_range,
    player::{Links, Player, Quality},
    quality, start_level,
};

const LEVELS: [Level; 4] = [level(360, 290_000), level(480, 600_000), level(720, 1_200_000), level(1080, 1_650_000)];
const FIVE_SECONDS: [Option<f64>; 4] = [Some(5.0); 4];

const fn level(height: i64, bandwidth: i64) -> Level {
    Level { key: height, height, bandwidth }
}

fn close(value: f64, expected: f64) {
    assert!((value - expected).abs() <= expected.abs() * 1e-9 + 1e-9, "{value} {expected}");
}

fn conditions(last_level: Option<usize>, starvation: f64) -> Conditions<'static> {
    Conditions {
        levels: &LEVELS,
        durations: &FIVE_SECONDS,
        errors: &[0; 4],
        bottom: 0,
        top: 3,
        last_level,
        last_duration: Some(5.0),
        starvation,
        first_byte: 0.1,
        playlist_seconds: 0.0,
    }
}

fn sampled(default: f64, samples: &[(f64, i64)]) -> Estimator {
    let mut estimator = Estimator::new(default);
    for &(duration, bytes) in samples {
        estimator.sample(duration, bytes);
    }
    estimator
}

#[test]
fn a_video_starts_with_the_quality_that_the_chat_loads_ahead() {
    for (keys, picked, expected) in [
        (&[360, 480, 720, 1080][..], None, Some(720)),
        (&[1080, 720, 480, 360], None, Some(720)),
        (&[240, 360], None, Some(240)),
        (&[600], None, Some(600)),
        (&[], None, None),
        (&[480, 720], Some(700), Some(720)),
        (&[480, 720], Some(144), Some(480)),
        (&[720, 480], Some(600), Some(480)),
        (&[i64::MIN, i64::MAX], Some(0), Some(i64::MAX)),
        (&[], Some(480), None),
    ] {
        assert_eq!(quality(keys, picked), expected, "{keys:?} {picked:?}");
    }
}

/// The app names the qualities in any order, and the key of an upright video is not its height.
#[test]
fn levels_go_from_the_lowest_to_the_best() {
    let levels = |qualities: &[Level]| {
        let qualities = qualities.iter().map(|&level| Quality { level, file: 1, size: 1 }).collect();
        Player::new(7, qualities, 720, Links::default(), 0.0).levels().to_vec()
    };
    let slow = level(720, 900_000);
    assert_eq!(levels(&[LEVELS[2], LEVELS[0], slow, LEVELS[3]]), [LEVELS[0], slow, LEVELS[2], LEVELS[3]]);
    let upright = |key, height| Level { key, ..level(height, 1_000_000) };
    assert_eq!(levels(&[upright(480, 1280), upright(720, 960)]), [upright(720, 960), upright(480, 1280)]);
}

#[test]
fn a_stored_opening_wins_at_any_level() {
    let start = |top, suitable, stored: &[usize]| start_level(top, suitable, |level| stored.contains(&level));
    assert_eq!(start(3, 2, &[1, 3]), 3);
    assert_eq!(start(2, 2, &[1, 3]), 1);
    assert_eq!(start(1, 2, &[]), 1);
    assert_eq!(start(3, 2, &[]), 2);
    assert_eq!(start(3, 3, &[1]), 1);
}

#[test]
fn one_sample_is_the_estimate() {
    close(sampled(500_000.0, &[(1000.0, 1_000_000)]).estimate(), 8_000_000.0);
    close(sampled(500_000.0, &[(0.0, 2_000_000)]).estimate(), 800_000_000.0);
    let empty = sampled(1_234_000.0, &[(100.0, 0)]);
    assert!(!empty.can_estimate());
    assert_eq!(empty.estimate(), 1_234_000.0);

    let mut average = Average::new(3.0);
    average.sample(0.25, 1000.0);
    close(average.estimate(), 1000.0);
    assert_eq!(average.weight(), 0.25);
}

#[test]
fn an_average_keeps_its_value_with_another_weight() {
    let mut average = Average::new(3.0);
    average.sample(2.0, 1000.0);
    average.sample(1.0, 3000.0);
    let light = average.with_weight(0.5);
    close(light.estimate(), average.estimate());
    assert_eq!(light.weight(), 0.5);
}

#[test]
fn a_level_without_a_playlist_is_not_chosen() {
    let durations = [Some(5.0), Some(5.0), Some(5.0), None];
    let conditions = Conditions { durations: &durations, ..conditions(Some(1), 30.0) };
    assert_eq!(conditions.best_level(Limits::careful(100_000_000.0, 3, 34.0)), Some(2));
    assert_eq!(conditions.next_level(100_000_000.0, 1), 2);
}

#[test]
fn the_only_level_is_always_chosen() {
    let conditions =
        Conditions { levels: &LEVELS[2..3], durations: &[Some(5.0)], errors: &[0], top: 0, ..conditions(Some(0), 0.0) };
    assert_eq!(conditions.best_level(Limits::careful(1.0, 0, 0.0)), Some(0));
    assert_eq!(conditions.next_level(1.0, 0), 0);
}

#[test]
fn the_target_comes_from_samples_then_from_a_seed_then_from_the_chat() {
    assert_eq!(conditions(None, 0.0).target_level(None, 2), 2);
    assert_eq!(Conditions { top: 1, ..conditions(None, 0.0) }.target_level(None, 2), 1);
    assert_eq!(conditions(None, 0.0).target_level(Some(&Estimator::new(1_300_000.0)), 2), 1);
    assert_eq!(conditions(None, 0.0).target_level(Some(&Estimator::new(100_000.0)), 2), 0);
    let slow = sampled(50_000_000.0, &[(2000.0, 100_000)]);
    assert_eq!(conditions(Some(2), 20.0).target_level(Some(&slow), 2), 0);
}

#[test]
fn a_stored_segment_wins_at_or_above_the_target() {
    let prefer = |target, top, stored: &[usize]| prefer_disk(target, top, |level| stored.contains(&level));
    assert_eq!(prefer(1, 2, &[0, 2, 3]), (2, true));
    assert_eq!(prefer(1, 2, &[3]), (1, false));
    assert_eq!(prefer(2, 3, &[0]), (2, false));
    assert_eq!(prefer(3, 1, &[]), (1, false));
}

const SLOW_LOAD: Progress = Progress {
    level: 3,
    duration: 5.0,
    expected_bytes: 2_000_000,
    loaded_bytes: 100_000,
    elapsed_ms: 3000.0,
    playback_rate: 1.0,
};

#[test]
fn a_load_that_would_stop_playback_gives_way_to_a_lower_level() {
    let estimator = sampled(500_000.0, &[(1000.0, 250_000)]);
    let abandon = |load: Progress, starvation| conditions(Some(load.level), starvation).abandon(&load, &estimator);

    let slow = abandon(SLOW_LOAD, 2.0).unwrap();
    assert!(slow.level < 3);
    assert_eq!(slow.reset, Some(290_000.0));
    assert_eq!(slow.estimator, Estimator::new(290_000.0));

    let behind = abandon(Progress { loaded_bytes: 312_500, elapsed_ms: 2600.0, ..SLOW_LOAD }, 6.0).unwrap();
    assert_eq!((behind.level, behind.reset, behind.estimator.estimate()), (0, Some(290_000.0), 290_000.0));

    let near = Progress { expected_bytes: 1_800_000, loaded_bytes: 500_000, elapsed_ms: 2600.0, ..SLOW_LOAD };
    let near = abandon(near, 6.0).unwrap();
    assert_eq!((near.level, near.reset), (2, None));
}

#[test]
fn a_load_goes_on_when_nothing_is_gained() {
    let estimator = sampled(500_000.0, &[(1000.0, 250_000)]);
    for (load, starvation) in [
        (Progress { elapsed_ms: 2000.0, ..SLOW_LOAD }, 2.0),
        (Progress { elapsed_ms: 2500.0, ..SLOW_LOAD }, 2.0),
        (Progress { level: 0, ..SLOW_LOAD }, 2.0),
        (Progress { playback_rate: 0.0, ..SLOW_LOAD }, 2.0),
        (Progress { loaded_bytes: 2_000_000, ..SLOW_LOAD }, 2.0),
        (SLOW_LOAD, 120.0),
    ] {
        assert_eq!(conditions(Some(load.level), starvation).abandon(&load, &estimator), None, "{load:?}");
    }
}

fn networks() -> (Store, NetworkClass, NetworkClass) {
    let mut store = Store::new();
    let (wifi, cellular) = (store.class("wifi"), store.class("cellular-lte"));
    (store, wifi, cellular)
}

fn fast_second(store: &mut Store, class: NetworkClass, now: f64) -> f64 {
    store.sample(class, 1000.0, 1_250_000, 500_000.0, now).estimate()
}

#[test]
fn players_share_samples_within_a_kind_of_network() {
    let (mut store, wifi, cellular) = networks();
    assert_eq!(store.estimator(wifi), None);
    assert_eq!((store.class("wifi"), store.name(cellular)), (wifi, "cellular-lte"));
    close(fast_second(&mut store, wifi, 1.0), 10_000_000.0);
    close(store.estimator(wifi).unwrap().estimate(), 10_000_000.0);
    assert_eq!(store.estimator(cellular), None);
}

#[test]
fn a_long_silence_makes_the_estimate_lighter() {
    for (silence, samples) in [(600.0, 1), (5.0, 20)] {
        let (mut store, wifi, _) = networks();
        for second in 1..=20 {
            fast_second(&mut store, wifi, f64::from(second));
        }
        let estimate = store.sample(wifi, 1000.0, 250_000, 500_000.0, 20.0 + silence).estimate();
        let mut expected = sampled(500_000.0, &vec![(1000.0, 1_250_000); samples]);
        expected.sample(1000.0, 250_000);
        close(estimate, expected.estimate());
    }
}

#[test]
fn a_seed_counts_until_the_first_sample() {
    let (mut store, wifi, _) = networks();
    store.seed(wifi, 8_000_000.0);
    assert_eq!(store.estimator(wifi), Some(&Estimator::new(8_000_000.0)));
    store.seed(wifi, 2_000_000.0);
    assert_eq!(store.estimator(wifi), Some(&Estimator::new(2_000_000.0)));
    close(fast_second(&mut store, wifi, 1.0), 10_000_000.0);
    store.seed(wifi, 1_000_000.0);
    close(store.estimator(wifi).unwrap().estimate(), 10_000_000.0);
}

enum Step {
    Begin(usize, f64),
    End(usize, f64, f64),
    Cancel(usize, f64),
}

#[test]
fn loads_that_run_together_share_the_seconds() {
    use Step::{Begin, Cancel, End};
    let cases: [&[Step]; 12] = [
        &[Begin(0, 0.0), End(0, 1.0, 1.0)],
        &[Begin(0, 0.0), Begin(1, 0.7), End(0, 1.0, 1.0), End(1, 1.8, 0.8)],
        &[Begin(1, 1.0), Begin(0, 0.0), Begin(2, 2.0), End(1, 5.0, 5.0), End(0, 3.0, 0.0), End(2, 6.0, 1.0)],
        &[Begin(0, 0.0), Begin(1, 10.0), Begin(2, 30.0), End(0, 5.0, 5.0), End(1, 20.0, 10.0), End(2, 31.0, 1.0)],
        &[Begin(0, 0.0), Begin(1, 10.0), End(0, 5.0, 5.0), Begin(2, 4.0), End(2, 7.0, 2.0), End(1, 20.0, 10.0)],
        &[Begin(0, 0.0), Begin(1, 10.0), End(1, 20.0, 20.0), End(0, 5.0, 0.0), Begin(2, 30.0), End(2, 31.0, 1.0)],
        &[Begin(0, 0.0), End(0, 1.0, 1.0), Begin(1, 3.0), End(1, 4.0, 1.0)],
        &[Begin(0, 0.0), Begin(1, 0.5), Cancel(0, 1.0), End(1, 2.0, 2.0)],
        &[Begin(0, 0.0), Begin(1, 10.0), End(0, 5.0, 5.0), Begin(2, 20.0), Cancel(1, 15.0), End(2, 30.0, 20.0)],
        &[
            Begin(0, 0.0),
            Begin(1, 4.0),
            Begin(2, 10.0),
            Cancel(1, 12.0),
            End(0, 5.0, 5.0),
            Begin(3, 30.0),
            End(2, 20.0, 15.0),
            End(3, 31.0, 1.0),
        ],
        &[Begin(0, 0.0), Begin(1, 4.0), Begin(2, 10.0), End(0, 5.0, 5.0), Cancel(1, 12.0), End(2, 20.0, 15.0)],
        &[Begin(0, 0.0), End(0, 1.0, 1.0), End(0, 9.0, 0.0)],
    ];
    for (number, case) in cases.iter().enumerate() {
        let (mut store, wifi, _) = networks();
        let mut loads = [None; 4];
        for step in *case {
            match *step {
                Begin(load, now) => loads[load] = Some(store.begin(wifi, now)),
                Cancel(load, now) => store.cancel(loads[load].unwrap(), now),
                End(load, now, charged) => {
                    let seconds = store.end(loads[load].unwrap(), now);
                    assert!((seconds - charged).abs() < 1e-9, "{number}: {load} {seconds}");
                }
            }
        }
    }
}

#[test]
fn kinds_of_network_do_not_share_seconds() {
    let (mut store, wifi, cellular) = networks();
    let first = store.begin(wifi, 0.0);
    let second = store.begin(cellular, 0.5);
    close(store.end(first, 1.0), 1.0);
    close(store.end(second, 1.5), 1.0);
}

fn part(level: usize, index: usize, start: f64, end: f64) -> Part {
    Part { key: Key { level, index }, start, end }
}

fn buffer(parts: &[Part]) -> Buffer {
    let mut buffer = Buffer::default();
    for &part in parts {
        buffer.insert(part);
    }
    buffer
}

fn indices(keys: &[Key]) -> Vec<usize> {
    keys.iter().map(|key| key.index).collect()
}

#[test]
fn parts_are_kept_by_start_and_replaced_by_key() {
    let mut buffer = buffer(&[
        part(3, 4, f64::NAN, 1.0),
        part(1, 2, 10.0, 15.0),
        part(1, 0, 0.0, 5.0),
        part(2, 1, 5.0, 10.0),
        part(1, 1, 5.0, 10.0),
    ]);
    let keys: Vec<_> = buffer.parts().iter().map(|part| (part.key.level, part.key.index)).collect();
    assert_eq!(keys, [(1, 0), (2, 1), (1, 1), (1, 2)]);
    assert!(buffer.contains(Key { level: 1, index: 1 }));
    assert!(!buffer.contains(Key { level: 3, index: 1 }));
    buffer.insert(part(1, 0, 0.0, 4.9));
    assert_eq!((buffer.parts().len(), buffer.parts()[0].end), (4, 4.9));
}

#[test]
fn small_gaps_count_as_buffered() {
    let joined = buffer(&[part(1, 0, 0.0, 5.0), part(1, 1, 5.05, 10.0)]);
    assert_eq!(joined.runs().collect::<Vec<_>>(), [0.0..10.0]);
    assert_eq!((joined.end_from(1.0), joined.length_from(1.0)), (Some(10.0), 9.0));
    let apart = buffer(&[part(1, 0, 0.0, 5.0), part(1, 1, 5.2, 10.0)]);
    assert_eq!(apart.runs().collect::<Vec<_>>(), [0.0..5.0, 5.2..10.0]);
    assert_eq!(apart.end_from(1.0), Some(5.0));
    assert_eq!(buffer(&[part(1, 0, 0.04, 5.0)]).end_from(0.0), Some(5.0));
}

#[test]
fn nothing_is_buffered_at_the_end_of_a_part() {
    let parts = buffer(&[part(1, 0, 0.0, 5.0)]);
    for (buffer, position) in [(&Buffer::default(), 0.0), (&parts, 5.0), (&parts, 7.0)] {
        assert_eq!((buffer.end_from(position), buffer.length_from(position)), (None, 0.0), "{position}");
    }
}

#[test]
fn the_later_of_two_parts_is_on_screen() {
    let buffer = buffer(&[part(1, 0, 0.0, 5.0), part(2, 1, 4.9, 9.9)]);
    let level = |position| buffer.part_at(position).map(|part| part.key.level);
    assert_eq!((level(4.95), level(2.0), level(9.9)), (Some(2), Some(1), None));
}

#[test]
fn old_parts_go_at_the_borders_of_segments() {
    let parts: Vec<_> = (0..26).map(|index| part(1, index, index as f64 * 4.0, (index + 1) as f64 * 4.0)).collect();
    let mut long = buffer(&parts);
    assert_eq!(indices(&long.trim(101.3, 4.0, 30.0)), (0..17).collect::<Vec<_>>());
    assert_eq!(long.parts()[0].start, 68.0);
    let mut short = buffer(&[part(1, 0, 0.0, 5.0)]);
    assert_eq!(short.trim(20.0, 5.0, 30.0), []);
    assert_eq!(short.trim(20.0, 0.0, 30.0), []);
    assert_eq!(short.parts().len(), 1);
}

#[test]
fn a_new_quality_removes_what_is_ahead() {
    let parts: Vec<_> = (0..4).map(|index| part(1, index, index as f64 * 5.0, (index + 1) as f64 * 5.0)).collect();
    let mut buffer = buffer(&parts);
    assert_eq!(indices(&buffer.remove_ahead(12.0)), [2, 3]);
    assert_eq!(indices(&buffer.remove_all()), [0, 1]);
    assert_eq!(buffer, Buffer::default());
}

#[test]
fn a_part_starts_with_its_sound_and_ends_with_its_last_track() {
    let track = |start, duration| Some(Track { start, duration });
    for (audio, video, expected) in [
        (track(70.031383, 0.334853), track(70.0, 5.0), Some((70.031383, 75.0))),
        (track(65.039093, 4.99229), track(65.0, 5.0), Some((65.039093, 65.039093 + 4.99229))),
        (None, track(75.0, 0.95), Some((75.0, 75.95))),
        (track(80.0, 0.0), track(75.0, 0.95), Some((75.0, 75.95))),
        (track(10.2, 4.8), track(10.0, 5.0), Some((10.2, 15.0))),
        (track(10.25, 4.75), track(10.0, 5.0), Some((10.0, 15.0))),
        (track(12.0, 3.0), track(10.0, 5.0), Some((10.0, 15.0))),
        (track(10.0, 5.0), None, Some((10.0, 15.0))),
        (track(0.0, 0.0), None, None),
        (None, None, None),
    ] {
        assert_eq!(part_range(audio, video), expected);
    }
}

#[test]
fn a_video_plays_on_where_its_sound_comes_late() {
    let track = |start, end| Some(Track { start, duration: end - start });
    for sound in [3.0, 12.0] {
        let parts = (0..4).filter_map(|index| {
            let (start, end) = (index as f64 * 5.0, (index + 1) as f64 * 5.0);
            let audio = if sound < end { track(f64::max(start, sound), end) } else { None };
            part_range(audio, track(start, end)).map(|(start, end)| part(0, index, start, end))
        });
        let buffer = buffer(&parts.collect::<Vec<_>>());
        assert_eq!(buffer.runs().collect::<Vec<_>>(), [0.0..20.0], "sound from {sound}");
    }
}

#[test]
fn waiting_is_a_stall_or_belongs_to_a_seek() {
    type Event = fn(&mut Stats);
    type Waits = (u32, f64, u32, f64);
    let cases: [(&[Event], Waits); 5] = [
        (
            &[
                |stats| stats.first_frame(0.0),
                |stats| stats.status(false, true, 0.0),
                |stats| stats.status(true, true, 10.0),
                |stats| stats.status(false, true, 12.0),
            ],
            (1, 2.0, 0, 0.0),
        ),
        (
            &[
                |stats| stats.status(true, true, 0.0),
                |stats| stats.status(false, true, 1.0),
                |stats| stats.first_frame(1.0),
            ],
            (0, 0.0, 0, 0.0),
        ),
        (
            &[
                |stats| stats.first_frame(0.0),
                |stats| stats.status(false, true, 0.0),
                |stats| stats.seek(5.0),
                |stats| stats.status(true, true, 5.0),
                |stats| stats.status(false, true, 5.5),
            ],
            (0, 0.0, 1, 0.5),
        ),
        (
            &[
                |stats| stats.first_frame(0.0),
                |stats| stats.status(false, true, 0.0),
                |stats| stats.status(false, false, 3.0),
                |stats| stats.status(true, false, 4.0),
                |stats| stats.status(false, false, 6.0),
            ],
            (0, 0.0, 0, 0.0),
        ),
        (
            &[
                |stats| stats.first_frame(0.0),
                |stats| stats.status(true, true, 1.0),
                |stats| stats.seek(3.0),
                |stats| stats.status(true, true, 4.0),
            ],
            (1, 2.0, 1, 1.0),
        ),
    ];
    for (number, (events, expected)) in cases.into_iter().enumerate() {
        let mut stats = Stats::default();
        for event in events {
            event(&mut stats);
        }
        let summary = stats.summary();
        let found = (summary.stalls, summary.stall_time, summary.seek_waits, summary.seek_wait_time);
        assert_eq!(found, expected, "{number}");
    }
}

#[test]
fn played_time_is_counted_by_level() {
    let mut stats = Stats::default();
    for (level, is_playing, now) in
        [(Some(2), true, 0.0), (None, true, 2.0), (None, false, 5.0), (Some(3), true, 6.0), (Some(3), false, 7.0)]
    {
        stats.playhead(level, is_playing, now);
    }
    let summary = stats.summary();
    assert_eq!((summary.played_time, summary.level_switches), (6.0, 1));
    assert_eq!(summary.level_times, [(2, 2.0), (3, 1.0)].into());

    let mut stats = Stats::default();
    for (level, now) in [(2, 0.0), (3, 10.0), (3, 15.0)] {
        stats.playhead(Some(level), true, now);
    }
    let summary = stats.summary();
    assert_eq!((summary.played_time, summary.level_switches), (15.0, 1));
    assert_eq!(summary.level_times, [(2, 10.0), (3, 5.0)].into());
}

#[test]
fn the_bar_shows_the_parts_without_the_gaps_that_nobody_hears() {
    let ten = Some(10.0);
    let longest = i64::MAX as f64 / 1000.0;
    for (name, duration, parts, expected) in [
        ("one part", ten, &[[1.0, 3.0]][..], Some((&[[800, 3200]][..], 10_000))),
        ("a small gap", ten, &[[0.0, 5.0], [5.1, 8.0]], Some((&[[0, 8200]], 10_000))),
        ("a large gap", ten, &[[0.0, 2.0], [6.0, 8.0]], Some((&[[0, 2200], [5800, 8200]], 10_000))),
        ("a part inside another", ten, &[[0.0, 6.0], [1.0, 2.0]], Some((&[[0, 6200]], 10_000))),
        ("after the end", Some(5.0), &[[6.0, 8.0]], Some((&[], 5000))),
        ("over the end", Some(5.0), &[[4.5, 6.0]], Some((&[[4300, 5000]], 5000))),
        ("before the start", ten, &[[-4.0, -1.0]], Some((&[], 10_000))),
        ("a part without times", ten, &[[f64::NAN, f64::NAN]], Some((&[[0, 10_000]], 10_000))),
        ("nothing", ten, &[], Some((&[], 10_000))),
        ("no length", Some(0.0), &[[1.0, 2.0]], Some((&[], 0))),
        ("less than a millisecond", Some(0.0009), &[[0.0, 0.01]], Some((&[], 0))),
        ("endless", Some(f64::INFINITY), &[[1.0, 3.0]], None),
        ("not a number", Some(f64::NAN), &[[1.0, 3.0]], None),
        ("below zero", Some(-1.0), &[[1.0, 3.0]], None),
        ("more milliseconds than a number holds", Some(longest), &[[1.0, 3.0]], None),
        ("an unknown length", None, &[[1.0, 3.0]], None),
    ] {
        let part = |(index, &[start, end]): (usize, &[f64; 2])| Part { key: Key { level: 0, index }, start, end };
        let shown = bar(&parts.iter().enumerate().map(part).collect::<Vec<_>>(), duration);
        let shown = shown.map(|(ranges, end)| (ranges.iter().map(|range| [range.start, range.end]).collect(), end));
        assert_eq!(shown, expected.map(|(ranges, end)| (ranges.to_vec(), end)), "{name}");
    }
    assert!(bar(&[], Some(longest.next_down())).is_some());
}

#[test]
fn a_file_says_how_fast_it_has_to_come() {
    let bandwidth = |size, seconds| Quality::new(720, 720, 1, size, seconds).level.bandwidth;
    assert_eq!(bandwidth(10_000, Some(10.0)), 8000);
    assert_eq!(bandwidth(10_009, Some(10.0)), 8000);
    assert_eq!(bandwidth(10_000, None), 1_000_000);
    assert_eq!(bandwidth(10_000, Some(0.0)), 1_000_000);
    assert_eq!(bandwidth(i64::MAX, Some(0.001)), i64::MAX);
}
