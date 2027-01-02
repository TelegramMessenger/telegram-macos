use telegram_audio_playback::control_center::{ControlCenter, NowPlaying};
use telegram_audio_playback::playback::PlaybackStatus;

#[test]
fn ownership_restoration_and_generation_isolation() {
    let mut cc = ControlCenter::new();
    let (audio, gen_a1) = cc.allocate_owner();
    let act_a = cc.activate(audio, true).unwrap();
    assert_eq!((act_a.detached_owner, act_a.start_observing, act_a.generation), (0, true, gen_a1));
    assert_eq!(cc.activate(audio, true).unwrap().generation, gen_a1);
    assert!(cc.can_perform(audio, gen_a1, true));

    let (v1, _) = cc.allocate_owner();
    let act_v1 = cc.activate(v1, false).unwrap();
    assert_eq!(act_v1.detached_owner, audio);
    assert_ne!(act_v1.detached_generation, gen_a1);
    assert!(!cc.can_perform(audio, gen_a1, true));

    let (v2, _) = cc.allocate_owner();
    let _ = cc.activate(v2, false).unwrap();
    let rel_v1 = cc.clear_or_release(v1, true, false);
    assert!(!rel_v1.clear_platform);
    assert_eq!(rel_v1.restore_owner, 0);

    let rel_v2 = cc.clear_or_release(v2, true, true);
    assert!(rel_v2.clear_platform);
    assert_eq!(rel_v2.restore_owner, audio);

    let reactivated = cc.activate(audio, true).unwrap();
    assert_ne!(reactivated.generation, gen_a1);
    assert!(cc.can_perform(audio, reactivated.generation, true));
}

#[test]
fn clamping_buffering_drift_dedup_and_passcode_lock() {
    let mut cc = ControlCenter::new();
    let (video, generation) = cc.allocate_owner();
    let _ = cc.activate(video, false).unwrap();

    let buf_play = cc.setup_video(
        video,
        100.0,
        "Video".into(),
        PlaybackStatus::Buffering { initial: true, while_playing: true },
        60.0,
        12.0,
        1.5,
    );
    let item = buf_play.item.unwrap();
    assert_eq!((item.state, item.rate), (0, 0.0));

    let buf_pause = cc.setup_video(
        video,
        100.0,
        "Video".into(),
        PlaybackStatus::Buffering { initial: false, while_playing: false },
        60.0,
        12.0,
        1.5,
    );
    assert_eq!(buf_pause.item.unwrap().state, 1);

    for (ts, dur, rate) in [(f64::NAN, f64::INFINITY, f64::NAN), (-5.0, -10.0, -2.0)] {
        let _ = cc.setup_video(video, 100.0, "Video".into(), PlaybackStatus::Playing, 60.0, 12.0, 1.5);
        let out = cc.setup_video(video, 100.0, "Video".into(), PlaybackStatus::Playing, dur, ts, rate);
        let item = out.item.unwrap();
        assert_eq!((item.duration, item.elapsed, item.rate), (0.0, 0.0, 0.0));
    }
    let clamped = cc.setup_video(video, 100.0, "Video".into(), PlaybackStatus::Playing, 60.0, 100.0, 1.5);
    assert_eq!(clamped.item.unwrap().elapsed, 60.0);

    assert!(cc.admit_command(video, generation, true, false, 0.0));
    assert!(!cc.admit_command(video, generation, false, true, f64::NAN));
    let locked = cc.set_locked(true, 110.0);
    assert!(locked.changed && locked.item.is_none());
    assert!(!cc.admit_command(video, generation, true, false, 0.0));
    assert!(!cc.can_perform(video, generation, true));
    assert!(cc.can_perform(video, generation, false));
    let while_locked = cc.setup_video(video, 110.0, "Next".into(), PlaybackStatus::Paused, 60.0, 20.0, 1.5);
    assert!(while_locked.wrote && !while_locked.emit_platform);
    let unlocked = cc.set_locked(false, 120.0);
    let restored = unlocked.item.unwrap();
    assert_eq!((restored.title.as_str(), restored.state, restored.elapsed), ("Next", 1, 20.0));
}

#[test]
fn steady_playback_skips_writes_until_a_jump_pause_or_control_change() {
    for raw in [false, true] {
        let mut center = ControlCenter::new();
        let (clip, _) = center.allocate_owner();
        center.activate(clip, false).unwrap();
        let update = |center: &mut ControlCenter, now, elapsed, status| {
            if raw {
                let paused = status == PlaybackStatus::Paused;
                let item = NowPlaying::clamped(
                    "Clip".into(),
                    None,
                    1,
                    u8::from(paused),
                    120.0,
                    elapsed,
                    if paused { 0.0 } else { 1.0 },
                    None,
                    false,
                );
                center.setup_raw(clip, now, false, item)
            } else {
                center.setup_video(clip, now, "Clip".into(), status, 120.0, elapsed, 1.0)
            }
        };
        let controls = center.update_controls(clip, true, false, true);
        let first = update(&mut center, 100.0, 10.0, PlaybackStatus::Playing);
        assert!(controls.changed && first.wrote && first.emit_platform);
        assert_eq!((first.publish_count, controls.controls_count), (1, 1));
        for step in 1..=20 {
            let dt = f64::from(step) * 0.1;
            let tick = update(&mut center, 100.0 + dt, 10.0 + dt, PlaybackStatus::Playing);
            let controls = center.update_controls(clip, true, false, true);
            assert!(!tick.wrote && !tick.emit_platform && !controls.changed);
            assert_eq!((tick.publish_count, controls.controls_count), (1, 1));
        }
        let jumped = update(&mut center, 102.0, 45.0, PlaybackStatus::Playing);
        assert!(jumped.wrote && jumped.emit_platform);
        assert_eq!(jumped.publish_count, 2);
        assert_eq!(jumped.item.unwrap().elapsed, 45.0);
        let paused = update(&mut center, 102.0, 45.0, PlaybackStatus::Paused);
        assert!(paused.wrote && paused.emit_platform);
        assert_eq!(paused.publish_count, 3);
        assert_eq!(paused.item.unwrap().state, 1);
        let controls = center.update_controls(clip, true, true, true);
        assert!(controls.changed);
        assert_eq!(controls.controls_count, 2);
        assert_eq!(controls.bits, 0b111);
    }
}

#[test]
fn song_track_identity_and_artwork_attachment() {
    let mut cc = ControlCenter::new();
    let (owner, _) = cc.allocate_owner();
    let _ = cc.activate(owner, true).unwrap();
    let first = cc.setup_song(owner, 10.0, 1, false, Some("cover1".into()), 1, 5.0, 100.0, 1.0, "Song".into(), "Artist".into());
    assert!(first.reset_artwork && first.fetch_artwork && first.wrote);
    let id1 = first.track_identity;
    let tok1 = first.artwork_token;

    let art = cc.attach_artwork(owner, tok1, 13.0);
    assert!(art.wrote && art.emit_platform);
    assert_eq!(art.item.as_ref().unwrap().elapsed, 8.0);
    assert_eq!(art.advance_by, 3.0);

    let stale = cc.attach_artwork(owner, tok1 + 99, 14.0);
    assert!(!stale.wrote);

    let second = cc.setup_song(owner, 15.0, 1, true, Some("cover1".into()), 1, 10.0, 100.0, 1.0, "Song".into(), "Artist".into());
    assert!(!second.reset_artwork && !second.fetch_artwork && !second.wrote);

    let next_track = cc.setup_song(owner, 16.0, 1, false, Some("cover2".into()), 1, 0.0, 80.0, 1.0, "Two".into(), "Artist".into());
    assert!(next_track.reset_artwork && next_track.fetch_artwork);
    assert_ne!(next_track.track_identity, id1);

    let raw = cc.setup_raw(owner, 20.0, true, NowPlaying::clamped("Raw".into(), None, 1, 0, 50.0, 2.0, 1.0, None, false));
    assert!(raw.wrote && !raw.preserve_artwork);
}
