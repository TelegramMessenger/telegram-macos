use telegram_broadcast_timeline::{BitrateKey, Changes, Handoff, LevelBitrates, Mode, NetworkState, Quality};

fn state(is_connected: bool, is_transitioning: bool, mode: Mode) -> Option<NetworkState> {
    Some(NetworkState { is_connected, is_transitioning_from_broadcast_to_rtc: is_transitioning, mode })
}

#[test]
fn a_kept_broadcast_plays_until_the_connection_changes() {
    let mut handoff = Handoff::new();
    let changes = handoff.set_mode(Mode::Broadcast, false);
    assert_eq!(changes, Changes { playing: Some(true), state: state(false, false, Mode::Broadcast) });
    assert_eq!(handoff.tick().state, state(true, false, Mode::Broadcast));
    assert_eq!(handoff.tick(), Changes::default());
    let changes = handoff.set_mode(Mode::Rtc, true);
    assert_eq!(changes, Changes { playing: None, state: state(true, true, Mode::Rtc) });
    let changes = handoff.set_rtc_connected(true);
    assert_eq!(changes, Changes { playing: Some(false), state: state(true, false, Mode::Rtc) });
    assert_eq!(handoff.set_rtc_connected(true), Changes::default());
    assert_eq!(handoff.set_mode(Mode::Rtc, false), Changes::default());
}

#[test]
fn leaving_without_keep_and_stopping_end_the_broadcast() {
    let mut handoff = Handoff::new();
    handoff.set_mode(Mode::Broadcast, false);
    let changes = handoff.set_mode(Mode::None, false);
    assert_eq!(changes, Changes { playing: Some(false), state: state(false, false, Mode::None) });
    handoff.set_mode(Mode::Broadcast, false);
    assert_eq!(handoff.stop(), Changes { playing: Some(false), state: None });
    assert_eq!(handoff.tick(), Changes::default());
    assert_eq!(handoff.set_mode(Mode::Rtc, false), Changes::default());
    assert_eq!(handoff.set_rtc_connected(true), Changes::default());
    assert!(!handoff.is_broadcast_playing() && handoff.network_state().mode == Mode::Broadcast);
}

#[test]
fn a_level_reads_the_mean_of_its_last_ten_parts() {
    let mut levels = LevelBitrates::new();
    assert_eq!(levels.by_quality(true), [300_000.0, 1_000_000.0, 3_300_000.0]);
    assert_eq!(levels.bits_per_second(BitrateKey::Audio), 100_000.0);
    let key = BitrateKey::Video(Quality::Medium);
    levels.observe(key, 1_000_000);
    for bytes in 1..=10 {
        levels.observe(key, bytes);
    }
    assert_eq!(levels.bits_per_second(key), 44.0);
    assert_eq!(levels.by_quality(false)[1], 1_000_000.0);
}
