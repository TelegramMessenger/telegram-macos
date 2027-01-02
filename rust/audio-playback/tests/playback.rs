use telegram_audio_playback::playback::{
    DisplayState, Effect, Event, Kind, Notice, OrderState, Playback, PlaybackStatus, PlayerStatus,
    RepeatState, Status, Track, item_progress,
};
use telegram_audio_playback::wire::{decode_open, put_f32, put_f64, put_u32, put_u64, step_playback};

fn tracks(count: usize) -> Vec<Track> {
    (0..count)
        .map(|i| Track { id: i as u64 + 1, resource: i as u64 + 101 })
        .collect()
}

fn status(time: f64, pos: f64, duration: f64, rate: f64, playback: PlaybackStatus) -> PlayerStatus {
    PlayerStatus {
        generation_timestamp: time,
        duration,
        width: 0.0,
        height: 0.0,
        timestamp: pos,
        base_rate: rate,
        volume: 1.0,
        seek_id: 0,
        status: playback,
        is_failed: false,
    }
}

fn make_queue(count: usize, kind: Kind, preferred: usize) -> Playback {
    let mut queue = Playback::new(kind, 1.0, 1.0);
    let _ = queue.reduce(Event::Start, None, 0);
    let order = if kind == Kind::Music { OrderState::Random } else { OrderState::Normal };
    let _ = queue.reduce(Event::Order(order), None, 0);
    let sub = queue.subscription();
    let _ = queue.reduce(
        Event::Playlist {
            tracks: tracks(count),
            preferred: Some(preferred),
            updated: false,
            selecting: false,
        },
        sub,
        0,
    );
    queue
}

fn play_event(event: Event, queue: &mut Playback) -> Option<usize> {
    let res = queue.reduce(event, None, 0);
    for effect in res.effects {
        match effect {
            Effect::Advance(index) => {
                let _ = queue.reduce(Event::Select(index), None, 0);
            }
            Effect::Finish => return None,
            _ => {}
        }
    }
    queue.current()
}

fn authorize_latest(queue: &mut Playback, effects: &[Effect], allowed: bool) -> Vec<Effect> {
    let token = effects
        .iter()
        .find_map(|e| if let Effect::Authorize(t) = *e { Some(t) } else { None })
        .unwrap();
    queue
        .reduce(
            Event::Authorized { token, allowed, initial: None },
            queue.session(),
            0,
        )
        .effects
}

#[test]
fn a_status_that_tells_nothing_new_changes_nothing() {
    let mut queue = make_queue(1, Kind::Music, 0);
    let mut count = |time: f64, pos: f64, rate: f64| {
        let res = queue.reduce(
            Event::Status(status(time, pos, 100.0, rate, PlaybackStatus::Playing)),
            None,
            0,
        );
        assert!(res.accepted);
        res.effects.len()
    };
    assert_eq!(
        [count(50.0, 10.0, 1.0), count(53.0, 13.02, 1.0), count(56.0, 20.0, 1.0), count(57.0, 21.0, 2.0)],
        [2, 0, 2, 2]
    );
    let fetch = queue.reduce(Event::Fetching(0.5), None, 0);
    assert!(fetch.accepted);
    assert_eq!(fetch.effects.len(), 0);
}

#[test]
fn shuffle_previous_skips_the_reselected_song() {
    let mut queue = make_queue(2, Kind::Music, 0);
    for i in 0..100 {
        let actions = [
            Event::Step { forward: true },
            Event::Select(i % 2),
            Event::Step { forward: false },
        ];
        let results: Vec<_> = actions.into_iter().map(|e| play_event(e, &mut queue)).collect();
        assert_eq!(results, vec![Some(1 - i % 2), Some(i % 2), Some(1 - i % 2)]);
    }
}

#[test]
fn shuffle_previous_returns_to_the_song_left_by_a_click() {
    let click = |index| Event::SelectOrToggle { index, has_song: true };
    let back = Event::Step { forward: false };
    let mut queue = make_queue(5, Kind::Music, 4);
    let songs: Vec<_> = [click(2), click(3), back.clone(), back.clone()]
        .into_iter()
        .map(|event| play_event(event, &mut queue))
        .collect();
    assert_eq!(songs, vec![Some(2), Some(3), Some(2), Some(4)]);

    let mut queue = make_queue(5, Kind::Music, 4);
    let list = Event::Playlist { tracks: tracks(6), preferred: Some(5), updated: false, selecting: true };
    let _ = queue.reduce(list, queue.subscription(), 0);
    assert_eq!(queue.current(), Some(5));
    assert_eq!(play_event(back, &mut queue), Some(4));
}

#[test]
fn shuffle_ends_after_every_song_was_played_once() {
    let mut queue = make_queue(4, Kind::Music, 0);
    let mut seq = vec![queue.current()];
    for _ in 0..4 {
        seq.push(play_event(Event::Ended, &mut queue));
    }
    assert_eq!(seq, vec![Some(0), Some(1), Some(2), Some(3), None]);
}

#[test]
fn replaying_a_song_does_not_end_the_shuffle_early() {
    for replays in 1..=3 {
        let mut queue = make_queue(4, Kind::Music, 0);
        for _ in 0..replays {
            assert_eq!(play_event(Event::Ended, &mut queue), Some(1));
            assert_eq!(play_event(Event::Select(0), &mut queue), Some(0));
        }
        let rest: Vec<_> = (0..4).map(|_| play_event(Event::Ended, &mut queue)).collect();
        assert_eq!(rest, vec![Some(1), Some(2), Some(3), None]);
    }
}

#[test]
fn item_progress_and_seek_helpers_clamp_and_zero_generation() {
    let base = status(100.0, 10.0, 100.0, 1.0, PlaybackStatus::Playing);
    let sought = base.after_seek(0.5);
    assert!((sought.timestamp - 50.0).abs() < 0.001);
    assert_eq!(sought.generation_timestamp, 0.0);
    assert_eq!(
        [
            item_progress(5.0, 0.0),
            item_progress(0.0, 0.0),
            item_progress(30.0, 60.0),
            item_progress(-5.0, 60.0),
            item_progress(90.0, 60.0),
            item_progress(f64::NAN, 60.0),
            item_progress(10.0, f64::INFINITY),
        ],
        [0.0, 0.0, 0.5, 0.0, 1.0, 0.0, 0.0]
    );
}

#[test]
fn order_repeat_profile_end_and_voice_bounds() {
    let mut voice = make_queue(3, Kind::Voice, 1);
    assert!(voice.next_enabled());
    assert!(voice.prev_enabled());
    assert_eq!(play_event(Event::Step { forward: true }, &mut voice), Some(0));
    assert!(!voice.next_enabled());
    assert!(voice.prev_enabled());
    assert!(!voice.reduce(Event::Step { forward: true }, None, 0).accepted);
    assert_eq!(play_event(Event::Step { forward: false }, &mut voice), Some(1));
    assert_eq!(play_event(Event::Step { forward: false }, &mut voice), Some(2));
    assert!(!voice.prev_enabled());

    let mut profile = Playback::new(Kind::Profile, 1.0, 1.0);
    let _ = profile.reduce(Event::Start, None, 0);
    let sub = profile.subscription();
    let empty = profile.reduce(
        Event::Playlist { tracks: vec![], preferred: None, updated: false, selecting: false },
        sub,
        0,
    );
    assert_eq!(empty.effects, vec![Effect::Ready]);
    let loaded = profile.reduce(
        Event::Playlist { tracks: tracks(2), preferred: None, updated: false, selecting: false },
        sub,
        0,
    );
    assert_eq!(profile.current(), Some(1));
    let _ = authorize_latest(&mut profile, &loaded.effects, true);
    let step = profile.reduce(Event::Step { forward: true }, None, 0);
    assert_eq!(profile.current(), Some(0));
    let _ = authorize_latest(&mut profile, &step.effects, true);
    let end = profile.reduce(Event::Ended, profile.session(), 0);
    assert_eq!(end.effects, vec![Effect::Notify(Notice::State)]);
    assert_eq!(profile.status(), Status::Paused);

    let _ = profile.reduce(Event::CycleRepeat { one_first: true }, None, 0);
    assert_eq!(profile.repeat_state(), RepeatState::One);
    let _ = profile.reduce(Event::CycleRepeat { one_first: true }, None, 0);
    assert_eq!(profile.repeat_state(), RepeatState::Circle);
    let _ = profile.reduce(Event::CycleRepeat { one_first: true }, None, 0);
    assert_eq!(profile.repeat_state(), RepeatState::None);
    let _ = profile.reduce(Event::CycleRepeat { one_first: false }, None, 0);
    assert_eq!(profile.repeat_state(), RepeatState::Circle);
}

#[test]
fn deleted_current_track_recovers_neighbor_circle_or_completes() {
    let mut queue = Playback::new(Kind::Music, 1.0, 1.0);
    let _ = queue.reduce(Event::Start, None, 0);
    let sub = queue.subscription();
    let initial = queue.reduce(
        Event::Playlist { tracks: tracks(3), preferred: Some(1), updated: false, selecting: false },
        sub,
        0,
    );
    let _ = authorize_latest(&mut queue, &initial.effects, true);
    let without_middle = vec![tracks(3)[0], tracks(3)[2]];
    let res = queue.reduce(
        Event::Playlist { tracks: without_middle, preferred: None, updated: false, selecting: false },
        sub,
        0,
    );
    assert_eq!(queue.current(), Some(0));
    let _ = authorize_latest(&mut queue, &res.effects, true);

    let _ = queue.reduce(Event::CycleRepeat { one_first: false }, None, 0);
    let only_last = vec![tracks(3)[2]];
    let wrapped = queue.reduce(
        Event::Playlist { tracks: only_last, preferred: None, updated: false, selecting: false },
        sub,
        0,
    );
    assert_eq!(queue.current(), Some(0));
    assert!(wrapped.effects.iter().any(|e| matches!(e, Effect::Bind)));
}

#[test]
fn completing_a_voice_download_restores_the_paused_position_once() {
    let mut queue = make_queue(2, Kind::Voice, 1);
    let open = queue.reduce(Event::Select(1), None, 0);
    authorize_latest(&mut queue, &open.effects, true);
    let session = queue.session();
    queue.reduce(Event::Pause, None, 0);
    let paused = status(0., 12., 60., 1., PlaybackStatus::Paused);
    queue.reduce(Event::Status(paused), session, 0);
    let progress = queue.reduce(Event::Fetching(0.75), session, 0);
    assert_eq!(progress.effects, [Effect::Display(DisplayState::Fetching(0.75))]);
    let prefetch = Effect::Prefetch(vec![0]);
    assert_eq!(
        queue.reduce(Event::Fetched, session, 0).effects,
        [Effect::Display(paused.audio_state()), prefetch.clone()]
    );
    assert_eq!(queue.reduce(Event::Fetched, session, 0).effects, [prefetch.clone()]);
    queue.reduce(Event::Fetching(0.9), session, 0);
    queue.reduce(Event::Status(paused), session, 0);
    assert_eq!(queue.reduce(Event::Fetched, session, 0).effects, [prefetch]);
    queue.reduce(Event::Fetching(0.95), session, 0);
    queue.reduce(Event::Select(0), None, 0);
    assert!(!queue.reduce(Event::Fetched, session, 0).accepted);
    assert_eq!(queue.reduce(Event::Fetched, queue.session(), 0).effects, [Effect::Prefetch(vec![1])]);
}

#[test]
fn seeking_a_paused_voice_note_to_the_end_does_not_start_the_next_one() {
    for paused in [true, false] {
        let mut queue = make_queue(2, Kind::Voice, 1);
        let open = queue.reduce(Event::Select(1), None, 0);
        authorize_latest(&mut queue, &open.effects, true);
        let session = queue.session();
        let playing = status(1., 2., 10., 1., PlaybackStatus::Playing);
        queue.reduce(Event::Status(playing), session, 0);
        if paused {
            queue.reduce(Event::Pause, None, 0);
            let seek = queue.reduce(Event::SeekProgress(1.), None, 0);
            assert!(seek.effects.contains(&Effect::Seek(10.)));
        }
        let end = status(0., 10., 10., 1., PlaybackStatus::Paused);
        queue.reduce(Event::Status(end), session, 0);
        let effects = queue.reduce(Event::Ended, session, 0).effects;
        if paused {
            assert!(effects.is_empty());
            assert!(queue.reduce(Event::Ended, session, 0).effects.is_empty());
            assert_eq!(queue.status(), Status::Paused);
            assert_eq!(queue.current(), Some(1));
            let resume = queue.reduce(Event::Play, None, 0);
            assert!(authorize_latest(&mut queue, &resume.effects, true).contains(&Effect::Resume));
        } else {
            assert!(effects.contains(&Effect::Advance(0)));
        }
        queue.reduce(Event::Select(0), None, 0);
        assert!(!queue.reduce(Event::Ended, session, 0).accepted);
    }
}

#[test]
fn an_empty_history_snapshot_does_not_consume_the_requested_message() {
    for kind in [Kind::Music, Kind::Voice] {
        let snapshot = |count, preferred| Event::Playlist {
            tracks: tracks(count),
            preferred,
            updated: false,
            selecting: false,
        };
        for stopped in [false, true] {
            let mut queue = Playback::new(kind, 1.0, 1.0);
            queue.reduce(Event::Start, None, 0);
            let sub = queue.subscription();
            assert_eq!(queue.reduce(snapshot(0, None), sub, 0).effects, [Effect::Ready]);
            assert!(queue.reduce(snapshot(1, None), sub, 0).effects.is_empty());
            if stopped {
                queue.reduce(Event::Stop, None, 0);
            }
            let arrived = queue.reduce(snapshot(3, Some(1)), sub, 0);
            assert_eq!(queue.current(), (!stopped).then_some(1));
            assert_eq!(arrived.effects.contains(&Effect::Bind), !stopped);
            assert!(queue.reduce(snapshot(3, Some(1)), sub, 0).effects.is_empty());
        }
    }
}

#[test]
fn deleting_the_playing_song_respects_shuffle_history() {
    for circle in [false, true] {
        let mut queue = make_queue(3, Kind::Music, 0);
        let sub = queue.subscription();
        if circle {
            queue.reduce(Event::CycleRepeat { one_first: false }, None, 0);
        }
        let first = queue.reduce(Event::Select(0), None, 0);
        authorize_latest(&mut queue, &first.effects, true);
        let end = queue.reduce(Event::Ended, queue.session(), 0);
        assert!(end.effects.contains(&Effect::Advance(1)));
        let second = queue.reduce(Event::Select(1), None, 0);
        authorize_latest(&mut queue, &second.effects, true);
        let update = |tracks| Event::Playlist { tracks, preferred: Some(0), updated: false, selecting: false };
        let remaining = vec![tracks(3)[0], tracks(3)[2]];
        let next = queue.reduce(update(remaining.clone()), sub, 0);
        assert_eq!(queue.current(), Some(1));
        authorize_latest(&mut queue, &next.effects, true);
        assert!(queue.reduce(update(remaining), sub, 0).effects.is_empty());
        let last = queue.reduce(update(tracks(1)), sub, 0);
        if circle {
            assert_eq!(queue.current(), Some(0));
            assert!(last.effects.contains(&Effect::Bind));
        } else {
            assert_eq!(queue.current(), None);
            assert!(last.effects.contains(&Effect::Notify(Notice::Completed)));
        }
    }
}

#[test]
fn pending_row_selection_holds_track_end_until_resolved() {
    let mut queue = Playback::new(Kind::Music, 1.0, 1.0);
    let _ = queue.reduce(Event::Start, None, 0);
    let sub = queue.subscription();
    let initial = queue.reduce(
        Event::Playlist { tracks: tracks(2), preferred: Some(1), updated: false, selecting: false },
        sub,
        0,
    );
    let _ = authorize_latest(&mut queue, &initial.effects, true);
    let _ = queue.reduce(Event::BeginPending, None, 0);
    let held = queue.reduce(Event::Ended, queue.session(), 0);
    assert!(held.accepted);
    assert!(held.effects.is_empty());
    let fallback = queue.reduce(Event::ResolvePendingFailed, None, 0);
    assert!(fallback.accepted);
    assert!(fallback.effects.contains(&Effect::Advance(0)));
}

#[test]
fn a_failed_player_waits_for_the_requested_row() {
    for found in [true, false] {
        let mut queue = make_queue(2, Kind::Music, 1);
        queue.reduce(Event::Order(OrderState::Normal), None, 0);
        queue.reduce(Event::CycleRepeat { one_first: true }, None, 0);
        let session = queue.session().unwrap();
        queue.reduce(Event::Authorized { token: session, allowed: true, initial: None }, Some(session), 0);
        queue.reduce(Event::BeginPending, None, 0);
        let mut failure = Vec::new();
        put_u64(&mut failure, session);
        put_u64(&mut failure, 0);
        failure.push(16);
        for value in [10., 60., 0., 0., 5., 1.] {
            put_f64(&mut failure, value);
        }
        put_f32(&mut failure, 1.);
        put_u64(&mut failure, 0);
        failure.extend([PlaybackStatus::Paused.to_u8(), 1]);
        for _ in 0..2 {
            let reply = step_playback(&mut queue, &failure).unwrap();
            assert_eq!(reply[4] & 16, 0);
            assert_eq!(queue.session(), Some(session));
        }
        assert!(queue.reduce(Event::Ended, Some(session), 0).effects.is_empty());
        if found {
            let selected = Event::Playlist { tracks: tracks(3), preferred: Some(2), updated: false, selecting: true };
            assert!(queue.reduce(selected, queue.subscription(), 0).effects.contains(&Effect::Bind));
            assert_eq!(queue.current(), Some(2));
            assert_eq!(step_playback(&mut queue, &failure).unwrap()[0], 0);
        } else {
            let fallback = queue.reduce(Event::ResolvePendingFailed, None, 0);
            assert!(fallback.effects.contains(&Effect::Advance(0)));
        }
        assert!(queue.reduce(Event::ResolvePendingFailed, None, 0).effects.is_empty());
    }
}

#[test]
fn an_empty_voice_message_does_not_block_the_queue_or_repeat() {
    let paused = status(0.0, 0.0, 0.0, 1.0, PlaybackStatus::Paused);
    let mut failed = paused;
    failed.is_failed = true;

    let make_voice = || {
        let mut queue = make_queue(2, Kind::Voice, 1);
        let session = queue.session().unwrap();
        let _ = queue.reduce(
            Event::Authorized { token: session, allowed: true, initial: Some(paused) },
            Some(session),
            0,
        );
        let _ = queue.reduce(Event::Status(paused), Some(session), 0);
        assert_eq!(queue.status(), Status::Playing);
        assert_eq!(queue.session(), Some(session));
        (queue, session)
    };

    for one_first in [true, false] {
        let (mut repeating, session) = make_voice();
        let _ = repeating.reduce(Event::CycleRepeat { one_first }, None, 0);
        let first = repeating.reduce(Event::Status(failed), Some(session), 0);
        assert!(first.accepted);
        assert!(first.effects.contains(&Effect::Advance(0)));
        assert_eq!(repeating.status(), Status::Stopped);
        assert!(!repeating.reduce(Event::Status(failed), Some(session), 0).accepted);

        let _ = repeating.reduce(Event::Select(0), None, 0);
        let next_session = repeating.session().unwrap();
        let _ = repeating.reduce(
            Event::Authorized { token: next_session, allowed: true, initial: Some(paused) },
            Some(next_session),
            0,
        );
        let last = repeating.reduce(Event::Status(failed), Some(next_session), 0);
        assert!(last.accepted);
        assert!(last.effects.contains(&Effect::Finish));
        assert!(!last.effects.iter().any(|e| matches!(e, Effect::Advance(_))));
    }

    let (mut queue, session) = make_voice();
    let _ = queue.reduce(Event::Pause, None, 0);
    let after_pause = queue.reduce(Event::Status(failed), Some(session), 0);
    assert!(after_pause.accepted);
    assert!(after_pause.effects.contains(&Effect::Finish));
    assert!(!after_pause.effects.iter().any(|e| matches!(e, Effect::Advance(_))));
}

#[test]
fn wire_open_and_step_round_trip() {
    let mut open_bytes = vec![0u8];
    put_f64(&mut open_bytes, 1.5);
    put_f32(&mut open_bytes, 0.75);
    let mut playback = decode_open(&open_bytes).unwrap();
    assert_eq!(playback.base_rate(), 1.5);
    assert_eq!(playback.volume(), 0.75);

    let mut start = Vec::new();
    put_u64(&mut start, 0);
    put_u64(&mut start, 0);
    start.push(0);
    let reply = step_playback(&mut playback, &start).unwrap();
    assert_eq!(reply[0], 1);
    assert_eq!(playback.subscription(), Some(1));

    let mut playlist = Vec::new();
    put_u64(&mut playlist, 1);
    put_u64(&mut playlist, 0);
    playlist.push(2);
    playlist.push(1);
    put_u32(&mut playlist, 0);
    put_u32(&mut playlist, 2);
    put_u64(&mut playlist, 10);
    put_u64(&mut playlist, 100);
    put_u64(&mut playlist, 20);
    put_u64(&mut playlist, 200);
    let reply = step_playback(&mut playback, &playlist).unwrap();
    assert_eq!(reply[0], 1);
    assert_eq!(playback.current(), Some(0));

    let mut fetched = Vec::new();
    put_u64(&mut fetched, playback.session().unwrap());
    put_u64(&mut fetched, 0);
    fetched.push(19);
    let reply = step_playback(&mut playback, &fetched).unwrap();
    assert_eq!(reply[0], 1);

    let mut fetching = Vec::new();
    put_u64(&mut fetching, playback.session().unwrap());
    put_u64(&mut fetching, 0);
    fetching.push(18);
    put_f32(&mut fetching, 0.25);
    let _ = step_playback(&mut playback, &fetching).unwrap();
    assert_eq!(
        playback.reduce(Event::Fetching(0.25), playback.session(), 0).effects,
        vec![Effect::Display(DisplayState::Fetching(0.25))]
    );

    let still_opening = playback.reduce(Event::SelectOrToggle { index: 0, has_song: true }, None, 0);
    assert!(still_opening.accepted);
    assert!(still_opening.effects.is_empty());

    let switch_track = playback.reduce(Event::SelectOrToggle { index: 1, has_song: true }, None, 0);
    assert!(switch_track.accepted);
    assert_eq!(playback.current(), Some(1));
    let session = playback.session().unwrap();
    let _ = playback.reduce(Event::Authorized { token: session, allowed: true, initial: None }, Some(session), 0);
    assert_eq!(playback.status(), Status::Playing);
    let toggled_pause = playback.reduce(Event::SelectOrToggle { index: 1, has_song: true }, None, 0);
    assert!(toggled_pause.accepted);
    assert_eq!(playback.status(), Status::Paused);
}

#[test]
fn a_first_list_with_a_stale_preferred_index_starts_inside_the_list() {
    for (kind, expected) in [(Kind::Music, 0), (Kind::Voice, 0), (Kind::Profile, 1)] {
        let mut queue = Playback::new(kind, 1.0, 1.0);
        let _ = queue.reduce(Event::Start, None, 0);
        let sub = queue.subscription();
        let update = |preferred| Event::Playlist { tracks: tracks(2), preferred, updated: false, selecting: false };
        let _ = queue.reduce(update(Some(5)), sub, 0);
        assert_eq!(queue.current(), Some(expected), "{kind:?}");
        let _ = queue.reduce(Event::Order(OrderState::Random), None, 0);
        let _ = queue.reduce(Event::Step { forward: true }, None, 0);
        let _ = queue.reduce(update(None), sub, 0);
    }
}
