use crate::stage::{INIT, LEVELS, Outcome, Stage, fail};
use telegram_hls_playback::player::{Event, Links};

fn close(value: f64, expected: f64) {
    assert!((value - expected).abs() < 1e-6, "{value} {expected}");
}

/// A failure comes 0.05 s after its load began.
#[test]
fn a_failed_load_is_tried_again_after_longer_and_longer_waits() {
    let mut stage = Stage::new();
    stage.fails = fail(5, 2, 0..i64::MAX);
    stage.open();
    stage.run(30.0);
    let starts: Vec<_> = stage.loads.iter().map(|load| load.start).collect();
    for (start, expected) in starts.iter().zip([0.0, 1.05, 3.10, 7.15, 15.20, 23.25]) {
        close(*start, expected);
    }
    assert!(stage.made().contains(&(2, 0)));
}

#[test]
fn a_retry_waits_for_the_network() {
    let mut stage = Stage::new();
    stage.fails = fail(1, 2, 0..i64::MAX);
    stage.open();
    stage.run(0.5);
    stage.tell(Event::Online(false));
    stage.run(4.5);
    assert_eq!(stage.loads.len(), 1);
    stage.tell(Event::Online(true));
    stage.run(0.6);
    close(stage.loads[1].start, 5.55);
}

#[test]
fn after_six_failures_a_level_on_disk_plays_instead() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    stage.store_segment(0, 1);
    stage.fails = fail(usize::MAX, 2, stage.bytes(2, 1).start..i64::MAX);
    stage.open();
    stage.run(40.0);
    assert!(stage.with(Outcome::Failed).len() >= 6);
    assert!(stage.has_logged("level 720 errored after 6 failures"));
    assert_eq!(stage.made()[..2], [(2, 0), (0, 1)]);
}

#[test]
fn a_header_that_fails_is_tried_again_like_a_segment() {
    let mut stage = Stage::new();
    stage.fails = fail(1, 2, INIT);
    stage.seek(32.0);
    stage.open();
    stage.run(5.0);
    assert_eq!(stage.headers(2).len(), 2);
    close(stage.headers(2)[1].start, 1.05);
    assert_eq!(stage.made()[0], (2, 6));
}

/// Five loads fail, one arrives and five more fail.
#[test]
fn a_load_that_arrives_forgets_the_failures_before_it() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    let mut load = 0;
    stage.fails = Box::new(move |_, _| {
        load += 1;
        load != 6 && load < 12
    });
    stage.open();
    stage.run(80.0);
    assert_eq!(stage.with(Outcome::Failed).len(), 10);
    assert!(!stage.has_logged("errored"));
    assert!(stage.shown()[0].end > 50.0);
}

/// Nothing fails for good: the level comes back after 30 s, and after 60 s when it fails again.
#[test]
fn a_level_that_failed_often_comes_back_later_each_time() {
    let mut stage = Stage::lasting(400.0);
    stage.set_speed(2_000_000.0);
    stage.fails = fail(usize::MAX, 2, stage.bytes(2, 1).start..i64::MAX);
    stage.open();
    stage.play_to(200.0);
    let (errored, back) = (stage.logged_at("level 720 errored"), stage.logged_at("level 720 tried again"));
    close(back[0], errored[0] + 30.0);
    assert!(back[0] < errored[1]);
    let between = |time: &f64| (back[0]..errored[1]).contains(time);
    assert!(!stage.logged_at("failure level=720").iter().any(between), "the first failure is enough");
    close(back[1], errored[1] + 60.0);
}

#[test]
fn a_level_comes_back_only_while_the_network_is_there() {
    let mut stage = Stage::lasting(400.0);
    stage.set_speed(2_000_000.0);
    stage.fails = fail(usize::MAX, 2, stage.bytes(2, 1).start..i64::MAX);
    stage.open();
    stage.play_to(30.0);
    assert_eq!(stage.logged_at("level 720 errored").len(), 1);
    stage.tell(Event::Online(false));
    stage.run(100.0);
    stage.tell(Event::Online(true));
    stage.play_to(100.0);
    close(stage.logged_at("level 720 tried again")[0], stage.logged_at("level 720 errored")[0] + 130.0);
}

#[test]
fn a_level_that_failed_often_is_avoided_on_disk_too() {
    let mut stage = Stage::new();
    stage.store(2, 20.0);
    stage.unmade = 6;
    stage.open();
    stage.run(30.0);
    assert_eq!(stage.made()[..6], [(2, 0); 6]);
    assert!(stage.has_logged("errored"));
    assert!(stage.made().len() > 6 && stage.made()[6..].iter().all(|(level, _)| *level != 2));
    assert_eq!(stage.in_player()[0], (1, 0));
}

#[test]
fn a_load_that_receives_nothing_is_never_asked_for_again() {
    let mut stage = Stage::new();
    let data = stage.bytes(2, 6);
    stage.disk[2].push(data);
    stage.is_silent = Box::new(|_, _| true);
    stage.seek(32.0);
    stage.open();
    stage.run(600.0);
    assert_eq!(stage.loads.len(), 1);
    assert_eq!(stage.headers(2)[0].outcome, Outcome::Running);

    let mut stage = Stage::new();
    stage.set_speed(20_000_000.0);
    stage.is_silent = Box::new(|level, _| level == 3);
    stage.open();
    stage.run(600.0);
    assert_eq!(stage.loaded(), [(2, 0), (3, 1)]);
    assert_eq!(stage.load(3, 1).outcome, Outcome::Running);
}

/// The seek leaves the header on its way, and the new load brings the header itself.
#[test]
fn a_header_that_fails_leaves_a_load_that_brings_its_own() {
    let mut stage = Stage::new();
    stage.fails = fail(1, 2, INIT);
    stage.seek(32.0);
    stage.open();
    stage.seek(0.0);
    assert_eq!(stage.load(2, 0).range.start, 0);
    stage.run(3.0);
    assert!(stage.has_logged("init load failed level=720"));
    assert_eq!(stage.loaded().iter().filter(|load| **load == (2, 0)).count(), 1);
    assert_eq!(stage.made()[0], (2, 0));
    assert!(!stage.has_logged("failure "));
}

#[test]
fn a_part_without_times_is_made_again() {
    let mut stage = Stage::new();
    stage.shortfall = f64::NAN;
    stage.store(2, 5.0);
    stage.open();
    stage.run(0.5);
    assert_eq!(stage.made(), [(2, 0)]);
    assert_eq!(stage.removed.len(), 1);
    stage.shortfall = 0.0;
    stage.run(1.0);
    assert_eq!(stage.made()[..2], [(2, 0); 2]);
    assert_eq!(stage.in_player()[0], (2, 0));
}

/// The first segment takes 20 s and nothing says so before its end.
#[test]
fn a_slow_first_load_gets_its_time() {
    let mut stage = Stage::new();
    stage.set_speed(300_000.0);
    stage.part = i64::MAX;
    stage.playhead(0.0, true);
    stage.open();
    stage.run(25.0);
    assert_eq!(stage.load(2, 0).outcome, Outcome::Loaded);
    assert_eq!(stage.loaded().iter().filter(|(_, index)| *index == 0).count(), 1);
    assert!(!stage.has_logged("abandon"));
}

/// The first segment came fast and the next one of the best level comes slowly.
fn climbed(slow: &'static [usize]) -> Stage {
    let mut stage = Stage::new();
    stage.slow_down(slow);
    stage.open();
    stage.run(0.4);
    assert_eq!(stage.made(), [(2, 0)]);
    assert_eq!(stage.loaded(), [(2, 0), (3, 1)]);
    stage
}

#[test]
fn a_slow_load_gives_way_to_a_lower_level_on_disk() {
    let mut stage = climbed(&[3]);
    stage.store_segment(1, 1);
    stage.look();
    stage.play_to(3.5);
    assert_eq!(stage.load(3, 1).outcome, Outcome::Cancelled);
    assert!(stage.has_logged("to level=480 fromDisk=true"));
    assert_eq!(stage.made()[1], (1, 1));
}

/// The next video does not begin with the estimate that was wrong.
#[test]
fn a_slow_load_gives_way_to_a_level_that_arrives_in_time() {
    let mut stage = climbed(&[0, 3]);
    stage.play_to(3.5);
    assert_eq!(stage.load(3, 1).outcome, Outcome::Cancelled);
    assert_eq!(stage.loaded()[2], (0, 1));
    assert_eq!(stage.estimate(), Some(290_000.0));
}

#[test]
fn a_load_of_a_picked_level_is_given_up_only_back_in_auto() {
    let mut stage = climbed(&[3]);
    stage.run(0.6);
    stage.pick(3);
    stage.play_to(3.5);
    assert!(!stage.has_logged("abandon"));
    stage.pick(None);
    stage.play_to(4.0);
    assert!(stage.has_logged("abandon level=1080"));
}

/// The pick keeps the load, because it has the right quality already.
#[test]
fn a_load_that_was_watched_before_the_pick_is_not_given_up() {
    let mut stage = Stage::after(20_000_000.0);
    stage.slow_down(&[3]);
    stage.store(3, 5.0);
    stage.playhead(0.0, true);
    stage.open();
    stage.play_to(1.0);
    stage.pick(3);
    assert_eq!(stage.loaded(), [(3, 1)]);
    stage.play_to(5.0);
    assert!(!stage.has_logged("abandon"));
    assert_eq!(stage.load(3, 1).outcome, Outcome::Running);
}

#[test]
fn the_level_after_a_given_up_load_is_not_one_that_failed_often() {
    let mut stage = Stage::new();
    stage.slow_down(&[3]);
    stage.fails = fail(6, 0, 0..i64::MAX);
    stage.pick(0);
    stage.open();
    stage.run(40.0);
    assert!(stage.has_logged("level 360 errored"));
    assert_eq!(stage.made()[0], (0, 0));
    stage.pick(None);
    stage.seek(90.0);
    stage.playhead(90.0, true);
    while !stage.made().contains(&(2, 18)) && stage.loaded().last().unwrap().0 != 3 {
        stage.run(0.1);
    }
    stage.slow_down(&[0, 3]);
    stage.play_to(94.0);
    assert!(stage.has_logged("abandon level=1080"), "{:?}", stage.log);
    assert!(!stage.has_logged("to level=360"));
    assert_ne!(stage.loaded().last().unwrap().0, 0);
}

/// Segment 1 of the best level begins at 3 s, but 5 s are there already. 480p has only 2–4 s on disk.
#[test]
fn a_lower_level_has_to_be_on_disk_where_the_loading_goes_on() {
    let durations = vec![vec![5.0; 12], vec![2.0; 30], vec![5.0; 12], vec![3.0; 20]];
    let mut stage = Stage::of(&LEVELS, 2, durations, Links::default());
    stage.slow_down(&[3]);
    stage.store_segment(1, 1);
    stage.open();
    stage.run(0.4);
    assert_eq!(stage.loaded()[1], (3, 1));
    stage.play_to(3.5);
    let (_, line) = stage.log.iter().find(|(_, line)| line.starts_with("abandon level=1080")).unwrap();
    assert!(line.contains("fromDisk=false"), "{line}");
}

#[test]
fn a_level_without_a_playlist_gives_way_to_the_nearest_one() {
    let mut stage = Stage::new();
    stage.slow_down(&[1, 3]);
    stage.open_without(&[0]);
    stage.run(0.4);
    assert_eq!(stage.loaded()[1], (3, 1));
    stage.play_to(3.5);
    assert!(stage.has_logged("to level=480"));
    assert_eq!(stage.loaded()[2], (1, 1));
    assert!(stage.loads.iter().all(|load| load.level != 0));
}

/// What follows was measured by nothing but the load that was given up.
#[test]
fn the_choice_after_a_given_up_load_uses_the_new_estimate() {
    let mut stage = Stage::after(5_000_000.0);
    stage.slow_down(&[3]);
    stage.store(2, 5.0);
    stage.store_segment(1, 1);
    stage.open();
    assert_eq!(stage.loaded(), [(3, 1)]);
    stage.play_to(3.5);
    assert!(stage.has_logged("abandon level=1080"));
    assert!(stage.made().contains(&(1, 1)));
    let (level, index) = stage.loaded()[1];
    assert!(level <= 1 && index == 2, "{level} {index}");
}

/// Otherwise the next part would be made without a header.
#[test]
fn a_part_that_fails_looks_for_its_header_again() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    stage.open();
    stage.run(3.5);
    assert_eq!(stage.made(), [(2, 0)]);
    stage.unmade = 1;
    stage.run(3.0);
    assert!(stage.has_logged("append failed level=720 index=1"));
    stage.forget(2, &INIT);
    stage.run(6.0);
    assert_eq!(stage.headers(2).len(), 1);
    assert!(stage.made()[2..].contains(&(2, 1)));
}

#[test]
fn a_load_is_checked_only_while_it_matters() {
    let opened = |is_playing| {
        let mut stage = Stage::after(5_000_000.0);
        stage.is_silent = Box::new(|_, _| true);
        stage.store(2, 5.0);
        stage.playhead(0.0, is_playing);
        stage.open();
        assert_eq!(stage.loaded(), [(3, 1)]);
        stage.run(2.0);
        stage
    };
    assert_eq!(opened(false).timers, 0);
    assert_eq!(opened(true).timers, 1, "half of a segment has to pass before the first check");
}

/// Segment 1 waits for the header that segment 0 brings. With both cancelled nobody needs the header.
#[test]
fn cancelled_loads_do_not_leave_a_header_behind() {
    let mut stage = Stage::after(10_000_000.0);
    stage.is_silent = Box::new(|level, range| level == 2 && range.start == 0);
    stage.pick(2);
    stage.open();
    stage.seek(0.0);
    assert_eq!(stage.loaded(), [(2, 0)]);

    let mut stage = Stage::after(10_000_000.0);
    stage.is_silent = Box::new(|level, range| level == 2 && range.start == 0);
    stage.store_segment(1, 4);
    stage.pick(1);
    stage.seek(20.0);
    stage.open();
    assert_eq!(stage.made(), [(1, 4)]);
    stage.seek(0.0);
    stage.pick(2);
    stage.run(2.0);
    assert_eq!([0, 1].map(|index| stage.load(2, index).outcome), [Outcome::Running, Outcome::Loaded]);
    stage.pick(3);
    assert!(stage.headers(2).is_empty());
}

#[test]
fn a_seek_does_not_wait_for_a_retry() {
    let mut stage = Stage::new();
    stage.store(2, 5.0);
    stage.store_segment(2, 6);
    stage.fails = fail(4, 2, stage.bytes(2, 1));
    stage.open();
    stage.run(8.0);
    assert_eq!(stage.with(Outcome::Failed).len(), 4);
    stage.seek(30.0);
    assert!(stage.made().contains(&(2, 6)));
}

/// The app turns an error of a part into an end of the fetch, so the end counts as a failure if no bytes follow.
#[test]
fn a_fetch_that_ends_without_its_bytes_failed() {
    let opened = || {
        let mut stage = Stage::new();
        stage.is_silent = Box::new(|_, _| true);
        stage.open();
        let id = stage.loads[0].id;
        stage.tell(Event::Fetched { id });
        stage.run(0.9);
        assert!(!stage.has_logged("failure"));
        stage
    };
    let mut stage = opened();
    stage.run(0.2);
    close(stage.logged_at("failure level=720 index=0 count=1 retry in 1.0 s")[0], 1.0);

    let mut stage = opened();
    stage.is_measuring = false;
    stage.store(2, 5.0);
    stage.look();
    stage.run(0.2);
    assert!(!stage.has_logged("failure"));
    assert_eq!(stage.made(), [(2, 0)]);
}
