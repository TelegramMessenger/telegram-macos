use super::*;
use EndAction::{Act, Loop, LoopWithoutSound, Stop};
use Event::*;
use Reply::{Busy, End as Eof, Failed, Missing, Opened, Sought};
use Track::{Audio, Video};

fn player(audio: bool, video: bool) -> Player {
    Player::new(video, false, audio, 1.0, 0.75)
}

fn decoded(generation: u64, track: Track, reply: Reply) -> Event {
    Decoded { generation, track, reply }
}

fn frame(start: f64, duration: f64) -> Reply {
    Reply::Frame(Frame { start, duration, end: start + duration })
}

fn video_at(player: &mut Player, target: f64, play: bool) -> u64 {
    let order = player.step(Seek { to: target, play: Some(play) }, 0.0, Stop);
    let g = order.generation;
    assert_eq!(order.decode.video, Request::Open);
    let opened = player.step(decoded(g, Video, Opened { duration: 8.0 }), 0.0, Stop);
    if target > 0.0 {
        assert_eq!(opened.decode.video, Request::Seek);
        assert_eq!(player.step(decoded(g, Video, Sought), 0.0, Stop).decode.video, Request::Read);
    } else {
        assert_eq!(opened.decode.video, Request::Read);
    }
    let prepared = player.step(decoded(g, Video, frame(target, 0.25)), 0.0, Stop);
    assert_eq!(prepared.action, Action::VideoClock);
    assert_eq!(prepared.position, target);
    let first = player.step(Flushed { generation: g }, target, Stop);
    assert_eq!(first.report, if play { Report::Playing } else { Report::Paused });
    assert!(first.show_video);
    g
}

#[test]
fn replacing_a_seek_invalidates_its_frames_and_flush_but_keeps_the_public_seek_id() {
    let mut p = player(false, true);
    let initial = video_at(&mut p, 1.125, true);
    let take = |generation| Take { generation, track: Video };
    assert_eq!(p.step(take(initial), 0.0, Stop).transfer, Transfer::Slot(0));
    let seek = p.step(Seek { to: 3.125, play: None }, 1.5, Stop);
    assert_eq!((seek.position, seek.duration, seek.seek_id), (3.125, 8.0, 1));
    let stale = seek.generation;
    let pause = p.step(Pause, 0.0, Stop);
    assert_eq!((pause.report, pause.position), (Report::Waiting, 3.125));
    let newer = p.step(Seek { to: 4.125, play: None }, 0.0, Stop);
    assert_eq!(newer.report, Report::Waiting);
    assert_eq!((newer.position, newer.duration, newer.seek_id), (4.125, 8.0, 1));
    assert_ne!(stale, newer.generation);
    for late in [decoded(stale, Video, Failed), decoded(stale, Video, frame(3.0, 0.25)), Flushed { generation: stale }]
    {
        let o = p.step(late, 0.0, Stop);
        assert_eq!((o.action, o.report, o.transfer), (Action::None, Report::None, Transfer::None));
    }
    let g = newer.generation;
    let answer = |r| decoded(g, Video, r);
    p.step(answer(Opened { duration: 10.0 }), 0.0, Stop);
    p.step(answer(Sought), 0.0, Stop);
    let stale_frame = p.step(answer(frame(3.875, 0.25)), 0.0, Stop);
    assert_eq!((stale_frame.decode.video, stale_frame.transfer), (Request::Read, Transfer::None));
    let current = p.step(answer(frame(4.0, 0.25)), 0.0, Stop);
    assert_eq!((current.action, current.position), (Action::VideoClock, 4.125));
    let first = p.step(Flushed { generation: g }, 4.125, Stop);
    assert_eq!((first.report, first.duration, first.timer), (Report::Paused, 10.0, None));
    assert_eq!(p.step(take(initial), 0.0, Stop).transfer, Transfer::None);
    assert_eq!(p.step(take(g), 0.0, Stop).transfer, Transfer::Reset);
    assert_eq!(p.step(take(g), 0.0, Stop).transfer, Transfer::Slot(0));
    assert_eq!(p.step(take(g), 0.0, Stop).transfer, Transfer::None);
}

#[test]
fn same_target_updates_intent_even_during_an_audio_flush() {
    let mut p = player(true, true);
    let target = 7.01;
    let start = p.step(Seek { to: target, play: Some(false) }, 0.0, Stop);
    let g = start.generation;
    let repeated = p.step(Seek { to: target, play: Some(true) }, 0.0, Stop);
    assert_eq!((repeated.generation, repeated.action, repeated.report), (g, Action::None, Report::WaitingToPlay));
    for track in [Video, Audio] {
        let o = p.step(decoded(g, track, Opened { duration: 9.0 }), 0.0, Stop);
        assert_eq!(o.position, target);
        p.step(decoded(g, track, Sought), 0.0, Stop);
    }
    let video = p.step(decoded(g, Video, frame(7.0, 0.25)), 0.0, Stop);
    assert_eq!((video.action, video.transfer), (Action::None, Transfer::Slot(0)));
    let audio = p.step(decoded(g, Audio, frame(6.875, 0.25)), 0.0, Stop);
    assert_eq!((audio.action, audio.position), (Action::AudioClock, target));
    let speed = p.step(Rate(1.25), 0.0, Stop);
    assert_eq!((speed.report, speed.base_rate), (Report::WaitingToPlay, 1.25));
    assert_eq!(p.step(Rate(1.25), 0.0, Stop).report, Report::None);
    let volume = p.step(Volume(0.5), 0.0, Stop);
    assert_eq!((volume.report, volume.volume), (Report::WaitingToPlay, 0.5));
    assert_eq!(p.step(Pause, 0.0, Stop).report, Report::Waiting);
    let first = p.step(Flushed { generation: g }, target, Stop);
    assert_eq!((first.report, first.rate, first.timer), (Report::Waiting, 0.0, Some(0.3)));
    assert!(first.request_audio && first.show_video);
    assert_eq!((first.decode.audio, first.decode.video), (Request::Read, Request::None));
    let filled = p.step(decoded(g, Audio, Eof), target, Stop);
    assert_eq!((filled.report, filled.timer), (Report::Paused, None));
    assert_eq!(p.step(Play, target, Stop).rate, 1.25);
}

#[test]
fn the_clock_waits_for_both_openings_and_uses_the_earliest_start_only_at_zero() {
    for video_first in [true, false] {
        for target in [0.0, 2.0] {
            let mut p = player(true, true);
            let start = p.step(Seek { to: target, play: Some(true) }, 0.0, Stop);
            let order = if video_first { [Video, Audio] } else { [Audio, Video] };
            for (i, track) in order.into_iter().enumerate() {
                let input = |reply| decoded(start.generation, track, reply);
                p.step(input(Opened { duration: if track == Video { 7.0 } else { 6.0 } }), 0.0, Stop);
                if target > 0.0 {
                    p.step(input(Sought), 0.0, Stop);
                }
                let offset = if track == Video { 0.25 } else { 0.125 };
                let o = p.step(input(frame(target + offset, 0.25)), 0.0, Stop);
                if i == 0 {
                    assert_eq!(o.action, Action::None);
                } else {
                    assert_eq!(o.action, Action::AudioClock);
                    assert_eq!(o.position, if target == 0.0 { 0.125 } else { 2.25 });
                    assert_eq!(p.step(Flushed { generation: o.generation }, o.position, Stop).duration, 7.0);
                }
            }
        }
    }
}

#[test]
fn missing_tracks_dead_decoders_and_pending_seeks_do_not_leave_a_timer() {
    let mut p = player(true, true);
    let open = p.step(Play, 0.0, Stop);
    assert_eq!(open.action, Action::StartAndOpen);
    let g = open.generation;
    assert_eq!(p.step(decoded(g, Audio, Missing), 0.0, Stop).action, Action::None);
    assert_eq!(p.step(decoded(g, Video, Missing), 0.0, Stop).report, Report::Failed);
    let open = p.step(Seek { to: 3.25, play: None }, 0.0, Stop);
    assert_eq!(open.report, Report::Waiting);
    let err = p.step(decoded(open.generation, Video, Failed), 6.0, Stop);
    assert_eq!((err.position, err.action, err.timer), (3.25, Action::OpenFailed, None));
    assert_eq!(p.step(Tick, 6.0, Stop).action, Action::None);

    let mut p = player(false, true);
    let g = video_at(&mut p, 0.0, true);
    let failed = p.step(decoded(g, Video, Failed), 1.3, Stop);
    assert_eq!((failed.position, failed.duration, failed.report), (1.3, 8.0, Report::Failed));
    assert_eq!(p.step(Take { generation: g, track: Video }, 0.0, Stop).transfer, Transfer::None);
    assert_eq!(p.step(decoded(g, Video, Eof), 1.5, Stop).report, Report::None);
}

#[test]
fn visibility_sleep_and_sound_change_only_the_intended_players() {
    let mut p = player(false, true);
    assert_eq!(p.step(Visible(true), 0.0, Stop).action, Action::None);
    let g = video_at(&mut p, 0.0, true);
    assert_eq!(p.step(Sleep, 0.0, Stop).report, Report::None);
    assert_eq!(p.step(Visible(false), 0.0, Stop).report, Report::Paused);
    assert_eq!(p.step(Visible(true), 0.0, Stop).report, Report::Playing);
    p.step(Pause, 0.0, Stop);
    assert_eq!(p.step(Visible(true), 0.0, Stop).report, Report::None);
    let sound = p.step(Sound(true), 0.125, Stop);
    assert_eq!((sound.report, sound.position), (Report::Waiting, 0.125));
    assert_ne!(sound.generation, g);
    assert_eq!(p.step(Toggle, 0.0, Stop).report, Report::WaitingToPlay);
    assert_eq!(p.step(Visible(false), 0.0, Stop).report, Report::None);
    assert_eq!(p.step(Sleep, 0.0, Stop).report, Report::Waiting);
    assert_eq!(p.step(Sound(false), 0.0, Stop).duration, 0.0);
    let play = p.step(PlayOnceWithSound, 0.0, Stop);
    assert_eq!((play.decode.audio, play.position, play.report), (Request::Open, 0.0, Report::WaitingToPlay));
    assert_eq!(p.step(PlayOnceWithSound, 0.0, Stop).action, Action::None);
}

#[test]
fn both_loops_wait_for_play_and_stop_and_action_only_fire_once() {
    for end in [Loop, LoopWithoutSound, Stop, Act] {
        let mut p = player(false, true);
        let g = video_at(&mut p, 0.0, true);
        let o = p.step(Tick, 0.23, end);
        assert_eq!(o.decode.video, Request::Read);
        p.step(Pause, 0.23, end);
        let at_end = p.step(decoded(g, Video, Eof), 0.25, end);
        assert_eq!((at_end.timer, at_end.rate), (None, 0.0));
        let finish = Finish { generation: g };
        let again = if matches!(end, Loop | LoopWithoutSound) {
            assert_eq!(at_end.end, End::Confirm);
            assert_eq!(p.step(finish, 0.25, end).end, End::None);
            assert_eq!(p.step(Tick, 0.25, end).end, End::Confirm);
            assert_eq!(p.step(finish, 0.25, end).end, End::None);
            let looped = p.step(Play, 0.25, end);
            assert_eq!(looped.end, End::Confirm);
            assert_eq!(looped.report, if end == Loop { Report::Playing } else { Report::Paused });
            let replay = p.step(finish, 0.25, end);
            assert_eq!(replay.end, End::Act);
            replay
        } else {
            assert_eq!(at_end.end, End::Confirm);
            assert_eq!(p.step(finish, 0.25, end).end, if end == Act { End::Act } else { End::None });
            assert_eq!(p.step(Tick, 0.25, end).end, End::None);
            p.step(Play, 0.25, end)
        };
        assert_eq!(p.step(finish, 0.25, end).end, End::None);
        assert_eq!((again.position, again.action, again.seek_id), (0.0, Action::Open, 1));
    }
}

#[test]
fn pausing_at_the_end_can_select_an_action_without_restarting() {
    let mut p = player(false, true);
    let generation = video_at(&mut p, 0.0, true);
    p.step(Tick, 0.23, Loop);
    p.step(Pause, 0.23, Loop);
    let last = p.step(decoded(generation, Video, Eof), 0.25, Loop);
    assert_eq!((last.report, last.end), (Report::Paused, End::Confirm));
    let next = p.step(Finish { generation }, 0.25, Act);
    assert_eq!((next.end, next.action), (End::Act, Action::None));
    assert_eq!(p.step(Finish { generation }, 0.25, Act).end, End::None);
}

#[test]
fn the_last_status_can_pause_seek_or_replace_the_loop_before_it_runs() {
    for end in [Loop, LoopWithoutSound] {
        for event in [Some(Pause), Some(Seek { to: 1.0, play: Some(true) }), None] {
            let mut p = player(false, true);
            let generation = video_at(&mut p, 0.0, true);
            p.step(Tick, 0.23, end);
            let last = p.step(decoded(generation, Video, Eof), 0.25, end);
            assert_eq!(last.end, End::Confirm);
            if let Some(event) = event {
                p.step(event, 0.25, end);
            }
            let changed = if event.is_some() { end } else { Stop };
            let next = p.step(Finish { generation }, 0.25, changed);
            assert_eq!(next.end, End::None);
            if event.is_none() {
                assert_eq!((next.action, next.report), (Action::Tick, Report::Paused));
            } else {
                assert_eq!(next.action, Action::None);
            }
            assert_eq!(p.stopped, event.is_none());
            assert_eq!(p.playing, matches!(event, Some(Seek { .. })));
        }
    }
}

#[test]
fn a_failed_hidden_opening_is_not_a_paused_player() {
    for automatic in [false, true] {
        let mut p = Player::new(true, automatic, false, 1.0, 1.0);
        let g = p.step(Play, 0.0, Stop).generation;
        p.step(Visible(false), 0.0, Stop);
        assert_eq!(p.step(decoded(g, Video, Failed), 0.0, Stop).action, Action::OpenFailed);
        let shown = p.step(Visible(true), 0.0, Stop);
        assert_eq!(shown.action, if automatic { Action::Open } else { Action::None });
    }
}

#[test]
fn a_failed_audio_flush_drops_the_new_clock_and_ignores_its_late_callback() {
    let mut p = player(true, false);
    let g = p.step(Play, 0.0, Stop).generation;
    p.step(decoded(g, Audio, Opened { duration: 8.0 }), 0.0, Stop);
    assert_eq!(p.step(decoded(g, Audio, frame(1.0, 0.1)), 0.0, Stop).action, Action::AudioClock);
    let failed = p.step(decoded(g, Audio, Failed), 0.0, Stop);
    assert_eq!((failed.action, failed.duration, failed.position), (Action::Failed, 8.0, 1.0));
    assert_eq!(p.step(Flushed { generation: g }, 1.0, Stop).action, Action::None);
}

#[test]
fn a_busy_decoder_has_one_read_in_flight_and_a_bounded_delay() {
    let mut p = player(false, true);
    let g = p.step(Play, 0.0, Stop).generation;
    for i in 0..100 {
        let o = p.step(decoded(g, Video, Busy), 0.0, Stop);
        assert_eq!(o.decode.video, Request::Open);
        assert_eq!(o.decode.delay, (0.002 * f64::from(1 << i.min(6))).min(0.1));
    }
    assert_eq!(p.step(decoded(g, Video, Busy), 0.0, Stop).report, Report::Failed);
    let g = p.step(Play, 0.0, Stop).generation;
    p.step(decoded(g, Video, Opened { duration: 10.0 }), 0.0, Stop);
    for i in 0..9 {
        let o = p.step(decoded(g, Video, Busy), 0.0, Stop);
        assert_eq!(o.decode.video, Request::Read);
        assert_eq!(o.decode.delay, (0.002 * f64::from(1 << i.min(4))).min(0.032));
    }
    p.step(decoded(g, Video, frame(0.0, 0.05)), 0.0, Stop);
    let first = p.step(Flushed { generation: g }, 0.0, Stop);
    assert_eq!(first.decode.video, Request::Read);
    assert_eq!(p.step(Tick, 0.0, Stop).decode.video, Request::None);
    assert_eq!(p.step(decoded(g, Video, Busy), 0.0, Stop).decode.delay, 0.002);
    assert_eq!(p.step(Tick, 0.0, Stop).decode.video, Request::None);
}

#[test]
fn full_video_waits_for_a_credit_and_audio_end_reaches_the_device_once() {
    let mut p = player(true, true);
    let g = p.step(Play, 0.0, Stop).generation;
    for track in [Video, Audio] {
        p.step(decoded(g, track, Opened { duration: 10.0 }), 0.0, Stop);
    }
    p.step(decoded(g, Video, frame(0.0, 0.02)), 0.0, Stop);
    p.step(decoded(g, Audio, Eof), 0.0, Stop);
    let initial = p.step(Flushed { generation: g }, 0.0, Stop);
    assert!(initial.request_audio);
    assert!(!p.step(Tick, 0.0, Stop).request_audio);
    for i in 1..=3 {
        let o = p.step(decoded(g, Video, frame(i as f64 * 0.02, 0.02)), 0.0, Stop);
        assert_eq!(o.transfer, Transfer::Slot(i));
        assert_eq!(o.decode.video, if i < 3 { Request::Read } else { Request::None });
    }
    let o = p.step(Take { generation: g, track: Video }, 0.0, Stop);
    assert_eq!((o.transfer, o.decode.video), (Transfer::Slot(0), Request::Read));
    assert_eq!(p.step(decoded(g, Video, frame(0.08, 0.02)), 0.0, Stop).transfer, Transfer::Slot(0));
}

#[test]
fn repeated_ticks_only_change_the_output_rate_after_a_transition_or_restart() {
    let mut p = player(true, false);
    for pass in 0..2 {
        let start = p.step(Play, 0.0, Stop);
        assert_eq!(start.action, Action::StartAndOpen);
        let g = start.generation;
        p.step(decoded(g, Audio, Opened { duration: 10.0 }), 0.0, Stop);
        let clock = p.step(decoded(g, Audio, frame(0.0, 3.0)), 0.0, Stop);
        assert_eq!(clock.action, Action::AudioClock);
        let first = p.step(Flushed { generation: g }, 0.0, Stop);
        assert_eq!((first.action, first.rate, first.set_audio_rate), (Action::Begin, 1.0, true));
        for (command, rate) in [(Pause, 0.0), (Play, 1.0), (Rate(2.0), 2.0), (Rate(1.0), 1.0)] {
            let change = p.step(command, 0.0, Stop);
            assert_eq!((change.rate, change.set_audio_rate), (rate, true));
            for _ in 0..440 {
                let next = p.step(Tick, 0.0, Stop);
                assert_eq!((next.rate, next.set_audio_rate), (rate, false));
            }
        }
        if pass == 0 {
            let failed = p.step(decoded(g, Audio, Failed), 0.0, Stop);
            assert_eq!((failed.action, failed.set_audio_rate), (Action::Failed, true));
        }
    }
    let seek = p.step(Seek { to: 7.0, play: Some(false) }, 0.0, Stop);
    assert!(seek.set_audio_rate);
    let g = seek.generation;
    p.step(decoded(g, Audio, Opened { duration: 10.0 }), 0.0, Stop);
    p.step(decoded(g, Audio, Sought), 0.0, Stop);
    p.step(decoded(g, Audio, frame(7.0, 3.0)), 0.0, Stop);
    let paused = p.step(Flushed { generation: g }, 7.0, Stop);
    assert_eq!((paused.rate, paused.set_audio_rate), (0.0, false));
    assert!(p.step(Play, 7.0, Stop).set_audio_rate);
}
