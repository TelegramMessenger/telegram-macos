#![forbid(unsafe_code)]
mod common;
use telegram_notification_store::*;

#[test]
fn recorded_calls_and_sequences() {
    let records = include_str!("swift.txt");
    for line in records.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
    assert_eq!(records.lines().count(), 400);
}

const FULL: &[Action] = &[Action::Open, Action::Reply];

#[test]
fn a_banner_that_is_given_twice_belongs_to_the_newest_message() {
    let [old, new] = [1, 2].map(|account| Key::new(Some(account), "m"));
    let mut store = Store::default();
    store.post(old.clone(), FULL).unwrap();
    store.acknowledge(1, 5);
    store.post(new.clone(), FULL).unwrap();
    assert_eq!(store.acknowledge(2, 5).events, [Event::Delivered(2)]);
    assert_eq!(store.delivered(), [2]);
    assert_eq!(store.held(), [(2, true)]);
    assert_eq!(store.replied(5, "Hi").events, [Event::Response(2, Response::Replied("Hi".into()))]);

    let mut store = Store::default();
    store.post(old.clone(), FULL).unwrap();
    store.acknowledge(1, 5);
    store.post(new.clone(), FULL).unwrap();
    store.post(old.clone(), FULL).unwrap();
    store.acknowledge(2, 5);
    assert_eq!((store.pending(), store.delivered()), (vec![3], vec![2]));
    assert_eq!(store.acknowledge(3, 6).commands, []);
    assert_eq!(store.delivered(), [2, 3]);
    assert_eq!(store.invoked(6, "default").events, [Event::Response(3, Response::Opened)]);

    let mut store = Store::default();
    for key in [&old, &old, &new] {
        store.post(key.clone(), FULL).unwrap();
    }
    store.acknowledge(1, 5);
    assert_eq!(store.acknowledge(3, 5).events, [Event::Delivered(3)]);
    assert_eq!(store.held(), [(2, true), (3, true)]);
    assert_eq!(store.fail(2), Update::default());
    assert_eq!((store.pending(), store.delivered()), (vec![], vec![3]));
}

#[test]
fn held_tickets_say_when_a_picture_is_no_longer_shown() {
    let key = Key::new(None, "e\u{301}");
    let mut store = Store::default();
    store.post(key, FULL).unwrap();
    store.post(Key::new(None, "\u{e9}"), FULL).unwrap();
    assert_eq!(store.held(), [(1, true), (2, true)]);
    store.acknowledge(1, 7);
    store.closed(7);
    assert_eq!(store.held(), [(1, false), (2, true)]);
    let copy = store.clone();
    assert_eq!(store.acknowledge(2, 8).superseded, [1]);
    assert_eq!((store.held(), copy.held()), (vec![(2, true)], vec![(1, false), (2, true)]));
}

#[test]
fn early_response_is_for_one_ticket_only() {
    let mut store = Store::default();
    let key = Key::new(None, "1");
    store.post(key.clone(), FULL).unwrap();
    store.replied(10, "👩‍💻");
    store.replied(10, "second");
    let u = store.acknowledge(1, 10);
    assert_eq!(u.events, [Event::Delivered(1), Event::Response(1, Response::Replied("👩‍💻".into()))]);
    assert_eq!(u.commands, [Command::Close(10)]);
    store.post(key.clone(), FULL).unwrap();
    assert_eq!(store.acknowledge(2, 10).events, [Event::Delivered(2)]);
}

#[test]
fn replacement_failure_restores_earlier_banner() {
    let mut store = Store::default();
    let key = Key::new(None, "1");
    store.post(key.clone(), FULL).unwrap();
    store.post(key.clone(), FULL).unwrap();
    assert_eq!(store.acknowledge(1, 20), Update::default());
    assert_eq!(store.fail(2).events, [Event::Delivered(1)]);
    assert_eq!(store.delivered(), [1]);
}

#[test]
fn replacing_and_removing_a_banner_releases_its_id_across_accounts() {
    let mut store = Store::default();
    let first = Key::new(Some(1), "e\u{301}");
    let second = Key::new(Some(2), "é");
    store.post(first.clone(), FULL).unwrap();
    store.acknowledge(1, 10);
    store.post(first.clone(), FULL).unwrap();
    store.acknowledge(2, 20);
    store.closed(10);
    assert_eq!(store.delivered(), [2]);

    store.post(second.clone(), FULL).unwrap();
    store.acknowledge(3, 10);
    assert_eq!(store.remove_delivered(&["é"]).commands, [Command::Close(20), Command::Close(10)]);
    store.post(first.clone(), FULL).unwrap();
    store.acknowledge(4, 10);
    store.post(second, FULL).unwrap();
    store.acknowledge(5, 20);
    assert_eq!(store.invoked(10, "default").events, [Event::Response(4, Response::Opened)]);
    assert_eq!(store.delivered(), [5]);
    store.server_lost();
    store.post(first, FULL).unwrap();
    store.acknowledge(6, 20);
    assert_eq!(store.delivered(), [6]);
}
