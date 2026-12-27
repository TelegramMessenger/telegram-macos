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

fn full() -> Call {
    let caps = Capabilities::from_names(&["actions", "inline-reply", "body"]);
    Call::new(
        Request { reply: Some(Reply { title: "Reply", placeholder: "", submit: "Send" }), ..Request::default() },
        caps,
    )
}

#[test]
fn conflicting_banner_leaves_the_ticket_pending() {
    let mut store = Store::default();
    for account in [1, 2] {
        store.post(Key { account: Some(account), identifier: 1 }, full()).unwrap();
    }
    store.acknowledge(1, 5).unwrap();
    assert_eq!(store.acknowledge(2, 5), Err(Refusal::ConflictingBanner));
    assert_eq!(store.pending(), [2]);
    assert_eq!(store.delivered(), [1]);
    store.acknowledge(2, 6).unwrap();
    assert_eq!(store.delivered(), [1, 2]);
}

#[test]
fn early_response_is_for_one_ticket_only() {
    let mut store = Store::default();
    let key = Key { account: None, identifier: 1 };
    store.post(key, full()).unwrap();
    store.replied(10, "👩‍💻");
    store.replied(10, "second");
    let u = store.acknowledge(1, 10).unwrap();
    assert_eq!(u.events, [Event::Delivered(1), Event::Response(1, Response::Replied("👩‍💻".into()))]);
    assert_eq!(u.commands, [Command::Close(10)]);
    store.post(key, full()).unwrap();
    assert_eq!(store.acknowledge(2, 10).unwrap().events, [Event::Delivered(2)]);
}

#[test]
fn replacement_failure_restores_earlier_banner() {
    let mut store = Store::default();
    let key = Key { account: None, identifier: 1 };
    store.post(key, full()).unwrap();
    store.post(key, full()).unwrap();
    assert_eq!(store.acknowledge(1, 20).unwrap(), Update::default());
    assert_eq!(store.fail(2).events, [Event::Delivered(1)]);
    assert_eq!(store.delivered(), [1]);
}

#[test]
fn old_banner_ids_are_reusable_after_replacement_and_removal() {
    let mut store = Store::default();
    let first = Key { account: Some(1), identifier: 1 };
    let second = Key { account: Some(2), identifier: 1 };
    store.post(first, full()).unwrap();
    store.acknowledge(1, 10).unwrap();
    store.post(first, full()).unwrap();
    store.acknowledge(2, 20).unwrap();
    store.closed(10);
    assert_eq!(store.delivered(), [2]);

    store.post(second, full()).unwrap();
    store.acknowledge(3, 10).unwrap();
    assert_eq!(store.remove_delivered(&[1]).commands, [Command::Close(20), Command::Close(10)]);
    store.post(first, full()).unwrap();
    store.acknowledge(4, 10).unwrap();
    store.post(second, full()).unwrap();
    store.acknowledge(5, 20).unwrap();
    assert_eq!(store.invoked(10, "default").events, [Event::Response(4, Response::Opened)]);
    assert_eq!(store.delivered(), [5]);
    store.server_lost();
    store.post(first, full()).unwrap();
    store.acknowledge(6, 20).unwrap();
    assert_eq!(store.delivered(), [6]);
}
