use crate::stage::{self, INIT, LEVELS, Outcome, Stage};
use telegram_hls_playback::{
    Level,
    player::{Event, Links, Order, Player, Quality},
};

#[test]
fn a_cold_start_loads_the_header_and_the_first_segment_at_once() {
    let mut stage = Stage::new();
    stage.open();
    assert_eq!(stage.loads.len(), 1);
    assert_eq!(stage.load(2, 0).range, 0..stage.bytes(2, 0).end);
    stage.run(5.0);
    assert_eq!(stage.made()[0], (2, 0));
    assert!(stage.headers(2).is_empty());
    assert!(stage.has_logged("first segment level=720 index=0 source=network"));
}

#[test]
fn the_start_waits_for_every_playlist() {
    let mut stage = Stage::new();
    stage.store(3, 120.0);
    stage.look();
    for level in [2, 0, 1] {
        stage.give_playlist(level);
        assert!(stage.loads.is_empty() && !stage.has_logged("start level"));
    }
    stage.give_playlist(3);
    assert!(stage.has_logged("start level=1080 reason=cached opening"));
    assert!(stage.has_logged("first segment level=1080 index=0 source=disk"));
    assert!(stage.loads.is_empty());
}

#[test]
fn the_start_does_not_wait_for_a_playlist_that_is_not_on_disk() {
    let mut stage = Stage::new();
    stage.open_without(&[3]);
    assert_eq!(stage.loaded(), [(2, 0)]);
    assert_eq!(stage.asked.iter().map(|(_, level)| *level).collect::<Vec<_>>(), [3]);
    stage.give_playlist(3);
    stage.run(3.0);
    assert!(stage.made().iter().any(|(level, _)| *level == 3));
}

/// A fetch can hang, so the wait ends after 5 s.
#[test]
fn the_start_waits_only_so_long_for_the_playlist_of_its_level() {
    let mut stage = Stage::new();
    stage.open_without(&[2]);
    stage.run(4.9);
    assert!(stage.loads.is_empty());
    stage.run(0.2);
    assert_eq!(stage.loaded(), [(1, 0)]);
    assert!(stage.has_logged("start without the preload playlist level=720"));

    let mut stage = Stage::new();
    stage.open_without(&[2]);
    stage.run(3.0);
    stage.give_playlist(2);
    assert_eq!(stage.loaded(), [(2, 0)]);
    stage.run(5.0);
    assert!(!stage.has_logged("without the preload playlist"));

    let mut stage = Stage::new();
    stage.open_without(&[2]);
    stage.run(2.0);
    stage.tell(Event::Online(false));
    stage.run(30.0);
    stage.tell(Event::Online(true));
    stage.run(2.9);
    assert!(stage.loads.is_empty());
    stage.run(0.2);
    assert_eq!(stage.loaded(), [(1, 0)]);
}

#[test]
fn a_level_whose_playlist_is_wrong_never_plays() {
    let (fine, other) = (Stage::new().playlists[2].1.clone(), Stage::new().playlists[1].1.clone());
    for (text, line) in [
        ("no playlist".into(), "playlist rejected level=720"),
        (fine.replace("mtproto:2", "mtproto:22"), "playlist names another file level=720 uri=mtproto:22"),
        (other, "playlist names another file level=720 uri=mtproto:1"),
    ] {
        let mut stage = Stage::new();
        stage.playlists[2].1 = text;
        stage.open();
        assert!(stage.has_logged(line), "{:?}", stage.log);
        assert_eq!(stage.loaded(), [(1, 0)]);
        stage.run(10.0);
        assert!(stage.made().len() > 2);
        assert!(stage.loads.iter().all(|load| load.level != 2));
    }
}

#[test]
fn a_playlist_that_goes_past_the_end_of_its_file_is_wrong() {
    let (playlist, text) = stage::playlist(1, 800_000, &[5.0; 3]);
    let end = playlist.segments[2].bytes.end;
    for (size, is_wrong) in [(end, false), (end - 1, true)] {
        let quality = Quality { level: Level { key: 720, height: 720, bandwidth: 800_000 }, file: 1, size };
        let mut player = Player::new(7, vec![quality], 720, Links::default(), 0.0);
        let orders = player.step(Event::Playlist { level: 0, text: Some(text.as_bytes()) }, 0.0);
        let is_told =
            |order: &Order| matches!(order, Order::Log { text, .. } if text.contains("exceed the file level=720"));
        assert_eq!(orders.iter().any(is_told), is_wrong, "{orders:?}");
    }
}

/// The rest of the segment is there and the next one takes 4.1 s at 1.5 Mbit/s. The player needs 1 s ahead.
#[test]
fn a_start_in_the_middle_of_a_segment_waits_until_it_can_go_on() {
    let opened = |position: f64, speed: Option<f64>, stored: &[usize]| {
        let mut stage = speed.map_or_else(Stage::new, Stage::after);
        stage.set_speed(1_500_000.0);
        stage.pick(2);
        stage.seek(position);
        for segment in stored {
            stage.store_segment(2, *segment);
        }
        stage.open();
        assert_eq!(stage.in_player()[0], (2, 2));
        stage
    };
    let mut stage = opened(13.0, Some(1_500_000.0), &[2]);
    assert!((stage.not_before.unwrap() - 3.1).abs() < 1e-9, "{:?}", stage.not_before);
    stage.run(5.0);
    assert_eq!(stage.not_before, None);
    for (position, speed, stored) in [
        (10.4, Some(1_500_000.0), &[2][..]),
        (13.0, Some(50_000_000.0), &[2]),
        (13.0, Some(1_500_000.0), &[2, 3]),
        (13.0, None, &[2]),
    ] {
        assert_eq!(opened(position, speed, stored).not_before, None, "{position} {speed:?} {stored:?}");
    }
}

/// The retries wait 2, 4, 6 … 30 s.
#[test]
fn a_playlist_that_fails_is_fetched_again() {
    let mut stage = Stage::new();
    stage.open_without(&[3]);
    for failure in 1..=17 {
        assert_eq!(stage.asked.len(), failure);
        stage.tell(Event::FetchFailed { id: stage.asked[failure - 1].0 });
        let wait = (2.0 * failure as f64).min(30.0);
        stage.run(wait - 0.01);
        assert_eq!(stage.asked.len(), failure, "{wait}");
        stage.run(0.02);
    }
    stage.give_playlist(3);
    stage.run(60.0);
    assert_eq!(stage.asked.len(), 18);
}

#[test]
fn what_is_on_disk_plays_without_a_measure() {
    let mut stage = Stage::new();
    stage.store(2, 10.0);
    stage.open();
    assert_eq!(stage.made(), [(2, 0), (2, 1)]);
    assert!(stage.has_logged("first segment level=720 index=0 source=disk"));
    assert_eq!(stage.loaded(), [(2, 2)]);
    assert_eq!(stage.estimate(), None);
}

#[test]
fn the_first_load_after_a_better_opening_has_the_quality_that_the_chat_loads_ahead() {
    let mut stage = Stage::new();
    stage.store(3, 10.0);
    stage.open();
    assert_eq!(stage.player.shown_level(), 3);
    assert_eq!(stage.made(), [(3, 0), (3, 1)]);
    assert_eq!(stage.loaded(), [(2, 2)]);
    assert_eq!(stage.estimate(), None);
}

/// Half watched on a good network yesterday, opened again on a bad one.
#[test]
fn a_bad_network_lowers_the_quality_after_what_is_on_disk() {
    let mut stage = Stage::new();
    stage.set_speed(300_000.0);
    stage.store(3, 30.0);
    stage.open();
    assert_eq!(stage.made(), [0, 1, 2, 3, 4, 5].map(|index| (3, index)));
    stage.play_to(25.0);
    assert_eq!(stage.loaded()[..2], [(2, 6), (0, 7)]);
}

#[test]
fn a_video_on_disk_needs_no_network() {
    let mut stage = Stage::lasting(90.0);
    stage.store(3, 90.0);
    stage.open();
    stage.play_to(89.0);
    assert!(stage.loads.is_empty());
    assert_eq!(stage.made().len(), 18);
    assert!(stage.made().iter().all(|(level, _)| *level == 3));
}

#[test]
fn a_fast_network_raises_the_quality_after_the_first_segment() {
    let mut stage = Stage::new();
    stage.set_speed(20_000_000.0);
    stage.open();
    stage.run(2.0);
    assert_eq!(stage.loaded()[..2], [(2, 0), (3, 1)]);
}

#[test]
fn a_minute_ahead_is_enough() {
    let mut stage = Stage::lasting(300.0);
    stage.set_speed(50_000_000.0);
    stage.open();
    stage.run(30.0);
    assert_eq!(stage.made().len(), 12);
    assert_eq!(stage.shown(), [0.0..60.0]);
    stage.play_to(5.0);
    stage.run(2.0);
    assert_eq!(stage.made().len(), 13);
}

/// Each hole is too wide to play through, and the minute counts what is there on both sides.
#[test]
fn holes_do_not_hide_what_is_ahead() {
    let mut stage = Stage::lasting(300.0);
    stage.set_speed(50_000_000.0);
    stage.shortfall = 0.3;
    stage.open();
    stage.run(60.0);
    assert!(stage.made().len() <= 15);
    assert!(stage.parts.iter().all(|part| part.start <= 65.0));
}

#[test]
fn nothing_loads_after_the_end() {
    let mut stage = Stage::lasting(12.0);
    stage.open();
    stage.run(30.0);
    assert_eq!(stage.made().len(), 3);
    stage.play_to(11.9);
    stage.run(30.0);
    assert_eq!(stage.loaded().len(), 3);
}

/// The last segments of the two levels do not end at the same time.
#[test]
fn a_change_of_the_level_at_the_end_loads_nothing_again() {
    let mut durations = vec![vec![5.0, 5.0, 2.0]; 4];
    durations[2][2] = 2.3;
    let mut stage = Stage::of(&LEVELS, 2, durations, Links::default());
    stage.pick(2);
    stage.open();
    stage.run(5.0);
    assert_eq!(stage.made(), [(2, 0), (2, 1), (2, 2)]);
    stage.pick(None);
    stage.run(5.0);
    assert_eq!(stage.loads.len(), 3);
}

#[test]
fn a_level_without_a_playlist_never_loads() {
    let mut stage = Stage::lasting(300.0);
    stage.open_without(&[3]);
    stage.play_to(120.0);
    assert!(stage.loads.iter().all(|load| load.level == 2));
}

/// Half a minute behind the segment on screen stays.
#[test]
fn what_was_played_long_ago_leaves() {
    let mut stage = Stage::lasting(300.0);
    stage.set_speed(50_000_000.0);
    stage.open();
    stage.play_to(100.5);
    assert_eq!(stage.removed.iter().map(|key| key.index).collect::<Vec<_>>(), (0..14).collect::<Vec<_>>());
    assert_eq!(stage.parts[0].start, 70.0);
}

#[test]
fn a_start_in_the_middle_loads_the_header_alone() {
    let mut stage = Stage::new();
    stage.seek(32.0);
    stage.open();
    assert_eq!(stage.load(2, 6).range, stage.bytes(2, 6));
    assert_eq!(stage.headers(2)[0].range, INIT);
    stage.run(5.0);
    assert_eq!(stage.made()[0], (2, 6));
}

#[test]
fn a_segment_on_disk_needs_only_its_header() {
    let mut stage = Stage::new();
    let data = stage.bytes(2, 6);
    stage.disk[2].push(data);
    stage.seek(32.0);
    stage.open();
    assert_eq!(stage.loads[0].range, INIT);
    stage.run(2.0);
    assert_eq!(stage.made()[0], (2, 6));
    assert!(stage.has_logged("first segment level=720 index=6 source=disk"));
}

/// What the app says about the disk may be older than the load that just ended.
#[test]
fn a_header_that_arrived_is_not_loaded_again() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    stage.seek(32.0);
    stage.open();
    stage.run(3.5);
    assert_eq!(stage.made(), [(2, 6)]);
    let late = stage.bytes(2, 6);
    stage.tell(Event::OnDisk { level: 2, ranges: &[late] });
    stage.tell(Event::Playhead { position: 32.0, is_playing: true, rate: 1.0 });
    assert_eq!(stage.headers(2).len(), 1);
}

/// The parts end a little earlier than the playlist says, or are made a little later.
#[test]
fn each_segment_loads_once() {
    for (shortfall, making) in [(0.004, 0.0), (0.0, 0.02)] {
        let mut stage = Stage::new();
        (stage.shortfall, stage.making) = (shortfall, making);
        stage.set_speed(20_000_000.0);
        stage.open();
        stage.run(3.0);
        let segments: Vec<_> = stage.made().iter().map(|(_, index)| *index).collect();
        assert!(segments.len() > 2);
        assert_eq!(segments, (0..segments.len()).collect::<Vec<_>>());
    }
}

/// The first load is never given up: nothing plays yet.
#[test]
fn a_cold_start_on_a_slow_network_loads_the_first_segment_once() {
    let mut stage = Stage::new();
    stage.set_speed(1_000_000.0);
    stage.playhead(0.0, true);
    stage.open();
    stage.run(30.0);
    assert_eq!(stage.loaded().iter().filter(|(_, index)| *index == 0).count(), 1);
    assert_eq!(stage.made()[0], (2, 0));
    assert!(!stage.has_logged("abandon"));
}

#[test]
fn the_player_knows_how_long_the_video_is() {
    let mut stage = Stage::lasting(42.0);
    stage.store(2, 5.0);
    stage.open();
    assert_eq!(stage.duration, Some(42.0));
}

/// 750,000 bytes and the header take 0.65 s, and the part takes 0.1 s.
#[test]
fn the_log_tells_what_the_start_waited_for() {
    let mut stage = Stage::new();
    stage.making = 0.1;
    stage.pick(3);
    stage.run(0.25);
    stage.tell(Event::Play);
    stage.open();
    stage.run(1.0);
    stage.tell(Event::FirstFrame);
    stage.tell(Event::FirstFrame);
    let lines: Vec<_> = stage.log.iter().filter(|(_, line)| line.starts_with("HLSStart")).collect();
    assert_eq!(
        lines.iter().map(|(_, line)| line.as_str()).collect::<Vec<_>>(),
        [
            "HLSStart file=7 engine=native initToPlayMs=250 playToFirstFrameMs=1000 initToFirstFrameMs=1250 startQuality=1080 \
          firstSegment=network startedMs=250 firstLoadMs=250 firstLoadDoneMs=1125 firstAppendMs=1125 firstAppendDoneMs=1225"
        ]
    );
}

#[test]
fn the_log_tells_what_a_video_cost() {
    let mut stage = Stage::new();
    stage.store(2, 10.0);
    stage.tell(Event::Play);
    stage.tell(Event::Network { name: "wifi", speed: None });
    stage.open();
    stage.tell(Event::Status { is_buffering: false, is_play_requested: true });
    stage.play_to(4.0);
    stage.tell(Event::Close);
    let of = |outcome| stage.with(outcome).iter().map(|load| load.bytes).sum::<i64>();
    let text = format!(
        "HLSSession file=7 network=wifi stalls=0 stallMs=0 seekWaits=0 seekWaitMs=0 playedMs=4000 levels=720:4.0 switches=0 \
         networkBytes={} diskBytes=1500000 abandons=0 estimate=",
        of(Outcome::Loaded)
    );
    assert!(of(Outcome::Loaded) > 0 && stage.has_logged(&text), "{text} {:?}", stage.log.last());
}

/// Below 10 s ahead the video goes before the other downloads, until 20 s are there.
#[test]
fn a_video_that_runs_dry_goes_first() {
    let mut stage = Stage::new();
    stage.set_speed(1000.0);
    stage.store(2, 20.0);
    assert!(!stage.is_in_hurry);
    stage.tell(Event::Play);
    assert!(stage.is_in_hurry);
    stage.open();
    assert!(!stage.is_in_hurry);
    for (position, is_in_hurry) in [(9.9, false), (10.1, true), (5.0, true), (0.0, false), (10.1, true)] {
        stage.playhead(position, true);
        assert_eq!(stage.is_in_hurry, is_in_hurry, "{position}");
    }
    stage.tell(Event::Pause);
    assert!(!stage.is_in_hurry);
}
