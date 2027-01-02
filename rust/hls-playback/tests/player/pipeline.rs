use crate::stage::{Outcome, Stage, fail};
use telegram_hls_playback::player::Links;

/// Two segments of any level fit on the way at once.
const LIGHT: [(i64, i64); 4] = [(360, 290_000), (480, 500_000), (720, 800_000), (1080, 1_250_000)];

fn light() -> Stage {
    Stage::of(&LIGHT, 2, vec![vec![5.0; 24]; 4], Links::default())
}

/// 20 s of 720p are on disk and the two segments after them are on their way.
fn opened(speed: f64) -> Stage {
    let mut stage = Stage::after(speed);
    stage.set_speed(speed);
    stage.store(2, 20.0);
    stage.pick(2);
    stage
}

#[test]
fn the_next_load_begins_when_the_rest_of_this_one_is_on_its_way() {
    let mut stage = Stage::new();
    stage.set_speed(4_000_000.0);
    stage.pick(3);
    stage.open();
    stage.run(10.0);
    let [first, second, third] = [0, 1, 2].map(|index| stage.load(3, index));
    assert!(second.start >= first.end, "the first segment loads alone");
    assert!(third.start < second.end);
    // 1,031,250 bytes less 15 parts are the first rest below 786,432.
    let expected = second.start + 0.05 + 15.0 * 16_384.0 * 8.0 / 4_000_000.0;
    assert!((third.start - expected).abs() < 1e-6, "{} {expected}", third.start);
}

#[test]
fn two_loads_run_at_most() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    stage.playhead(0.0, true);
    stage.open();
    stage.play_to(60.0);
    let segments = || stage.loads.iter().filter(|load| load.index.is_some());
    let running = |time| segments().filter(|load| load.start <= time && time < load.end).count();
    assert_eq!(segments().map(|load| running(load.start)).max(), Some(2));
}

#[test]
fn a_load_begins_while_the_part_before_it_is_made() {
    let mut stage = Stage::new();
    (stage.making, stage.part) = (0.2, i64::MAX);
    stage.pick(3);
    stage.open();
    stage.run(3.0);
    assert_eq!(stage.load(3, 2).start, stage.load(3, 1).end);
}

#[test]
fn a_second_load_that_ends_first_joins_later() {
    let mut stage = opened(10_000_000.0);
    let late = stage.bytes(2, 4);
    stage.is_silent = Box::new(move |_, range| range.start == late.start);
    stage.open();
    stage.run(1.0);
    assert_eq!(stage.made()[4..], [(2, 5)]);
    assert_eq!(stage.shown(), [0.0..20.0, 25.0..30.0]);
    stage.store_segment(2, 4);
    stage.look();
    assert_eq!(stage.made()[5], (2, 4));
    assert_eq!(stage.shown(), [0.0..30.0]);
}

#[test]
fn giving_up_a_load_cancels_the_one_behind_it() {
    let mut stage = light();
    stage.slow_down(&[3]);
    stage.open();
    stage.run(0.4);
    assert_eq!(stage.loaded(), [(2, 0), (3, 1), (3, 2)]);
    stage.play_to(3.5);
    assert!(stage.has_logged("abandon level=1080 index=1"));
    let [first, second] = [1, 2].map(|index| stage.load(3, index));
    assert_eq!([first.outcome, second.outcome], [Outcome::Cancelled; 2]);
    assert_eq!(first.end, second.end);
    assert!(stage.loaded()[3].0 < 3);
}

#[test]
fn a_pick_cancels_both_loads() {
    let mut stage = light();
    stage.measure(1_000_000.0);
    stage.store(3, 5.0);
    stage.pick(3);
    stage.open();
    assert_eq!(stage.loaded(), [(3, 1), (3, 2)]);
    stage.pick(1);
    assert_eq!(stage.with(Outcome::Cancelled).len(), 2);
    assert!(stage.loaded()[2..].iter().all(|(level, _)| *level == 1));
}

#[test]
fn a_seek_keeps_only_the_load_that_it_lands_in() {
    for (position, outcomes, next) in
        [(62.0, [Outcome::Cancelled; 2], (2, 12)), (26.0, [Outcome::Cancelled, Outcome::Running], (2, 6))]
    {
        let mut stage = opened(4_000_000.0);
        stage.open();
        stage.run(0.1);
        stage.seek(position);
        assert_eq!([4, 5].map(|index| stage.load(2, index).outcome), outcomes);
        assert_eq!(stage.loaded()[2], next);
        stage.run(3.0);
        assert!(stage.made().contains(&(2, (position / 5.0) as usize)));
    }
}

#[test]
fn a_second_load_that_fails_leaves_the_first_alone() {
    let mut stage = opened(4_000_000.0);
    stage.fails = fail(1, 2, stage.bytes(2, 5));
    stage.open();
    stage.run(0.5);
    assert_eq!([4, 5].map(|index| stage.load(2, index).outcome), [Outcome::Running, Outcome::Failed]);
    stage.run(5.0);
    assert_eq!([4, 5].map(|index| stage.load(2, index).outcome), [Outcome::Loaded; 2]);
}

#[test]
fn a_first_load_that_fails_comes_before_what_follows() {
    let mut stage = opened(1_500_000.0);
    stage.fails = fail(1, 2, stage.bytes(2, 4));
    stage.open();
    stage.run(3.0);
    assert_eq!(stage.loaded()[..3], [(2, 4), (2, 5), (2, 4)]);
}

/// The next load begins while the part is made. After the failure nothing else does until the part is made again, out of
/// the bytes that are on disk.
#[test]
fn a_part_that_fails_comes_before_what_follows() {
    let mut stage = opened(1_500_000.0);
    stage.open();
    stage.unmade = 1;
    while stage.made().iter().filter(|part| **part == (2, 4)).count() < 2 {
        stage.run(0.1);
        assert!(stage.now < 10.0);
    }
    assert!(stage.has_logged("append failed level=720 index=4"));
    assert_eq!(stage.loaded()[..3], [(2, 4), (2, 5), (2, 6)]);
    assert!(stage.loads[3..].iter().all(|load| load.start > stage.now - 0.1));
    assert_eq!(stage.shown(), [0.0..30.0]);
}

/// The load after it is far from done and goes.
#[test]
fn a_seek_back_loads_at_the_playhead_and_not_after_the_load_that_it_keeps() {
    let mut stage = Stage::after(4_000_000.0);
    stage.set_speed(4_000_000.0);
    stage.store_segment(2, 8);
    stage.store_segment(2, 9);
    stage.pick(2);
    stage.seek(40.0);
    stage.open();
    assert_eq!(stage.loaded(), [(2, 10), (2, 11)]);
    stage.run(1.5);
    stage.seek(20.0);
    assert_eq!([10, 11].map(|index| stage.load(2, index).outcome), [Outcome::Running, Outcome::Cancelled]);
    assert_eq!(stage.loaded()[2], (2, 4));
}

/// Two segments behind the load are on disk. They play as they are.
#[test]
fn giving_up_a_load_fills_only_its_own_segment() {
    let mut stage = light();
    stage.measure(20_000_000.0);
    stage.slow_down(&[3]);
    stage.store(2, 5.0);
    stage.store_segment(3, 2);
    stage.store_segment(3, 3);
    stage.playhead(0.0, true);
    stage.open();
    assert_eq!(stage.loaded()[0], (3, 1));
    assert_eq!(stage.in_player(), [(2, 0), (3, 2), (3, 3)]);
    stage.play_to(6.0);
    assert!(stage.has_logged("abandon level=1080 index=1"));
    let given_up = stage.load(3, 1);
    let next = stage.loads.iter().find(|load| load.start >= given_up.end).unwrap();
    assert_eq!((next.level, next.index), (0, Some(1)));
    assert_eq!(stage.in_player()[..4], [(2, 0), (0, 1), (3, 2), (3, 3)]);
    assert!(stage.loaded().iter().all(|(_, index)| ![2, 3].contains(index)));
}

/// The same while the part behind the load is still being made.
#[test]
fn giving_up_a_load_keeps_the_part_that_is_being_made() {
    let mut stage = light();
    stage.measure(20_000_000.0);
    stage.slow_down(&[3]);
    stage.making = 3.0;
    stage.store(2, 5.0);
    stage.store_segment(3, 2);
    stage.store_segment(3, 3);
    stage.playhead(0.0, true);
    stage.open();
    stage.play_to(6.5);
    assert!(stage.has_logged("abandon level=1080 index=1"), "{:?}", stage.log);
    let given_up = stage.load(3, 1);
    let next = stage.loads.iter().find(|load| load.start >= given_up.end).unwrap();
    assert_eq!((next.level, next.index), (0, Some(1)));
    stage.play_to(12.0);
    assert!(stage.made().contains(&(3, 3)), "{:?}", stage.made());
    assert!(stage.loaded().iter().all(|(_, index)| ![2, 3].contains(index)));
}

/// The estimate stays between what 720p needs to stay and what it needs to come. Judged from the part on screen, which
/// is two segments behind, one dip of the network made the quality change with every segment.
#[test]
fn the_quality_does_not_alternate() {
    let levels = [(480, 530_000), (720, 870_000), (1080, 1_120_000)];
    let mut stage = Stage::of(&levels, 1, vec![vec![5.0; 36]; 3], Links::default());
    stage.measure(1_000_000.0);
    stage.speed = Box::new(|_, now| if (30.0..36.0).contains(&now) { 400_000.0 } else { 1_100_000.0 });
    (stage.latency, stage.making) = (0.3, 0.05);
    stage.store(1, 5.0);
    stage.playhead(0.0, true);
    stage.open();
    stage.play_to(90.0);
    let levels: Vec<_> =
        stage.loads.iter().filter(|load| load.outcome != Outcome::Cancelled).map(|load| load.level).collect();
    assert!(levels.contains(&0) && levels.contains(&1), "{levels:?}");
    assert!(levels.windows(3).all(|three| three[0] != three[2] || three[0] == three[1]), "{levels:?}");
}
