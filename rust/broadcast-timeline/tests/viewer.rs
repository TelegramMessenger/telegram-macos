mod replay;

use telegram_broadcast_timeline::{
    BitrateKey, Mode, Quality,
    player::{Event as Told, Look, Order as Asked},
    steps::{Event, Order},
    viewer::Viewer,
};

fn hears(viewer: &mut Viewer, event: Event) -> Vec<Order> {
    let look = Look { now: 100.0, ..Look::default() };
    let mut orders = vec![viewer.step(event, look)];
    while orders.last() != Some(&Order::Rest) {
        orders.push(viewer.step(Event::Player { play: 0, event: Told::Continue { quality: None } }, look));
    }
    orders.pop();
    orders
}

fn player(viewer: &mut Viewer, event: Told) -> Vec<Order> {
    hears(viewer, Event::Player { play: 0, event })
}

fn loads(orders: &[Order]) -> Vec<u64> {
    let load = |order: &Order| match order {
        Order::Player { order: Asked::Load { id, .. }, .. } => Some(*id),
        _ => None,
    };
    orders.iter().filter_map(load).collect()
}

fn loaded(id: u64) -> Told {
    Told::Loaded { id, bytes: 100_000, charged: 0.01, audio_duration_ms: None }
}

fn watching() -> (Viewer, Vec<Order>) {
    let mut viewer = Viewer::default();
    hears(&mut viewer, Event::Joined);
    let parts = loads(&player(&mut viewer, Told::Edge { reported_ms: Some(99_000) }));
    player(&mut viewer, loaded(parts[0]));
    let orders = player(&mut viewer, loaded(parts[1]));
    (viewer, orders)
}

#[test]
fn a_viewer_answers_as_the_swift_of_the_app() {
    let (count, different) = replay::replay(include_str!("viewer.txt"));
    assert_eq!((count, different), (59, Vec::new()));
}

#[test]
fn a_part_is_kept_before_it_is_given_to_the_reader() {
    let (_, orders) = watching();
    assert_eq!(orders[0], Order::Keep);
    let reads: Vec<_> = orders.iter().filter(|order| matches!(order, Order::Read { .. })).collect();
    assert_eq!(reads, [&Order::Read { id: 1 }, &Order::Read { id: 2 }]);
}

#[test]
fn a_film_that_nobody_waits_for_is_freed_once() {
    let (mut viewer, _) = watching();
    let read = |id, is_film| Event::Read { id, is_film, sound: None };
    assert_eq!(hears(&mut viewer, read(7, true)), [Order::Free { id: 7 }]);
    assert_eq!(hears(&mut viewer, read(7, false)), []);
    hears(&mut viewer, read(1, true));
    let orders = hears(&mut viewer, Event::Stop);
    assert_eq!(orders.iter().filter(|order| matches!(order, Order::Free { .. })).count(), 1);
    assert!(orders.contains(&Order::Free { id: 1 }));
    assert_eq!(hears(&mut viewer, read(2, true)), [Order::Free { id: 2 }]);
}

#[test]
fn a_stop_from_inside_an_order_is_the_last_word() {
    let (mut viewer, _) = watching();
    let look = Look { now: 101.0, ..Look::default() };
    let read = Event::Read { id: 1, is_film: true, sound: None };
    assert!(matches!(viewer.step(read, look), Order::Film { id: 1, .. }));
    let orders = hears(&mut viewer, Event::Stop);
    assert!(
        orders.iter().any(|order| matches!(order, Order::Player { order: Asked::Cancel { .. }, .. })),
        "{orders:?}"
    );

    let (mut viewer, _) = watching();
    hears(&mut viewer, Event::Read { id: 1, is_film: true, sound: None });
    assert_ne!(viewer.step(Event::Playback { seconds: 99.5, is_playing: true }, look), Order::Rest);
    let orders = hears(&mut viewer, Event::Stop);
    assert!(!orders.contains(&Order::Show), "{orders:?}");
    assert_eq!(orders.last(), Some(&Order::Free { id: 1 }));
}

#[test]
fn nothing_is_kept_after_the_stop() {
    let (mut viewer, _) = watching();
    hears(&mut viewer, Event::Stop);
    for event in [loaded(8), Told::Edge { reported_ms: Some(99_000) }, Told::Timer { id: 3 }] {
        assert_eq!(player(&mut viewer, event.clone()), [], "{event:?}");
    }
    assert_eq!(hears(&mut viewer, Event::Joined), []);
}

#[test]
fn the_answer_about_the_speed_reaches_the_player() {
    let (mut viewer, _) = watching();
    let look = Look { now: 100.1, estimate: Some(1_000_000.0), ..Look::default() };
    let mut order = viewer.step(Event::Playback { seconds: 97.0, is_playing: true }, look);
    while let Order::Player { order: Asked::Wait { id, .. }, .. } = order {
        order = viewer.step(Event::Player { play: 0, event: Told::Timer { id } }, look);
    }
    assert!(matches!(order, Order::Player { order: Asked::Slow(_), .. }), "{order:?}");
    let orders = player(&mut viewer, Told::Continue { quality: Some(Quality::Medium) });
    let asks = |order: &Order| matches!(order, Order::Player { order: Asked::Load { part, .. }, .. } if part.level == BitrateKey::Unified(Quality::Medium));
    assert!(orders.iter().any(asks), "{orders:?}");
}

#[test]
fn only_the_viewer_starts_and_stops_its_player() {
    let mut viewer = Viewer::default();
    for event in [
        Event::Open,
        Event::Mode { mode: Mode::Broadcast, keeps: false },
        Event::Rtc { is_connected: true },
        Event::Player { play: 0, event: Told::Start },
        Event::Player { play: 0, event: Told::Channels },
    ] {
        assert_eq!(hears(&mut viewer, event.clone()), [], "{event:?}");
    }
    let (mut viewer, _) = watching();
    for event in [Told::Stop, Told::Rejoined, Told::Playback { position_ms: 97_000, is_playing: true }] {
        assert_eq!(player(&mut viewer, event.clone()), [], "{event:?}");
    }
}
