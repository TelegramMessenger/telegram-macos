#![forbid(unsafe_code)]

use telegram_widget_engine_messages::{Configuration, Event, Input, Reply, ReplyKind, Viewport, row};

fn small_config() -> Configuration<'static> {
    Configuration {
        viewport: Viewport { width: 320.0, height: 200.0, scale: 2.0 },
        theme: "light",
        locale: "en-US",
        features: Vec::new(),
        memory_limit: 8 << 20,
        maximum_timers: 64,
        cpu_limit: 500.0,
        cpu_quota: 300.0,
        cpu_quota_window: 1000.0,
        cpu_kill_after: 0.0,
        main_thread_quota: 100.0,
        visible: true,
        strict: true,
        profile: false,
        copy: false,
        preview: false,
        can_query: false,
        background_query: false,
        wallet: false,
        viewer_premium: false,
        safe_area: [0.0; 6],
        theme_parameters: Vec::new(),
        local_storage: Vec::new(),
        session_storage: Vec::new(),
        chat_data: None,
        public_data: None,
        chat_type: None,
        viewer_first_name: None,
        viewer_last_name: None,
        viewer_username: None,
        viewer_id: None,
    }
}

fn full_config() -> Configuration<'static> {
    Configuration {
        theme: "dark",
        locale: "ru",
        features: vec!["binaryOps", "canvasWords"],
        memory_limit: 1 << 20,
        maximum_timers: 7,
        cpu_limit: 1.0,
        cpu_quota: 2.0,
        cpu_quota_window: 3.0,
        cpu_kill_after: 4.0,
        main_thread_quota: 5.0,
        visible: false,
        profile: true,
        can_query: true,
        viewer_premium: true,
        safe_area: [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
        theme_parameters: vec![("a", "1"), ("b", "2")],
        local_storage: vec![("l", "")],
        session_storage: vec![("", "s")],
        chat_data: Some("chat"),
        public_data: Some("public"),
        chat_type: Some("group"),
        viewer_first_name: Some("First"),
        viewer_last_name: Some("Last"),
        viewer_username: Some("user"),
        viewer_id: Some(-7),
        ..small_config()
    }
}

fn assert_input_round_trip(input: &Input<'_>) {
    let encoded = input.encode().unwrap();
    let padded = [&[9u8][..], &encoded].concat();
    let decoded = Input::decode(&padded[1..]).unwrap();
    assert_eq!(decoded.encode().unwrap(), encoded);
    for end in 0..encoded.len() {
        assert_eq!(Input::decode(&encoded[..end]), None);
    }
    assert_eq!(Input::decode(&[&encoded[..], &[0]].concat()), None);
}

fn config_with_safe_area_len(count: u32) -> Vec<u8> {
    let mut base = Input::Start { html: "", config: Box::new(small_config()) }.encode().unwrap();
    let needle = 6u32.to_be_bytes();
    let marker = base.windows(4).rposition(|window| window == needle).unwrap();
    let tail_start = marker + 4 + 6 * 8;
    let tail = base.split_off(tail_start);
    base.truncate(marker);
    base.extend_from_slice(&count.to_be_bytes());
    for _ in 0..count {
        base.extend_from_slice(&0.0f64.to_be_bytes());
    }
    base.extend_from_slice(&tail);
    base
}

#[test]
fn messages_survive_round_trip_and_reject_damage() {
    let full = full_config();
    let messages = [
        Input::Prewarm,
        Input::Start { html: "<p>я</p>", config: Box::new(full_config()) },
        Input::Event("{}"),
        Input::ActivationEvent { json: "{}", gesture: 3 },
        Input::Frame(-1.5),
        Input::Viewport(Viewport { width: 1.0, height: 2.0, scale: 3.0 }),
        Input::Resize("[]"),
        Input::Theme("light", vec![("k", "v")]),
        Input::ContentSafeArea([0.0, 1.0, 2.0, 3.0, 4.0, 5.0]),
        Input::Data { chat: None, public: Some("p") },
        Input::Visible(true),
        Input::Press(false),
        Input::Stop("why"),
        Input::Answer { request: 1, answered: true, result: Some("r"), failure: None },
        Input::Answer { request: 2, answered: false, result: None, failure: Some("TIMEOUT") },
        Input::CollectGarbage,
        Input::Open { features: "a,b", backend: "nova" },
        Input::Morph("<b>"),
    ];
    for message in &messages {
        assert_input_round_trip(message);
    }
    let start = Input::Start { html: "", config: Box::new(full) };
    assert_eq!(Input::decode(&start.encode().unwrap()), Some(start));
    let golden = [5u8, 0, 0, 0, 2, 0x7b, 0x7d, 0, 0, 0, 0, 0, 0, 0, 3];
    assert_eq!(Input::ActivationEvent { json: "{}", gesture: 3 }.encode().unwrap(), golden);
}

#[test]
fn every_configuration_flag_keeps_its_own_place() {
    let flags: [fn(&mut Configuration<'_>, bool); 9] = [
        |c, v| c.visible = v,
        |c, v| c.strict = v,
        |c, v| c.profile = v,
        |c, v| c.copy = v,
        |c, v| c.preview = v,
        |c, v| c.can_query = v,
        |c, v| c.background_query = v,
        |c, v| c.wallet = v,
        |c, v| c.viewer_premium = v,
    ];
    for active in 0..flags.len() {
        let mut config = small_config();
        for (index, setter) in flags.iter().enumerate() {
            setter(&mut config, index == active);
        }
        let start = Input::Start { html: "", config: Box::new(config) };
        let encoded = start.encode().unwrap();
        assert_eq!(Input::decode(&encoded), Some(start));
    }
}

#[test]
fn configuration_limits_accept_edges_and_refuse_excess() {
    let long_129 = "x".repeat(129);
    let long_64 = "x".repeat(64);
    let long_128 = "x".repeat(128);
    let long_4096 = "x".repeat(4096);
    let long_4097 = "x".repeat(4097);
    let long_1m = "x".repeat(1 << 20);
    let long_1m_plus = "x".repeat((1 << 20) + 1);
    let names_256: Vec<String> = (0..256).map(|n| n.to_string()).collect();
    let names_257: Vec<String> = (0..257).map(|n| n.to_string()).collect();
    let names_4096: Vec<String> = (0..4096).map(|n| n.to_string()).collect();
    let names_4097: Vec<String> = (0..4097).map(|n| n.to_string()).collect();

    let accepted = [
        {
            let mut c = small_config();
            c.viewport.width = 4096.0;
            c
        },
        {
            let mut c = small_config();
            c.viewport.height = 16384.0;
            c
        },
        {
            let mut c = small_config();
            c.viewport.scale = 4.0;
            c
        },
        {
            let mut c = small_config();
            c.theme = &long_64;
            c
        },
        {
            let mut c = small_config();
            c.locale = &long_128;
            c
        },
        {
            let mut c = small_config();
            c.cpu_quota = 1e9;
            c
        },
        {
            let mut c = small_config();
            c.memory_limit = 512 << 20;
            c
        },
        {
            let mut c = small_config();
            c.maximum_timers = 4096;
            c
        },
        {
            let mut c = small_config();
            c.features = names_256.iter().map(String::as_str).collect();
            c
        },
        {
            let mut c = small_config();
            c.features = vec![&long_4096];
            c
        },
        {
            let mut c = small_config();
            c.local_storage = vec![(&long_4096, &long_1m)];
            c
        },
        {
            let mut c = small_config();
            c.session_storage = names_4096.iter().map(|s| (s.as_str(), "")).collect();
            c
        },
        {
            let mut c = small_config();
            c.public_data = Some(&long_1m);
            c
        },
        {
            let mut c = small_config();
            c.viewer_username = Some(&long_4096);
            c
        },
    ];
    for (index, config) in accepted.into_iter().enumerate() {
        let bytes = Input::Start { html: "", config: Box::new(config) }.encode().unwrap();
        assert!(Input::decode(&bytes).is_some(), "accepted {index}");
    }
    assert_eq!(
        Input::decode(&Input::Start { html: "", config: Box::new(small_config()) }.encode().unwrap()),
        Some(Input::Start { html: "", config: Box::new(small_config()) })
    );

    let refused = [
        {
            let mut c = small_config();
            c.viewport.width = 4097.0;
            c
        },
        {
            let mut c = small_config();
            c.viewport.height = f64::NAN;
            c
        },
        {
            let mut c = small_config();
            c.viewport.scale = 0.5;
            c
        },
        {
            let mut c = small_config();
            c.theme = &long_129;
            c
        },
        {
            let mut c = small_config();
            c.locale = &long_129;
            c
        },
        {
            let mut c = small_config();
            c.cpu_quota = -1.0;
            c
        },
        {
            let mut c = small_config();
            c.memory_limit = 0;
            c
        },
        {
            let mut c = small_config();
            c.maximum_timers = 4097;
            c
        },
        {
            let mut c = small_config();
            c.chat_type = Some("secret");
            c
        },
        {
            let mut c = small_config();
            c.features = names_257.iter().map(String::as_str).collect();
            c
        },
        {
            let mut c = small_config();
            c.features = vec![&long_4097];
            c
        },
        {
            let mut c = small_config();
            c.local_storage = vec![("", &long_1m_plus)];
            c
        },
        {
            let mut c = small_config();
            c.public_data = Some(&long_1m_plus);
            c
        },
        {
            let mut c = small_config();
            c.viewer_username = Some(&long_4097);
            c
        },
        {
            let mut c = small_config();
            c.viewport.height = 16385.0;
            c
        },
        {
            let mut c = small_config();
            c.viewport.scale = 4.5;
            c
        },
        {
            let mut c = small_config();
            c.memory_limit = (512 << 20) + 1;
            c
        },
        {
            let mut c = small_config();
            c.local_storage = vec![(&long_4097, "")];
            c
        },
        {
            let mut c = small_config();
            c.session_storage = names_4097.iter().map(|s| (s.as_str(), "")).collect();
            c
        },
    ];
    for (index, config) in refused.into_iter().enumerate() {
        let bytes = Input::Start { html: "", config: Box::new(config) }.encode().unwrap();
        assert!(Input::decode(&bytes).is_none(), "refused {index}");
        assert!(row::input(&bytes).is_none(), "row refused {index}");
    }
    for count in [1, 7] {
        let bytes = config_with_safe_area_len(count);
        assert!(Input::decode(&bytes).is_none(), "safe area {count}");
    }
}

#[test]
fn messages_outside_limits_and_duplicate_theme_keys_are_refused() {
    let long_4m = "x".repeat((4 << 20) + 1);
    let long_1m = "x".repeat((1 << 20) + 1);
    let long_4096 = "x".repeat(4096);
    let long_4097 = "x".repeat(4097);
    let long_64 = "x".repeat(64);
    let long_65 = "x".repeat(65);

    let refused = [
        Input::Viewport(Viewport { width: 4097.0, height: 1.0, scale: 1.0 }).encode().unwrap(),
        [&[10u8][..], &1u32.to_be_bytes(), &1.0f64.to_be_bytes()].concat(),
        Input::ActivationEvent { json: "{}", gesture: 0 }.encode().unwrap(),
        Input::Event(&long_1m).encode().unwrap(),
        Input::Answer { request: 1, answered: true, result: None, failure: Some("TIMEOUT") }.encode().unwrap(),
        Input::Start { html: &long_4m, config: Box::new(small_config()) }.encode().unwrap(),
        Input::Morph(&long_4m).encode().unwrap(),
        Input::Open { features: &long_4097, backend: "nova" }.encode().unwrap(),
        Input::Open { features: "", backend: &long_65 }.encode().unwrap(),
    ];
    for (index, bytes) in refused.iter().enumerate() {
        assert!(Input::decode(bytes).is_none(), "{index}");
    }
    let open = Input::Open { features: &long_4096, backend: &long_64 }.encode().unwrap();
    assert!(Input::decode(&open).is_some());

    let theme = Input::Theme("light", vec![("a", "1"), ("b", "2")]).encode().unwrap();
    assert!(Input::decode(&theme).is_some());
    let dup: Vec<u8> = theme.into_iter().map(|b| if b == b'b' { b'a' } else { b }).collect();
    assert!(Input::decode(&dup).is_none());
}

#[test]
fn events_and_replies_enforce_exact_bytes_and_valid_utf8() {
    let events = [
        Event::TaskStarted,
        Event::TaskCompleted,
        Event::Ops("[]", Some(&[1])),
        Event::Ops("", None),
        Event::BinaryOps(&[1, 0, 0, 0], &[], Some(&[])),
        Event::Listen("[]"),
        Event::PreventDefault("[]"),
        Event::Anim("[]"),
        Event::RequestsFrame,
        Event::Log("warn", "é"),
        Event::Diag("kind", ""),
        Event::Bridge("openLink", &[0]),
        Event::CopyText("x"),
        Event::Request(-1, "d", true),
        Event::Wallet(2, &[3]),
        Event::Storage(&[]),
        Event::ResizeAnchor("top"),
        Event::WatchesPublicData(false),
        Event::Loaded,
        Event::Stats(&[0; 8]),
        Event::Died("reason"),
    ];
    let mut kinds = std::collections::HashSet::new();
    for event in &events {
        let (kind, body) = event.encode().unwrap();
        kinds.insert(kind);
        assert_eq!(Event::decode(kind, &body).as_ref(), Some(event));
        for end in 0..body.len() {
            assert_eq!(Event::decode(kind, &body[..end]), None);
        }
        assert_eq!(Event::decode(kind, &[&body[..], &[0]].concat()), None);
    }
    assert_eq!(kinds.len(), 20);

    for kind in [0u16, 21, 100, u16::MAX] {
        assert_eq!(Event::decode(kind, &[]), None);
    }
    for prefix in [vec![0xff, 0xff, 0xff, 0xff], vec![0, 0, 0, 1, 0xff], vec![0, 0, 0, 2, 0xc0, 0x80]] {
        let body = [prefix, vec![0; 4]].concat();
        assert_eq!(Event::decode(9, &body), None);
    }

    let text = Reply::Text(Some("x")).encode().unwrap();
    let none = Reply::Text(None).encode().unwrap();
    let answer = Reply::Answer("{}", Some(&[1, 2])).encode().unwrap();
    let flag = Reply::Flag(true).encode().unwrap();
    assert_eq!(Reply::decode(ReplyKind::Text, &text), Some(Reply::Text(Some("x"))));
    assert_eq!(Reply::decode(ReplyKind::Text, &none), Some(Reply::Text(None)));
    assert_eq!(Reply::decode(ReplyKind::Answer, &answer), Some(Reply::Answer("{}", Some(&[1, 2]))));
    assert_eq!(Reply::decode(ReplyKind::Flag, &flag), Some(Reply::Flag(true)));
    for (kind, bytes) in [(ReplyKind::Text, &text), (ReplyKind::Text, &none), (ReplyKind::Answer, &answer)] {
        for end in 0..bytes.len() {
            assert_eq!(Reply::decode(kind, &bytes[..end]), None);
        }
        assert_eq!(Reply::decode(kind, &[&bytes[..], &[0]].concat()), None);
    }
    assert_eq!(Reply::decode(ReplyKind::Text, &[1, 0, 0, 0, 1, 0xff]), None);
    for bad in [&[][..], &[2], &[1, 0]] {
        assert_eq!(Reply::decode(ReplyKind::Flag, bad), None);
    }
}
