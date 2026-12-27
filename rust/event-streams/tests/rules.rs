use telegram_event_streams::*;

#[test]
fn limits_need_usable_numbers() {
    let limits = |streams, minute, burst, rate, window, bytes| Limits::new(streams, minute, burst, rate, window, bytes);
    assert_eq!(limits(6, 120, 8, 4.0, 0.25, 65536), Some(Limits::STANDARD));
    assert_eq!(limits(12, 600, 24, 20.0, 0.1, 262144), Some(Limits::APP));
    for refused in [
        limits(0, 1, 1, 1.0, 0.0, 1),
        limits(1, 0, 1, 1.0, 0.0, 1),
        limits(1, 1, 0, 1.0, 0.0, 1),
        limits(1, 1, 1, 0.0, 0.0, 1),
        limits(1, 1, 1, f64::INFINITY, 0.0, 1),
        limits(1, 1, 1, f64::NAN, 0.0, 1),
        limits(1, 1, 1, 1.0, -0.1, 1),
        limits(1, 1, 1, 1.0, f64::NAN, 1),
        limits(1, 1, 1, 1.0, 0.0, 0),
    ] {
        assert_eq!(refused, None);
    }
}

#[test]
fn joined_events_name_each_message_once_and_stop_at_200() {
    let ids: Vec<String> = (0..300).map(|id| format!("message {id}")).collect();
    let (waiting, incoming) = (ids[..150].iter().map(String::as_str), ids[100..].iter().map(String::as_str));
    assert_eq!(joined_ids(waiting, incoming), ids[..200]);
    assert_eq!(joined_ids(["caf\u{e9}", "a"], ["a", "cafe\u{301}", "b"]), ["caf\u{e9}", "a", "b"]);
}

struct OneAtOnce(bool);

impl Rate for OneAtOnce {
    fn new(_: &Limits, _: f64) -> OneAtOnce {
        OneAtOnce(true)
    }

    fn delay(&mut self, now: f64) -> Option<f64> {
        let is_free = std::mem::replace(&mut self.0, false) || now >= 50.0 || now.is_nan();
        (!is_free).then_some(0.5)
    }
}

struct OpenHost;

impl Host for OpenHost {
    fn hides(&self, _: Peer) -> bool {
        false
    }

    fn hides_payload(&self) -> bool {
        false
    }

    fn payload_size(&self, _: usize) -> Option<usize> {
        Some(1)
    }

    fn contains(&self, text: &str, query: &str) -> bool {
        text.contains(query)
    }
}

fn open(events_per_minute: usize) -> (Bus<OneAtOnce>, StreamId) {
    let mut bus = Bus::new(false);
    let limits = Limits::new(1, events_per_minute, 1, 1.0, 0.25, 100).expect("limits");
    match bus.subscribe("plugin", Kind::Edit, Filter::default(), limits, 0.0, &OpenHost) {
        Subscribed::Open { stream, is_suspended: false } => (bus, stream),
        other => panic!("{other:?}"),
    }
}

fn publish(bus: &mut Bus<OneAtOnce>, now: f64) -> Publication {
    bus.publish(&Event::new(Kind::Edit), None, now, &OpenHost)
}

#[test]
fn a_change_to_private_drops_what_waits_and_is_told_once() {
    let (mut bus, stream) = open(9);
    assert_eq!(publish(&mut bus, 0.0).ready, [stream]);
    assert_eq!(publish(&mut bus, 1.0).waiting, [Waiting { stream, generation: 1, delay: 0.5 }]);
    assert_eq!(bus.visibility_changed(true), Some(Suspension { revision: 1, streams: vec![stream] }));
    assert_eq!(bus.visibility_changed(true), None);
    assert_eq!(bus.visibility_changed(false), None);
    assert_eq!(bus.flush(stream, None, 60.0), Flush::NothingWaits);
}

#[test]
fn a_late_timer_of_an_older_wait_does_nothing() {
    let (mut bus, stream) = open(9);
    publish(&mut bus, 0.0);
    publish(&mut bus, 1.0);
    assert_eq!(bus.flush(stream, Some(1), 2.0), Flush::Dropped);
    assert_eq!(publish(&mut bus, 3.0).waiting[0].generation, 2);
    assert_eq!(bus.flush(stream, Some(1), 60.0), Flush::NothingWaits);
    assert_eq!(bus.flush(stream, Some(2), 60.0), Flush::Ready { sequence: 1, count: 1 });
}

#[test]
fn the_count_of_joined_events_stops_at_the_limit_of_a_minute() {
    let (mut bus, stream) = open(3);
    publish(&mut bus, 0.0);
    for _ in 0..6 {
        publish(&mut bus, 1.0);
    }
    assert_eq!(bus.flush(stream, None, 70.0), Flush::Ready { sequence: 1, count: 3 });
}

#[test]
fn an_event_counts_for_exactly_sixty_seconds() {
    for (now, is_ready) in [(59.9, false), (60.0, true), (f64::NAN, false)] {
        let (mut bus, _) = open(1);
        assert_eq!(publish(&mut bus, 0.0).ready.len(), 1);
        assert_eq!(publish(&mut bus, now).ready.len(), usize::from(is_ready), "{now}");
        assert_eq!(bus.counters().dropped_budget, u64::from(!is_ready), "{now}");
    }
}

#[test]
fn secret_chats_never_reach_a_plugin() {
    let peer = |namespace| Peer { namespace, id: 1 };
    let message = |chat, namespace| Some(Message { peer: peer(chat), namespace, id: 1 });
    let event = Event::new(Kind::Edit);
    for hidden in [
        Event { peer: Some(peer(3)), ..event },
        Event { message: message(3, 0), ..event },
        Event { message: message(0, 2), ..event },
    ] {
        let (mut bus, _) = open(9);
        assert!(bus.publish(&hidden, None, 0.0, &OpenHost).ready.is_empty());
        assert_eq!(bus.counters().dropped_hidden, 1);
    }
}

#[test]
fn filters_count_characters_and_compare_text_as_people_read_it() {
    let matches = |filter: &Filter, event: &Event| filter.matches(event, |text, query| text.contains(query));
    let message = |text| Event { text: Some(text), ..Event::new(Kind::NewMessage) };
    let long = Filter { min_length: 2, ..Filter::default() };
    assert!(!matches(&long, &message("\u{1f468}\u{200d}\u{1f469}\u{200d}\u{1f467}")));
    assert!(!matches(&long, &message("e\u{301}")));
    assert!(!matches(&long, &message("\r\n")));
    assert!(matches(&long, &message("e\u{301}a")));
    let written = Filter { selection: Selection::Text, ..Filter::default() };
    assert!(!matches(&written, &message("")));
    assert!(matches(&written, &message("a")));
    let folder = Filter { folder: Some("caf\u{e9}".to_string()), ..Filter::default() };
    let changed = |folder| Event { folder: Some(folder), ..Event::new(Kind::ChatListChange) };
    assert!(matches(&folder, &changed("cafe\u{301}")));
    assert!(!matches(&folder, &changed("cafe")));
}

#[test]
fn the_earliest_event_expires_first_after_the_clock_moves_back() {
    let (mut bus, stream) = open(3);
    for now in [100.0, 50.0, 80.0] {
        assert_eq!(publish(&mut bus, now).ready, [stream]);
    }
    for now in [110.0, 140.0, 160.0] {
        assert!(publish(&mut bus, now - 0.001).ready.is_empty());
        assert_eq!(publish(&mut bus, now).ready, [stream]);
    }
    assert_eq!(bus.counters().dropped_budget, 3);
}

#[test]
fn a_nan_timestamp_never_expires_or_blocks_the_expiry_of_other_events() {
    let (mut bus, stream) = open(2);
    for now in [f64::NAN, 50.0, 110.0, f64::INFINITY] {
        assert_eq!(publish(&mut bus, now).ready, [stream]);
    }
    assert!(publish(&mut bus, f64::INFINITY).ready.is_empty());
    assert_eq!(bus.counters().dropped_budget, 1);
}
