use telegram_broadcast_timeline::{Handoff, LevelBitrates, Mode, NetworkState};

fn network(is_connected: bool, is_transitioning: bool, mode: Mode) -> NetworkState {
    NetworkState { is_connected, is_transitioning_from_broadcast_to_rtc: is_transitioning, mode }
}

#[test]
fn a_kept_broadcast_plays_until_the_connection_changes() {
    let mut handoff = Handoff::default();
    handoff.set_mode(Mode::Broadcast, false);
    assert_eq!((handoff.is_playing, handoff.network()), (true, network(false, false, Mode::Broadcast)));
    handoff.tick();
    assert_eq!(handoff.network(), network(true, false, Mode::Broadcast));
    let before = handoff;
    handoff.tick();
    assert_eq!(handoff, before);
    handoff.set_mode(Mode::Rtc, true);
    assert_eq!((handoff.is_playing, handoff.network()), (true, network(true, true, Mode::Rtc)));
    handoff.set_rtc_connected(true);
    assert_eq!((handoff.is_playing, handoff.network()), (false, network(true, false, Mode::Rtc)));
    let before = handoff;
    handoff.set_rtc_connected(true);
    handoff.set_mode(Mode::Rtc, false);
    assert_eq!(handoff, before);
}

#[test]
fn leaving_without_keep_and_stopping_end_the_broadcast() {
    let mut handoff = Handoff::default();
    handoff.set_mode(Mode::Broadcast, false);
    handoff.set_mode(Mode::None, false);
    assert_eq!((handoff.is_playing, handoff.network()), (false, network(false, false, Mode::None)));
    handoff.set_mode(Mode::Broadcast, false);
    handoff.stop();
    assert_eq!((handoff.is_playing, handoff.network()), (false, network(false, false, Mode::Broadcast)));
    let before = handoff;
    handoff.tick();
    handoff.set_mode(Mode::Rtc, false);
    handoff.set_rtc_connected(true);
    assert_eq!(handoff, before);
}

#[test]
fn a_stop_ends_the_change_to_a_speaker() {
    let mut handoff = Handoff::default();
    handoff.set_mode(Mode::Broadcast, false);
    handoff.tick();
    handoff.set_mode(Mode::None, true);
    assert_eq!(handoff.network(), network(true, true, Mode::None));
    assert!(!handoff.stop());
    assert_eq!((handoff.is_playing, handoff.network()), (false, network(false, false, Mode::None)));
}

#[test]
fn a_level_reads_the_mean_of_its_last_ten_parts() {
    let mut levels = LevelBitrates::default();
    let seeds = [100_000.0, 300_000.0, 1_000_000.0, 3_300_000.0, 300_000.0, 1_000_000.0, 3_300_000.0];
    assert_eq!(levels.bits_per_second(), seeds);
    assert!(levels.observe(2, 1_000_000));
    for bytes in 1..=10 {
        assert!(levels.observe(2, bytes));
    }
    assert!(!levels.observe(7, 1));
    let mut expected = seeds;
    expected[2] = 44.0;
    assert_eq!(levels.bits_per_second(), expected);
}
