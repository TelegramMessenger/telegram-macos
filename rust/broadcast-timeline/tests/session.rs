mod replay;

use telegram_broadcast_timeline::{
    BitrateKey, Mode, NetworkState, Quality,
    player::{EDGE, Event as Told, Look, Order as Asked},
    session::Session,
    steps::{Event, Order},
};

const SPEED: f64 = 20_000_000.0;
const NEWEST_MS: i64 = 100_000;

#[derive(Default)]
struct Call {
    session: Session,
    now: f64,
}

impl Call {
    fn playing() -> Self {
        let mut call = Self::default();
        call.hears(Event::Open);
        call.mode(Mode::Broadcast);
        call
    }

    fn step(&mut self, event: Event) -> Order {
        self.session.step(event, Look { now: self.now, network: 0, estimate: Some(SPEED), answer: 0.0 })
    }

    fn rest(&mut self) -> Vec<Order> {
        let go_on = Event::Player { play: 0, event: Told::Continue { quality: None } };
        std::iter::from_fn(|| Some(self.step(go_on.clone())).filter(|order| *order != Order::Rest)).collect()
    }

    fn hears(&mut self, event: Event) -> Vec<Order> {
        let first = self.step(event);
        if first == Order::Rest {
            return Vec::new();
        }
        let mut orders = vec![first];
        orders.append(&mut self.rest());
        orders
    }

    fn mode(&mut self, mode: Mode) -> Vec<Order> {
        self.hears(Event::Mode { mode, keeps: false })
    }

    fn leaves(&mut self, mode: Mode, keeps: bool) -> (Vec<bool>, Option<(bool, bool, Mode)>) {
        said(&self.hears(Event::Mode { mode, keeps }))
    }

    fn rtc(&mut self, is_connected: bool) -> (Vec<bool>, Option<(bool, bool, Mode)>) {
        said(&self.hears(Event::Rtc { is_connected }))
    }

    fn tick(&mut self) -> (Vec<bool>, Option<(bool, bool, Mode)>) {
        let orders = self.player(0, Told::Timer { id: 0 });
        assert_eq!(orders.last(), Some(&Order::Player { play: 0, order: Asked::Wait { id: 0, seconds: 0.5 } }));
        said(&orders)
    }

    fn player(&mut self, play: u32, event: Told) -> Vec<Order> {
        self.hears(Event::Player { play, event })
    }

    fn edge(&mut self, play: u32) -> Vec<u64> {
        loads(&self.player(play, Told::Edge { reported_ms: Some(NEWEST_MS) }))
    }

    fn channel(&mut self) {
        self.player(0, Told::Name { place: 0 });
        self.player(0, Told::Channel { name: 0, min: Quality::Thumbnail, max: Quality::Thumbnail });
        self.player(0, Told::Channels);
    }
}

const KEEPS: bool = true;

fn said(orders: &[Order]) -> (Vec<bool>, Option<(bool, bool, Mode)>) {
    let playing = orders.iter().filter_map(|order| match order {
        Order::Playing { is_playing } => Some(*is_playing),
        _ => None,
    });
    let state = orders.iter().find_map(|order| match order {
        Order::State(state) => Some((state.is_connected, state.is_transitioning_from_broadcast_to_rtc, state.mode)),
        _ => None,
    });
    (playing.collect(), state)
}

fn loads(orders: &[Order]) -> Vec<u64> {
    let load = |order: &Order| match order {
        Order::Player { order: Asked::Load { id, .. }, .. } => Some(*id),
        _ => None,
    };
    orders.iter().filter_map(load).collect()
}

fn video(order: &Order) -> Option<usize> {
    match order {
        Order::Player { order: Asked::Part { name, .. }, .. } => *name,
        _ => None,
    }
}

fn loaded(id: u64) -> Told {
    Told::Loaded { id, bytes: 8_000, charged: 0.01, audio_duration_ms: Some(1_000) }
}

#[test]
fn a_listener_answers_as_the_swift_of_the_app() {
    let (count, different) = replay::replay(include_str!("session.txt"));
    assert_eq!((count, different), (63, Vec::new()));
}

#[test]
fn an_answer_to_the_last_play_says_nothing_to_the_next_one() {
    let mut call = Call::playing();
    let old = call.edge(0);
    call.mode(Mode::None);
    assert_eq!(call.player(0, loaded(old[0])), []);
    call.mode(Mode::Broadcast);
    for event in [
        Told::Edge { reported_ms: Some(NEWEST_MS) },
        Told::Timer { id: 3 },
        loaded(old[0]),
        Told::NotReady { id: old[0] },
        Told::Resync { id: old[0], server_time: 200.0 },
        Told::Rejoin { id: old[0] },
    ] {
        assert_eq!(call.player(0, event.clone()), [], "{event:?}");
    }
    let new = call.edge(1);
    assert_eq!(new, old);
    assert_eq!(call.player(0, loaded(old[0])), []);
    assert_eq!(call.player(1, loaded(new[0]))[0], Order::Keep);
}

#[test]
fn the_speakers_of_a_late_answer_go_away_with_it() {
    let asks_video = |has_late_answer: bool| {
        let mut call = Call::playing();
        let old = call.edge(0);
        call.mode(Mode::None);
        call.channel();
        call.mode(Mode::Broadcast);
        let new = call.edge(1);
        call.player(0, Told::Speaker { name: 0, channel: 1 });
        if has_late_answer {
            call.player(0, loaded(old[0]));
        }
        let asks = |order: &Order| matches!(order, Order::Player { order: Asked::Load { part, .. }, .. } if part.level != BitrateKey::Audio);
        call.player(1, loaded(new[0])).iter().any(asks)
    };
    assert!(asks_video(false));
    assert!(!asks_video(true));
}

#[test]
fn a_play_shows_only_the_channels_told_since_the_last_one() {
    for (is_told_again, videos) in [(true, 1), (false, 0)] {
        let mut call = Call::playing();
        call.channel();
        call.mode(Mode::None);
        call.player(0, Told::Name { place: 0 });
        if is_told_again {
            call.player(0, Told::Channel { name: 0, min: Quality::Thumbnail, max: Quality::Thumbnail });
            call.player(0, Told::Channels);
        }
        call.mode(Mode::Broadcast);
        let sounds = call.edge(1);
        call.player(1, Told::Speaker { name: 0, channel: 1 });
        let orders = call.player(1, loaded(sounds[0]));
        let asked = orders.iter().filter(
            |order| matches!(order, Order::Player { order: Asked::Load { part, .. }, .. } if part.channel == 1),
        );
        assert_eq!(asked.count(), videos);
    }
}

#[test]
fn a_part_is_kept_before_it_is_given() {
    let mut call = Call::playing();
    let parts = call.edge(0);
    let orders = call.player(0, loaded(parts[0]));
    let place = |wanted: &dyn Fn(&Order) -> bool| orders.iter().position(wanted);
    assert_eq!(place(&|order| *order == Order::Keep), Some(0));
    assert!(place(&|order| matches!(order, Order::Player { order: Asked::Deliver, .. })) > Some(0));
    assert_eq!(orders.iter().filter(|order| **order == Order::Keep).count(), 1);
}

#[test]
fn a_play_ends_with_its_own_cancels_then_the_parts_go_then_the_state_comes() {
    let mut call = Call::playing();
    let parts = call.edge(0);
    let orders = call.mode(Mode::None);
    assert_eq!(orders[0], Order::Playing { is_playing: false });
    let clear = orders.iter().position(|order| *order == Order::Clear).expect("the parts go");
    let state = NetworkState { mode: Mode::None, ..NetworkState::default() };
    assert_eq!(orders[clear + 1..], [Order::State(state)]);
    for id in parts {
        assert!(orders[1..clear].contains(&Order::Player { play: 0, order: Asked::Cancel { id } }));
    }
}

#[test]
fn a_change_from_inside_an_order_leaves_one_state_to_tell() {
    let mut call = Call::default();
    call.hears(Event::Open);
    assert_eq!(call.step(Event::Mode { mode: Mode::Broadcast, keeps: false }), Order::Playing { is_playing: true });
    let orders = call.mode(Mode::Rtc);
    assert_eq!(orders[0], Order::Playing { is_playing: false });
    let states: Vec<_> = orders.iter().filter(|order| matches!(order, Order::State(_))).collect();
    assert_eq!(states, [&Order::State(NetworkState { mode: Mode::Rtc, ..NetworkState::default() })]);
    assert!(!orders.iter().any(|order| matches!(order, Order::Player { order: Asked::AskEdge, .. })));
    assert_eq!(call.rest(), []);
}

#[test]
fn nothing_is_asked_or_told_after_the_stop() {
    let mut call = Call::playing();
    let parts = call.edge(0);
    let orders = call.hears(Event::Stop);
    assert_eq!(orders[0], Order::Player { play: 0, order: Asked::Cancel { id: 0 } });
    assert_eq!(orders.last(), Some(&Order::Clear));
    for event in [
        Event::Mode { mode: Mode::Rtc, keeps: false },
        Event::Rtc { is_connected: true },
        Event::Mode { mode: Mode::Broadcast, keeps: false },
        Event::Player { play: 0, event: Told::Timer { id: 0 } },
        Event::Player { play: 0, event: loaded(parts[0]) },
        Event::Stop,
    ] {
        assert_eq!(call.hears(event.clone()), [], "{event:?}");
    }
}

#[test]
fn a_stop_from_inside_an_order_keeps_the_state_to_itself() {
    let mut call = Call::default();
    call.hears(Event::Open);
    assert_eq!(call.step(Event::Mode { mode: Mode::Broadcast, keeps: false }), Order::Playing { is_playing: true });
    let orders = call.hears(Event::Stop);
    assert!(orders.contains(&Order::Playing { is_playing: false }));
    assert!(!orders.iter().any(|order| matches!(order, Order::State(_))), "{orders:?}");
}

#[test]
fn a_play_that_ended_waits_for_no_join() {
    let mut call = Call::playing();
    let parts = call.edge(0);
    call.hears(Event::Mode { mode: Mode::None, keeps: true });
    assert!(call.player(0, Told::Rejoin { id: parts[0] }).contains(&Order::Player { play: 0, order: Asked::Rejoin }));
    assert!(call.hears(Event::Rtc { is_connected: true }).contains(&Order::Clear));
    call.mode(Mode::Rtc);
    assert_eq!(call.leaves(Mode::None, false).1, Some((false, false, Mode::None)));
    call.mode(Mode::Broadcast);
    let orders = call.mode(Mode::None);
    assert_eq!(orders[0], Order::Playing { is_playing: false });
}

#[test]
fn every_play_gives_the_videos_in_the_order_of_their_names() {
    let mut call = Call::default();
    call.hears(Event::Open);
    call.now = 1.0;
    for (play, places, order) in [(0, [0, 0], [1, 0]), (1, [0, 1], [0, 1])] {
        for (name, place) in places.into_iter().enumerate() {
            call.player(0, Told::Name { place });
            call.player(0, Told::Channel { name, min: Quality::Thumbnail, max: Quality::Thumbnail });
        }
        call.player(0, Told::Channels);
        call.mode(Mode::Broadcast);
        let mut asked = call.edge(play);
        let mut orders = Vec::new();
        while orders.iter().filter_map(video).count() < 2 {
            for name in 0..2 {
                call.player(play, Told::Speaker { name, channel: 1 });
            }
            orders = call.player(play, loaded(asked.remove(0)));
            asked.extend(loads(&orders));
        }
        assert_eq!(orders.iter().filter_map(video).collect::<Vec<_>>(), order, "play {play}");
        call.mode(Mode::None);
    }
}

#[test]
fn only_the_session_starts_and_stops_the_player() {
    let mut call = Call::default();
    assert_eq!(call.player(0, Told::Start), []);
    call.hears(Event::Open);
    call.mode(Mode::Broadcast);
    assert!(!call.edge(0).is_empty());
    for event in [Told::Stop, Told::Rejoined, Told::Playback { position_ms: 0, is_playing: true }] {
        assert_eq!(call.player(0, event.clone()), [], "{event:?}");
    }
    for event in [
        Event::Joined,
        Event::Playback { seconds: 97.0, is_playing: true },
        Event::Read { id: 1, is_film: true, sound: None },
    ] {
        assert_eq!(call.hears(event.clone()), [], "{event:?}");
    }
}

#[test]
fn a_stop_from_inside_the_tick_sets_no_other_tick() {
    let mut call = Call::default();
    call.hears(Event::Open);
    call.hears(Event::Mode { mode: Mode::Broadcast, keeps: false });
    call.now = 60.0;
    let first = call.step(Event::Player { play: 0, event: Told::Timer { id: 0 } });
    assert!(matches!(first, Order::State(_)), "{first:?}");
    let orders = call.hears(Event::Stop);
    assert!(!orders.iter().any(|order| matches!(order, Order::Player { order: Asked::Wait { .. }, .. })), "{orders:?}");
}

#[test]
fn a_listener_plays_until_the_call_is_connected() {
    let mut call = Call::default();
    assert_eq!(call.hears(Event::Open), [Order::Player { play: 0, order: Asked::Wait { id: 0, seconds: 0.0 } }]);
    assert_eq!(call.leaves(Mode::Broadcast, false), (vec![true], Some((false, false, Mode::Broadcast))));
    assert_eq!(call.tick(), (vec![], Some((true, false, Mode::Broadcast))));
    assert_eq!(call.leaves(Mode::None, KEEPS), (vec![], Some((true, true, Mode::None))));
    assert_eq!(call.leaves(Mode::Rtc, false), (vec![], Some((true, true, Mode::Rtc))));
    assert_eq!(call.rtc(false), (vec![], None));
    assert_eq!(call.tick(), (vec![], None));
    assert_eq!(call.rtc(true), (vec![false], Some((true, false, Mode::Rtc))));
}

#[test]
fn a_kept_listener_is_connected_by_the_first_tick() {
    let mut call = Call::playing();
    call.leaves(Mode::None, KEEPS);
    assert_eq!(call.leaves(Mode::Rtc, false), (vec![], Some((false, false, Mode::Rtc))));
    assert_eq!(call.tick(), (vec![], Some((true, true, Mode::Rtc))));
}

#[test]
fn losing_the_connection_ends_the_handoff() {
    let mut call = Call::default();
    call.hears(Event::Open);
    call.rtc(true);
    call.mode(Mode::Broadcast);
    call.tick();
    assert_eq!(call.leaves(Mode::Rtc, KEEPS), (vec![], Some((true, true, Mode::Rtc))));
    assert_eq!(call.rtc(false), (vec![false], Some((false, false, Mode::Rtc))));
}

#[test]
fn a_kept_broadcast_ends_with_the_connection_even_after_coming_back() {
    let mut call = Call::default();
    call.hears(Event::Open);
    call.rtc(true);
    call.mode(Mode::Broadcast);
    call.tick();
    call.leaves(Mode::None, KEEPS);
    assert_eq!(call.leaves(Mode::Broadcast, false), (vec![], Some((false, false, Mode::Broadcast))));
    assert_eq!(call.tick(), (vec![], Some((true, false, Mode::Broadcast))));
    assert_eq!(call.rtc(false).0, [false]);
}

#[test]
fn leaving_without_keep_stops_at_once() {
    let mut call = Call::playing();
    call.tick();
    assert_eq!(call.leaves(Mode::Rtc, false), (vec![false], Some((false, false, Mode::Rtc))));
    assert_eq!(said(&call.hears(Event::Stop)), (vec![], None));
    assert_eq!(call.rtc(true), (vec![], None));
}

#[test]
fn the_ends_of_the_time_are_only_far_away() {
    for reported_ms in [i64::MAX, i64::MIN, i64::MAX - 999, i64::MIN + 999, 0, -1] {
        for server_time in [f64::MAX, f64::MIN, f64::INFINITY, f64::NAN, 9.3e15, -9.3e15] {
            let mut call = Call::playing();
            call.channel();
            let edge = Told::Edge { reported_ms: Some(reported_ms) };
            let mut asked = loads(&call.player(0, edge.clone()));
            for _ in 0..40 {
                call.now += 0.5;
                let mut orders = call.player(0, Told::Speaker { name: 0, channel: i32::MAX });
                match asked.pop() {
                    Some(id) if id % 3 == 0 => orders.extend(call.player(0, Told::Resync { id, server_time })),
                    Some(id) => {
                        let bytes = if id % 2 == 0 { i64::MAX } else { i64::MIN };
                        let audio_duration_ms = Some(reported_ms);
                        orders.extend(call.player(0, Told::Loaded { id, bytes, charged: 0.0, audio_duration_ms }));
                    }
                    None => orders.extend(call.player(0, edge.clone())),
                }
                for id in EDGE..6 {
                    orders.extend(call.player(0, Told::Timer { id }));
                }
                asked.extend(loads(&orders));
            }
            assert!(call.hears(Event::Stop).contains(&Order::Clear));
        }
    }
}

fn rejoining() -> Call {
    let mut call = Call::playing();
    let asked = call.edge(0);
    assert!(!asked.is_empty());
    let orders = call.player(0, Told::Rejoin { id: asked[0] });
    assert!(orders.iter().any(|order| matches!(order, Order::Player { order: Asked::Rejoin, .. })), "{orders:?}");
    call
}

#[test]
fn a_listener_loads_again_whatever_was_asked_during_the_new_join() {
    for modes in [
        vec![(Mode::None, false)],
        vec![(Mode::None, false), (Mode::None, KEEPS)],
        vec![(Mode::None, KEEPS)],
        vec![(Mode::None, KEEPS), (Mode::None, false)],
        vec![(Mode::None, KEEPS), (Mode::Rtc, false), (Mode::None, false)],
    ] {
        let mut call = rejoining();
        for (mode, keeps) in &modes {
            call.leaves(*mode, *keeps);
        }
        assert!(!loads(&call.mode(Mode::Broadcast)).is_empty(), "silent after {modes:?}");
        assert_eq!(call.tick().1, Some((true, false, Mode::Broadcast)), "{modes:?}");
    }
}
