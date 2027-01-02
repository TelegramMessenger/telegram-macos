use crate::stage::{LEVELS, Outcome, Stage, fail};
use telegram_hls_playback::player::{Event, Links};

/// 20 s of 720p are on disk and the segment after them is on its way.
fn opened() -> Stage {
    let mut stage = Stage::new();
    stage.set_speed(4_000_000.0);
    stage.store(2, 20.0);
    stage.open();
    assert_eq!(stage.made(), [(2, 0), (2, 1), (2, 2), (2, 3)]);
    assert_eq!(stage.loaded(), [(2, 4)]);
    stage
}

fn opened_at(position: f64) -> Stage {
    let mut stage = Stage::new();
    stage.set_speed(4_000_000.0);
    stage.seek(position);
    stage.open();
    stage
}

#[test]
fn a_seek_to_what_is_there_keeps_the_load_and_the_parts() {
    let mut stage = opened();
    stage.run(0.1);
    stage.seek(7.0);
    assert_eq!(stage.loaded(), [(2, 4)]);
    assert_eq!(stage.in_player().len(), 4);
    stage.run(2.0);
    assert_eq!(stage.load(2, 4).outcome, Outcome::Loaded);
    assert_eq!(stage.made()[4], (2, 4));
}

#[test]
fn a_seek_to_what_is_missing_loads_there() {
    let mut stage = opened();
    stage.run(0.1);
    stage.seek(62.0);
    assert_eq!(stage.load(2, 4).outcome, Outcome::Cancelled);
    assert_eq!(stage.loaded(), [(2, 4), (2, 12)]);
    assert_eq!(stage.in_player().len(), 4);
    stage.run(2.0);
    assert_eq!(stage.made()[4..], [(2, 12)]);
}

/// 29,104 of 750,000 bytes are left after 1.5 s. They take less than 0.15 s at the 1.65 Mbit/s that are assumed.
#[test]
fn a_seek_back_keeps_a_load_that_is_nearly_done() {
    let mut stage = opened_at(32.0);
    stage.run(1.5);
    stage.seek(10.0);
    assert_eq!(stage.load(2, 6).outcome, Outcome::Running);
    stage.run(0.1);
    assert_eq!(stage.made(), [(2, 6)]);
    assert_eq!(stage.loaded()[1].1, 2);
}

/// After 1.25 s a fifth is left. That takes 0.78 s, but 0.1 s if somebody takes bytes for bits.
#[test]
fn a_seek_back_cancels_any_other_load() {
    for (time, bytes) in [(0.5, 212_992), (1.25, 589_824)] {
        let mut stage = opened_at(32.0);
        stage.run(time);
        assert_eq!(stage.load(2, 6).bytes, bytes);
        stage.seek(10.0);
        assert_eq!(stage.load(2, 6).outcome, Outcome::Cancelled);
        assert_eq!(stage.loaded(), [(2, 6), (2, 2)]);
    }
}

#[test]
fn a_seek_to_the_start_of_a_segment_loads_that_segment() {
    let mut stage = opened_at(0.0);
    stage.seek(30.0);
    assert_eq!(stage.load(2, 0).outcome, Outcome::Cancelled);
    assert_eq!(stage.loaded(), [(2, 0), (2, 6)]);
    stage.run(3.0);
    assert_eq!(stage.made()[0], (2, 6));
}

#[test]
fn a_seek_to_the_end_loads_nothing() {
    let mut stage = Stage::lasting(30.0);
    stage.open();
    stage.seek(30.0);
    stage.run(10.0);
    assert_eq!(stage.loaded(), [(2, 0)]);
    assert_eq!(stage.load(2, 0).outcome, Outcome::Cancelled);
    assert_eq!(stage.made(), []);
}

/// The player itself ends later than the last hole that counts as played.
#[test]
fn a_seek_to_just_before_the_end_loads_the_last_segment() {
    let mut stage = Stage::lasting(30.0);
    stage.open();
    stage.seek(29.85);
    stage.run(10.0);
    assert_eq!(stage.made(), [(2, 5)]);
}

#[test]
fn a_seek_before_the_first_part_chooses_the_start_again() {
    let mut stage = Stage::new();
    stage.store_segment(3, 6);
    stage.open();
    assert_eq!(stage.player.shown_level(), 2);
    stage.seek(32.0);
    assert_eq!(stage.load(2, 0).outcome, Outcome::Cancelled);
    assert_eq!(stage.player.shown_level(), 3);
    assert_eq!(stage.made(), [(3, 6)]);
    assert!(stage.has_logged("first segment level=1080 index=6 source=disk"));
}

#[test]
fn a_picked_level_replaces_what_is_ahead() {
    let mut stage = opened();
    stage.playhead(7.0, true);
    stage.pick(3);
    assert_eq!(stage.load(2, 4).outcome, Outcome::Cancelled);
    assert_eq!(stage.removed.iter().map(|key| key.index).collect::<Vec<_>>(), [1, 2, 3]);
    assert_eq!(stage.in_player(), [(2, 0)]);
    assert_eq!(stage.loaded(), [(2, 4), (3, 1)]);
}

#[test]
fn rewinding_after_a_quality_pick_plays_the_picked_level() {
    for manual in [false, true] {
        let mut stage = opened();
        stage.playhead(17.0, true);
        stage.pick(3);
        stage.store(3, 25.0);
        stage.look();
        assert_eq!(stage.player.shown_level(), 3);
        if !manual {
            stage.pick(None);
        }
        stage.seek(15.0);
        assert_eq!(stage.player.shown_level(), 3);
        let removed = stage.removed.len();
        stage.seek(2.0);
        assert_eq!(stage.player.shown_level(), if manual { 3 } else { 2 });
        assert_eq!(stage.removed.len() - removed, if manual { 3 } else { 0 });
        assert!(stage.in_player().contains(&(3, 3)));
        let made = stage.made();
        stage.seek(2.0);
        assert_eq!(stage.made(), made);
    }
}

#[test]
fn auto_replaces_nothing() {
    let mut stage = opened();
    stage.playhead(7.0, true);
    stage.pick(3);
    let (removed, loaded) = (stage.removed.len(), stage.loaded());
    stage.pick(None);
    assert_eq!((stage.removed.len(), stage.loaded()), (removed, loaded));
    assert_eq!(stage.load(3, 1).outcome, Outcome::Running);
}

#[test]
fn each_of_three_quick_picks_loads_once() {
    let mut stage = opened();
    for level in [3, 1, 0] {
        stage.pick(level);
    }
    assert_eq!(stage.loaded(), [(2, 4), (3, 0), (1, 0), (0, 0)]);
    assert_eq!(stage.with(Outcome::Cancelled).len(), 3);
    assert_eq!(stage.load(0, 0).outcome, Outcome::Running);
    stage.run(5.0);
    assert!(stage.made().contains(&(0, 0)));
    assert!(stage.loaded().len() > 4);
}

#[test]
fn levels_with_other_segments_join_without_a_gap() {
    let (long, short) = (vec![5.005; 20], vec![4.83333; 21]);
    let mut stage = Stage::of(&LEVELS, 1, vec![long.clone(), long, short.clone(), short], Links::default());
    stage.set_speed(20_000_000.0);
    stage.pick(3);
    stage.open();
    stage.run(1.0);
    assert!(stage.made().len() > 1 && stage.made().iter().all(|(level, _)| *level == 3));
    stage.pick(1);
    stage.play_to(20.0);
    stage.run(2.0);
    assert!(stage.made().iter().any(|(level, _)| *level == 1));
    assert_eq!(stage.shown().len(), 1);
    let mut made = stage.made();
    made.sort_unstable();
    made.dedup();
    assert_eq!(made.len(), stage.made().len());
}

/// The fourth failure comes at 7.2 s and waits 8 s.
#[test]
fn a_pick_does_not_wait_for_a_retry() {
    let mut stage = Stage::new();
    stage.store(2, 20.0);
    stage.fails = fail(4, 2, stage.bytes(2, 4));
    stage.open();
    stage.run(7.3);
    assert_eq!(stage.with(Outcome::Failed).len(), 4);
    stage.playhead(7.3, true);
    stage.pick(3);
    assert!((stage.load(3, 1).start - 7.3).abs() < 1e-6);
}

#[test]
fn a_level_picked_again_keeps_its_load() {
    let mut stage = opened();
    stage.playhead(7.0, true);
    stage.pick(3);
    let loaded = stage.loaded();
    stage.pick(None);
    stage.pick(3);
    assert_eq!(stage.loaded(), loaded);
    assert_eq!(stage.load(3, 1).outcome, Outcome::Running);
    stage.run(3.0);
    assert!(stage.made().contains(&(3, 1)));
}

#[test]
fn a_picked_level_that_can_never_play_gives_way_to_the_nearest_one() {
    let mut stage = Stage::of(&LEVELS, 3, vec![vec![5.0; 24]; 4], Links::default());
    stage.pick(3);
    stage.playlists[3].1 = "no playlist".into();
    stage.open();
    stage.run(4.0);
    assert_eq!(stage.made()[0], (2, 0));
    assert!(stage.loads.iter().all(|load| load.level == 2));

    let mut stage = Stage::new();
    stage.playlists[3].1 = "no playlist".into();
    stage.open();
    stage.run(1.0);
    assert_eq!(stage.player.offered_levels(), [0, 1, 2]);
    stage.pick(3);
    stage.run(3.0);
    assert!(stage.has_logged("manual level=1080 plays level=720"));
    assert!(stage.loads.iter().all(|load| load.level != 3));
    assert_eq!(stage.loaded().last().unwrap().0, 2);
    assert!(stage.loads.last().unwrap().start >= 1.0);
}

#[test]
fn a_picked_level_wins_over_an_opening_on_disk() {
    let mut stage = Stage::new();
    stage.store(0, 5.0);
    stage.pick(3);
    stage.open();
    assert_eq!((stage.loaded(), stage.made()), (vec![(3, 0)], vec![]));
}

#[test]
fn qualities_that_can_never_play_are_offered_if_there_is_no_other() {
    let mut stage = Stage::new();
    for (_, text) in &mut stage.playlists {
        *text = "no playlist".into();
    }
    stage.open();
    assert_eq!(stage.player.offered_levels(), [0, 1, 2, 3]);
}

#[test]
fn a_picked_level_that_can_never_play_waits_for_any_other() {
    let mut stage = Stage::of(&LEVELS, 0, vec![vec![5.0; 24]; 4], Links::default());
    stage.pick(0);
    stage.playlists[0].1 = "no playlist".into();
    stage.store(1, 120.0);
    stage.open_without(&[1, 2, 3]);
    stage.seek(32.0);
    stage.run(5.0);
    assert!(stage.loads.is_empty());
    stage.give_playlist(1);
    assert_eq!(stage.made()[0], (1, 6));
}

#[test]
fn a_picked_level_waits_for_its_own_playlist() {
    let mut stage = Stage::new();
    stage.pick(3);
    stage.open_without(&[3]);
    stage.run(5.0);
    assert!(stage.loads.is_empty());
    stage.give_playlist(3);
    assert_eq!(stage.loaded(), [(3, 0)]);
}

#[test]
fn a_part_of_the_old_level_leaves_as_soon_as_it_is_made() {
    let mut stage = Stage::new();
    stage.making = 0.5;
    stage.store(2, 20.0);
    stage.open();
    assert_eq!(stage.made(), [(2, 0)]);
    stage.pick(3);
    assert_eq!(stage.loaded(), [(3, 0)]);
    stage.run(0.6);
    assert_eq!(stage.removed.iter().map(|key| (key.level, key.index)).collect::<Vec<_>>(), [(2, 0)]);
    assert_eq!(stage.in_player(), []);
}

#[test]
fn a_level_that_does_not_exist_means_auto() {
    let mut stage = Stage::new();
    stage.pick(7);
    stage.open();
    assert_eq!(stage.loaded(), [(2, 0)]);
    assert!(!stage.has_logged("manual"));
}

#[test]
fn a_closed_player_does_nothing() {
    let mut stage = opened();
    stage.tell(Event::Close);
    stage.is_measuring = false;
    let (lines, timers) = (stage.log.len(), stage.timers);
    stage.run(10.0);
    stage.seek(60.0);
    assert_eq!((stage.log.len(), stage.timers), (lines, timers));
    assert_eq!(stage.loaded(), [(2, 4)]);
    assert_eq!(stage.made().len(), 4);
}
