#![forbid(unsafe_code)]

use telegram_widget_engine_messages::{Event, Input, Reply, ReplyKind, Viewport};

mod common;
use common::round_trip;

#[test]
fn widget_engine_wire_and_event() {
    let mut kinds = [0; 24];
    for line in include_str!("swift.txt").lines() {
        let (kind, hex) = line.split_once('|').unwrap();
        let kind = kind.parse::<u16>().unwrap();
        kinds[usize::from(kind)] += 1;
        let mut bytes: Vec<_> =
            (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        assert_eq!(round_trip(kind, &bytes).unwrap(), bytes);
        for end in 0..bytes.len() {
            assert_eq!(round_trip(kind, &bytes[..end]), None);
        }
        bytes.push(0);
        assert_eq!(round_trip(kind, &bytes), None);
    }
    assert_eq!(kinds[0], 180);
    assert_eq!(kinds[1..], [10; 23]);
}

#[test]
fn widget_engine_input() {
    let gesture = [5, 0, 0, 0, 2, b'{', b'}', 0, 0, 0, 0, 0, 0, 0, 3];
    assert_eq!(Input::decode(&gesture), Some(Input::ActivationEvent { json: "{}", gesture: 3 }));
    assert_eq!(Input::decode(&[12, 2]), None);
    assert_eq!(Input::decode(&[4, 0, 0, 0, 1, 255]), None);
    assert_eq!(Input::decode(&[4, 255, 255, 255, 255]), None);
    assert_eq!(Input::decode(&[5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), None);
    assert_eq!(Input::decode(&[10, 0, 0, 0, 0]), None);
    assert_eq!(Input::decode(&[6, 128, 0, 0, 0, 0, 0, 0, 0]).unwrap().encode().unwrap(), [6, 128, 0, 0, 0, 0, 0, 0, 0]);
    assert_eq!(Event::decode(0, &[]), None);
    assert_eq!(Event::decode(21, &[]), None);
    assert_eq!(Reply::decode(ReplyKind::Text, &[0]), Some(Reply::Text(None)));
    assert_eq!(Reply::decode(ReplyKind::Text, &[1, 0, 0, 0, 0]), Some(Reply::Text(Some(""))));
}

#[test]
fn admission() {
    let at_limit = Input::Viewport(Viewport { width: 4096., height: 16384., scale: 4. });
    assert_eq!(Input::decode(&at_limit.encode().unwrap()), Some(at_limit));
    let text = "x".repeat((4 << 20) + 1);
    for input in [
        Input::Viewport(Viewport { width: 0., height: 1., scale: 1. }),
        Input::Viewport(Viewport { width: 4097., height: 1., scale: 1. }),
        Input::Viewport(Viewport { width: 1., height: 16385., scale: 1. }),
        Input::Viewport(Viewport { width: 1., height: 1., scale: 0.99 }),
        Input::Frame(f64::INFINITY),
        Input::ContentSafeArea([f64::NAN; 6]),
        Input::Answer { request: 1, answered: true, result: None, failure: Some("") },
        Input::Answer { request: 1, answered: false, result: Some(""), failure: None },
        Input::Morph(&text),
        Input::Evaluate(&text[..(1 << 20) + 1]),
        Input::Stop(&text[..4097]),
        Input::Open { features: "", backend: &text[..65] },
    ] {
        assert!(Input::decode(&input.encode().unwrap()).is_none());
    }
    for input in [Input::Morph(&text[..4 << 20]), Input::Evaluate(&text[..1 << 20])] {
        assert_eq!(Input::decode(&input.encode().unwrap()), Some(input));
    }
}

#[test]
fn storage_keys_use_swift_equality() {
    let data = [9, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 2, 195, 169, 0, 0, 0, 0, 0, 0, 0, 3, b'e', 204, 129, 0, 0, 0, 0];
    assert_eq!(Input::decode(&data), None);
}

#[test]
fn start_configuration_limits() {
    let line = include_str!("swift.txt").lines().nth(2).unwrap();
    let (_, hex) = line.split_once('|').unwrap();
    let bytes: Vec<_> = (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
    let Some(Input::Start { html, config }) = Input::decode(&bytes) else { panic!() };
    assert_eq!(config.viewport, Viewport { width: 320.0, height: 240.0, scale: 2.0 });
    assert_eq!(config.safe_area[..5], [-0.0, 0.0, 1.25, 2.5, -3.0]);
    assert_eq!(config.safe_area[0].to_bits(), (-0.0f64).to_bits());
    assert_eq!(config.viewer_last_name, Some(html));
    assert_ne!(config.copy, config.can_query);
    let rejects = |change: fn(&mut telegram_widget_engine_messages::Configuration<'_>)| {
        let mut start = Input::decode(&bytes).unwrap();
        let Input::Start { config, .. } = &mut start else { panic!() };
        change(config);
        assert!(Input::decode(&start.encode().unwrap()).is_none());
    };
    rejects(|c| c.memory_limit = 0);
    rejects(|c| c.memory_limit = (512 << 20) + 1);
    rejects(|c| c.maximum_timers = 4097);
    rejects(|c| c.cpu_quota = -1.0);
    rejects(|c| c.main_thread_quota = 1e9 + 1.0);
    rejects(|c| c.cpu_kill_after = f64::NAN);
    rejects(|c| c.chat_type = Some("secret"));
    rejects(|c| c.features = vec!["x"; 257]);
    rejects(|c| c.local_storage = vec![("é", "1"), ("e\u{301}", "2")]);
    rejects(|c| c.session_storage = vec![("", ""); 4097]);
}
