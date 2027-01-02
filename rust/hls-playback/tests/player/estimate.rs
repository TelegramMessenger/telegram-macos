use crate::stage::{Outcome, Stage};
use telegram_hls_playback::player::{Event, Links};

#[test]
fn players_share_one_estimate() {
    let links = Links::default();
    let mut first = Stage::sharing(&links);
    first.set_speed(20_000_000.0);
    first.open();
    first.run(5.0);

    let mut second = Stage::sharing(&links);
    second.store(2, 5.0);
    second.open();
    assert_eq!(second.made(), [(2, 0)]);
    assert_eq!(second.loaded()[0], (3, 1));
}

#[test]
fn each_network_has_its_own_estimate() {
    let mut stage = Stage::new();
    stage.tell(Event::Network { name: "wifi", speed: None });
    stage.open();
    stage.play_to(5.0);
    assert!(stage.estimate_on("wifi").is_some());
    assert_eq!(stage.loaded().last().unwrap().0, 3);

    stage.is_measuring = false;
    stage.tell(Event::Network { name: "cellular-lte", speed: None });
    let before = stage.loaded().len();
    while stage.loaded().len() == before {
        stage.run(0.1);
    }
    assert_eq!(stage.estimate_on("cellular-lte"), None);
    assert_eq!(stage.loaded()[before].0, 2);
}

#[test]
fn a_load_over_two_networks_measures_neither() {
    let mut stage = Stage::new();
    stage.set_speed(1_000_000.0);
    stage.is_measuring = false;
    stage.tell(Event::Network { name: "wifi", speed: None });
    stage.open();
    stage.run(0.5);
    stage.tell(Event::Network { name: "cellular-lte", speed: None });
    stage.run(10.0);
    assert_eq!(stage.load(2, 0).outcome, Outcome::Loaded);
    assert_eq!([stage.estimate_on("wifi"), stage.estimate_on("cellular-lte")], [None; 2]);
}

/// Otherwise the first load of the next player would be charged with the time since the old one began.
#[test]
fn a_player_that_goes_leaves_the_link() {
    for is_closed in [true, false] {
        let links = Links::default();
        let mut gone = Stage::sharing(&links);
        gone.set_speed(1_000_000.0);
        gone.open();
        gone.run(0.5);
        if is_closed {
            gone.tell(Event::Close);
        }
        drop(gone);

        let mut next = Stage::sharing(&links);
        drop(links);
        next.run(2.0);
        next.open();
        next.run(5.0);
        assert_eq!(next.load(2, 0).outcome, Outcome::Loaded);
    }
}

#[test]
fn loads_of_two_players_are_charged_once_for_the_same_time() {
    let links = Links::default();
    let mut stages = [Stage::sharing(&links), Stage::sharing(&links)];
    for step in 0..220 {
        for (place, stage) in stages.iter_mut().enumerate() {
            stage.set_speed(2_000_000.0);
            if step == 20 * place {
                stage.open();
            }
            stage.run(0.05);
        }
    }
    let first = stages.each_ref().map(|stage| {
        let line = &stage.log.iter().find(|(_, line)| line.starts_with("sample ")).unwrap().1;
        let charged: f64 = line.split(" ms=").nth(1).unwrap().split(' ').next().unwrap().parse().unwrap();
        (charged / 1000.0, stage.load(2, 0).start, stage.load(2, 0).end)
    });
    let together = first[0].2.max(first[1].2) - first[0].1.min(first[1].1);
    assert!(first[0].0 + first[1].0 <= together + 1e-6, "{first:?}");
}

#[test]
fn the_estimate_chooses_the_start_only_above_480p() {
    for (speed, level, line) in [
        (20_000_000.0, 3, "start level=1080 reason=estimate position=0.0"),
        (700_000.0, 2, "start level=720 reason=preload position=0.0"),
    ] {
        let mut stage = Stage::after(speed);
        stage.open();
        assert_eq!(stage.loaded(), [(level, 0)]);
        assert!(stage.has_logged(line), "{:?}", stage.log);
    }
}

#[test]
fn an_opening_on_disk_wins_over_the_estimate() {
    let mut stage = Stage::after(20_000_000.0);
    stage.store(1, 5.0);
    stage.open();
    assert_eq!(stage.made(), [(1, 0)]);
}

/// The other downloads of the account measured the network before the first video.
#[test]
fn the_first_video_starts_with_what_other_downloads_measured() {
    let mut stage = Stage::new();
    stage.tell(Event::Network { name: "wifi", speed: Some(20_000_000.0) });
    stage.open();
    assert_eq!(stage.loaded(), [(3, 0)]);
    assert!(stage.has_logged("start level=1080 reason=estimate position=0.0"));
}

#[test]
fn the_first_load_after_an_opening_on_disk_uses_the_estimate() {
    let mut stage = Stage::after(20_000_000.0);
    stage.store(2, 5.0);
    stage.open();
    assert_eq!(stage.made(), [(2, 0)]);
    assert_eq!(stage.loaded()[0], (3, 1));
}

#[test]
fn a_load_that_joins_another_one_of_the_app_measures_nothing() {
    let mut stage = Stage::new();
    stage.is_measuring = false;
    stage.tell(Event::Loading { level: 2, is_loading: true });
    stage.open();
    stage.run(2.0);
    assert!(stage.made().len() > 1);
    assert_eq!(stage.estimate(), None);
}

/// The same file of one part, and only who began its load differs.
#[test]
fn a_joined_load_leaves_the_estimate_as_it_was_to_the_last_bit() {
    for is_joined in [true, false] {
        let mut stage = Stage::of(&[(480, 4_800)], 0, vec![vec![5.0]], Links::default());
        stage.measure(10_000_000.0);
        stage.is_measuring = !is_joined;
        let before = stage.estimate().unwrap();
        stage.tell(Event::Loading { level: 0, is_loading: is_joined });
        stage.open();
        stage.run(2.0);
        assert_eq!(stage.made(), [(0, 0)]);
        let after = stage.estimate().unwrap();
        assert_eq!(after.to_bits() == before.to_bits(), is_joined, "{before} {after}");
    }
}

/// The stage compares the measure with what the network brought.
#[test]
fn only_the_bytes_of_the_network_measure_it() {
    let mut stage = Stage::new();
    stage.set_speed(2_000_000.0);
    let bytes = stage.bytes(2, 0);
    stage.disk[2].push(0..bytes.end / 2);
    stage.open();
    stage.run(5.0);
    assert_eq!(stage.load(2, 0).range, bytes);
    assert_eq!(stage.load(2, 0).bytes, bytes.end - bytes.end / 2);
    assert!(stage.estimate().is_some());
}
