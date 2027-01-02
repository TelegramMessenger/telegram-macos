use loom_asset_values::{self as codec, Limits};
use telegram_app_manifest::*;
use telegram_script_arguments::{Kind, Parameter};

const ALLOWED: &[&str] = &[
    "chats.read",
    "messages.read",
    "messages.write",
    "messages.markRead",
    "drafts.write",
];

fn param(kind: Kind, omittable: bool, nullable: bool) -> Parameter {
    Parameter { kind, omittable, nullable }
}

fn test_catalog() -> Catalog {
    Catalog {
        reads: vec![
            ReadEntry {
                name: "telegram.chats.unreadSummary".to_owned(),
                permission: "chats.read".to_owned(),
                parameters: vec![],
            },
            ReadEntry {
                name: "telegram.chats.filtered".to_owned(),
                permission: "chats.read".to_owned(),
                parameters: vec![
                    param(Kind::ChatFilter, false, false),
                    param(Kind::Cursor, true, true),
                    param(Kind::Count, true, false),
                ],
            },
            ReadEntry {
                name: "telegram.messages.history".to_owned(),
                permission: "messages.read".to_owned(),
                parameters: vec![
                    param(Kind::PeerId, false, false),
                    param(Kind::Count, true, false),
                ],
            },
        ],
        writes: vec![
            WriteEntry {
                name: "telegram.write.sendText".to_owned(),
                accepted_permissions: vec!["messages.write".to_owned()],
            },
            WriteEntry {
                name: "telegram.write.markRead".to_owned(),
                accepted_permissions: vec![
                    "messages.write".to_owned(),
                    "messages.markRead".to_owned(),
                ],
            },
        ],
    }
}

fn make_session(requested: &[&str], approved: &[&str]) -> Session {
    let manifest = Manifest::new("chats-glance", "Chats Glance", requested, 340, 460, ALLOWED).unwrap();
    Session::new(&manifest, approved, ALLOWED, test_catalog())
}

fn fields_from_json(json: &str) -> Vec<u8> {
    let payload = codec::json(json.as_bytes(), Limits::STORE_REGISTRY, true, true).unwrap();
    codec::save(codec::decode(&payload, Limits::STORE_REGISTRY).unwrap(), MAX_HEADER_BYTES).unwrap()
}

fn frame(name: &str, json: &str) -> Frame {
    let encoded = encode_fields(Message::named(name).unwrap(), &fields_from_json(json), &[]).unwrap();
    Reader::default().append(&encoded).unwrap().pop().unwrap()
}

fn start_running(session: &mut Session, dark: bool) -> Vec<SessionEffect> {
    session.handle_frame_object(&frame("ready", "{}"), true, dark)
}

#[test]
fn ready_handshake_transitions_to_running_and_emits_hello_reload_watch() {
    let mut session = make_session(&["messages.read", "chats.read"], &["chats.read", "messages.write"]);
    assert_eq!(session.phase(), &SessionPhase::Starting);
    assert!(!session.is_running());
    assert_eq!(session.grants(), ["chats.read"]);
    assert_eq!(session.started(4242), vec![SessionEffect::Log("started pid 4242".to_owned())]);

    let effects = start_running(&mut session, true);
    assert_eq!(session.phase(), &SessionPhase::Running);
    assert!(session.is_running());
    assert_eq!(
        effects,
        vec![
            SessionEffect::SendHello {
                app: "chats-glance".to_owned(),
                title: "Chats Glance".to_owned(),
                width: 340,
                height: 460,
                grants: vec!["chats.read".to_owned()],
                dark: true,
            },
            SessionEffect::Reload,
            SessionEffect::StartWatching,
        ]
    );

    assert!(start_running(&mut session, false).is_empty());
}

#[test]
fn uncontained_ready_is_refused_and_terminates() {
    let mut session = make_session(&["chats.read"], &["chats.read"]);
    let effects = session.handle_frame_object(&frame("ready", "{}"), false, false);
    assert_eq!(
        effects,
        vec![
            SessionEffect::Log("the app is not in a protected process".to_owned()),
            SessionEffect::Terminate,
        ]
    );
    assert_eq!(session.phase(), &SessionPhase::Starting);
    assert_eq!(session.documents_sent(), 0);
}

#[test]
fn from_telegram_messages_from_app_are_rejected_and_terminate() {
    for message in Message::ALL {
        if !message.from_telegram() {
            continue;
        }
        let mut session = make_session(&["chats.read"], &["chats.read"]);
        start_running(&mut session, false);
        let effects = session.handle_frame_bytes(message, &[7, 0], true, false);
        assert_eq!(
            effects,
            vec![
                SessionEffect::Log(format!("unexpected {} from the app", message.name())),
                SessionEffect::Terminate,
            ]
        );
    }
}

#[test]
fn compile_generation_gating_diagnostics_and_stamp_tracking() {
    let mut session = make_session(&["chats.read"], &["chats.read"]);
    assert!(session.begin_reload(Some("1:10".to_owned()), None).is_empty());
    assert!(!session.stamp_changed(Some("1:10")));

    start_running(&mut session, false);
    assert!(session.stamp_changed(Some("1:10")));

    assert_eq!(
        session.begin_reload(Some("1:10".to_owned()), None),
        vec![SessionEffect::Compile {
            generation: 1,
            source_id: "app:chats-glance/main.loom".to_owned(),
        }]
    );
    assert!(!session.stamp_changed(Some("1:10")));
    assert!(session.stamp_changed(Some("2:14")));
    assert_eq!(session.compile_generation(), 1);

    assert_eq!(
        session.begin_reload(Some("2:14".to_owned()), None),
        vec![SessionEffect::Compile {
            generation: 2,
            source_id: "app:chats-glance/main.loom".to_owned(),
        }]
    );
    assert_eq!(session.compile_generation(), 2);

    assert!(session.finish_compile(1, Ok(())).is_empty());
    assert_eq!(session.documents_sent(), 0);

    let failure = CompileFailure { message: "unexpected }".to_owned(), line: 3, column: 7 };
    assert_eq!(
        session.finish_compile(2, Err(failure.clone())),
        vec![
            SessionEffect::Log("main.loom:3:7: unexpected }".to_owned()),
            SessionEffect::SendDiagnostic("main.loom:3:7: unexpected }".to_owned()),
        ]
    );
    assert_eq!(session.last_diagnostic(), Some(&failure));
    assert_eq!(session.documents_sent(), 0);

    assert_eq!(
        session.begin_reload(Some("3:15".to_owned()), Some("missing file".to_owned())),
        vec![
            SessionEffect::Log("missing file".to_owned()),
            SessionEffect::SendDiagnostic("missing file".to_owned()),
        ]
    );
    assert_eq!(session.compile_generation(), 2);
    assert_eq!(
        session.last_diagnostic(),
        Some(&CompileFailure { message: "missing file".to_owned(), line: 0, column: 0 })
    );

    assert_eq!(
        session.begin_reload(Some("4:18".to_owned()), None),
        vec![SessionEffect::Compile {
            generation: 3,
            source_id: "app:chats-glance/main.loom".to_owned(),
        }]
    );
    assert_eq!(
        session.finish_compile(3, Ok(())),
        vec![SessionEffect::SendDocument { version: 1 }]
    );
    assert_eq!(session.last_diagnostic(), None);
    assert_eq!(session.documents_sent(), 1);

    session.end("exited (0)");
    assert!(session.finish_compile(3, Ok(())).is_empty());
    assert!(!session.stamp_changed(Some("5:20")));
}

#[test]
fn subscribe_policy_capacity_unsubscribe_complete_and_emit_failure() {
    let mut session = make_session(&["chats.read"], &["chats.read"]);
    assert!(
        session
            .handle_frame_object(
                &frame("subscribe", r#"{"sub":1,"name":"telegram.chats.unreadSummary","args":[]}"#),
                true,
                false,
            )
            .is_empty()
    );

    start_running(&mut session, false);

    assert_eq!(
        session.handle_frame_object(
            &frame("subscribe", r#"{"sub":1,"name":"telegram.messages.history","args":["peer:0:9",5]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.messages.history: permissionDenied".to_owned()),
            SessionEffect::SendComplete(1),
        ]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("subscribe", r#"{"sub":2,"name":"telegram.chats.missing","args":[]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.chats.missing: unknownFunction".to_owned()),
            SessionEffect::SendComplete(2),
        ]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("subscribe", r#"{"sub":3,"name":"telegram.chats.filtered","args":[42]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.chats.filtered: invalidArguments".to_owned()),
            SessionEffect::SendComplete(3),
        ]
    );

    for sub in 1..=(MAX_SUBSCRIPTIONS as i64) {
        let json = format!(r#"{{"sub":{sub},"name":"telegram.chats.unreadSummary","args":[]}}"#);
        assert_eq!(
            session.handle_frame_object(&frame("subscribe", &json), true, false),
            vec![SessionEffect::StartRead {
                sub,
                name: "telegram.chats.unreadSummary".to_owned(),
            }]
        );
    }
    assert_eq!(session.subscription_count(), MAX_SUBSCRIPTIONS);
    assert!(session.has_subscription(1));

    assert!(
        session
            .handle_frame_object(
                &frame("subscribe", r#"{"sub":1,"name":"telegram.chats.unreadSummary","args":[]}"#),
                true,
                false,
            )
            .is_empty()
    );

    assert_eq!(
        session.handle_frame_object(
            &frame("subscribe", r#"{"sub":99,"name":"telegram.chats.unreadSummary","args":[]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.chats.unreadSummary: too many reads".to_owned()),
            SessionEffect::SendComplete(99),
        ]
    );

    assert_eq!(
        session.handle_frame_object(&frame("unsubscribe", r#"{"sub":1}"#), true, false),
        vec![SessionEffect::CancelRead(1)]
    );
    assert!(session.handle_frame_object(&frame("unsubscribe", r#"{"sub":1}"#), true, false).is_empty());
    assert!(!session.has_subscription(1));

    assert_eq!(
        session.complete_subscription(2),
        vec![SessionEffect::CancelRead(2), SessionEffect::SendComplete(2)]
    );
    assert!(session.complete_subscription(2).is_empty());

    assert_eq!(
        session.emit_failed(3),
        vec![
            SessionEffect::Log("dropped a read result that is too large".to_owned()),
            SessionEffect::CancelRead(3),
            SessionEffect::SendComplete(3),
        ]
    );
    assert!(!session.has_subscription(3));
}

#[test]
fn call_policy_open_chat_writes_capacity_and_cancel() {
    let mut session = make_session(
        &["chats.read", "messages.write"],
        &["chats.read", "messages.write"],
    );
    start_running(&mut session, false);

    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":1,"name":"plugin.openChat","args":["peer:2:42"]}"#),
            true,
            false,
        ),
        vec![SessionEffect::OpenChat {
            call_id: 1,
            peer: "peer:2:42".to_owned(),
            message: None,
        }]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":2,"name":"plugin.openChat","args":["peer:2:42","message:2:42:0:7"]}"#),
            true,
            false,
        ),
        vec![SessionEffect::OpenChat {
            call_id: 2,
            peer: "peer:2:42".to_owned(),
            message: Some("message:2:42:0:7".to_owned()),
        }]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":3,"name":"plugin.openChat","args":["not-a-peer"]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused plugin.openChat: invalidArguments".to_owned()),
            SessionEffect::ReplyError {
                call_id: 3,
                code: ReplyErrorCode::InvalidArguments,
                operation: "plugin.openChat".to_owned(),
            },
        ]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":4,"name":"telegram.chats.unreadSummary","args":[]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.chats.unreadSummary: readsUseSubscribe".to_owned()),
            SessionEffect::ReplyError {
                call_id: 4,
                code: ReplyErrorCode::InvalidArguments,
                operation: "telegram.chats.unreadSummary".to_owned(),
            },
        ]
    );

    for call_id in 10..(10 + MAX_PENDING_CALLS as i64) {
        let json = format!(r#"{{"call":{call_id},"name":"telegram.write.sendText","args":["peer:0:9","hi"]}}"#);
        assert_eq!(
            session.handle_frame_object(&frame("call", &json), true, false),
            vec![SessionEffect::StartWrite {
                call_id,
                name: "telegram.write.sendText".to_owned(),
            }]
        );
    }
    assert_eq!(session.call_count(), MAX_PENDING_CALLS);

    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":10,"name":"telegram.write.sendText","args":["peer:0:9","dup"]}"#),
            true,
            false,
        ),
        vec![SessionEffect::ReplyError {
            call_id: 10,
            code: ReplyErrorCode::RateLimited,
            operation: "telegram.write.sendText".to_owned(),
        }]
    );
    assert_eq!(
        session.handle_frame_object(
            &frame("call", r#"{"call":99,"name":"telegram.write.sendText","args":["peer:0:9","over"]}"#),
            true,
            false,
        ),
        vec![SessionEffect::ReplyError {
            call_id: 99,
            code: ReplyErrorCode::RateLimited,
            operation: "telegram.write.sendText".to_owned(),
        }]
    );

    assert_eq!(
        session.handle_frame_object(&frame("cancel", r#"{"call":10}"#), true, false),
        vec![SessionEffect::CancelCall(10)]
    );
    assert!(!session.finish_call(10));
    assert!(session.finish_call(11));
    assert!(!session.finish_call(11));

    let mut ungranted = make_session(&["chats.read"], &["chats.read"]);
    start_running(&mut ungranted, false);
    assert_eq!(
        ungranted.handle_frame_object(
            &frame("call", r#"{"call":1,"name":"telegram.write.sendText","args":["peer:0:9","hi"]}"#),
            true,
            false,
        ),
        vec![
            SessionEffect::Log("refused telegram.write.sendText: permissionDenied".to_owned()),
            SessionEffect::ReplyError {
                call_id: 1,
                code: ReplyErrorCode::PermissionDenied,
                operation: "telegram.write.sendText".to_owned(),
            },
        ]
    );
}

#[test]
fn probes_respect_phase_and_capacity_limit() {
    let mut session = make_session(&["chats.read"], &["chats.read"]);
    assert!(!session.request_probe());
    start_running(&mut session, false);

    for _ in 0..MAX_PROBES {
        assert!(session.request_probe());
    }
    assert!(!session.request_probe());
    assert_eq!(session.pending_probes(), MAX_PROBES);

    assert_eq!(
        session.handle_frame_object(&frame("probeResult", r#"{"elements":[]}"#), true, false),
        vec![SessionEffect::DeliverProbe]
    );
    assert_eq!(session.pending_probes(), MAX_PROBES - 1);
    assert!(session.request_probe());
    assert_eq!(session.pending_probes(), MAX_PROBES);

    for _ in 0..MAX_PROBES {
        assert_eq!(
            session.handle_frame_object(&frame("probeResult", "{}"), true, false),
            vec![SessionEffect::DeliverProbe]
        );
    }
    assert!(session.handle_frame_object(&frame("probeResult", "{}"), true, false).is_empty());
}

#[test]
fn log_truncates_to_512_graphemes_and_keeps_latest_64_entries() {
    let mut session = make_session(&["chats.read"], &["chats.read"]);
    start_running(&mut session, false);

    let emoji = "👩‍💻".repeat(600);
    let json = format!(r#"{{"text":"{emoji}"}}"#);
    let effects = session.handle_frame_object(&frame("log", &json), true, false);
    let expected = format!("app: {}", "👩‍💻".repeat(MAX_LOG_TEXT_CHARACTERS));
    assert_eq!(effects, vec![SessionEffect::Log(expected.clone())]);
    assert_eq!(session.log().back(), Some(&expected));

    for index in 0..80 {
        let json = format!(r#"{{"text":"line-{index}"}}"#);
        session.handle_frame_object(&frame("log", &json), true, false);
    }
    assert_eq!(session.log().len(), MAX_LOG);
    assert_eq!(session.log().front().map(String::as_str), Some("app: line-16"));
    assert_eq!(session.log().back().map(String::as_str), Some("app: line-79"));
}

#[test]
fn channel_ended_theme_tap_stop_and_end_drain_cleanup() {
    let mut session = make_session(&["chats.read", "messages.write"], &["chats.read", "messages.write"]);
    assert_eq!(session.set_dark(true), vec![SessionEffect::SendTheme(true)]);
    assert_eq!(session.tap("btn"), vec![SessionEffect::SendTap("btn".to_owned())]);
    assert_eq!(session.stop(), vec![SessionEffect::Stop]);

    assert!(session.channel_ended(ChannelEnd::Closed).is_empty());
    assert_eq!(
        session.channel_ended(ChannelEnd::Malformed),
        vec![
            SessionEffect::Log("channel ended: malformed".to_owned()),
            SessionEffect::Terminate,
        ]
    );
    assert_eq!(
        session.channel_ended(ChannelEnd::Overloaded),
        vec![
            SessionEffect::Log("channel ended: overloaded".to_owned()),
            SessionEffect::Terminate,
        ]
    );

    start_running(&mut session, false);
    session.handle_frame_object(
        &frame("subscribe", r#"{"sub":7,"name":"telegram.chats.unreadSummary","args":[]}"#),
        true,
        false,
    );
    session.handle_frame_object(
        &frame("subscribe", r#"{"sub":2,"name":"telegram.chats.unreadSummary","args":[]}"#),
        true,
        false,
    );
    session.handle_frame_object(
        &frame("call", r#"{"call":5,"name":"telegram.write.sendText","args":["peer:0:9","hi"]}"#),
        true,
        false,
    );
    assert!(session.request_probe());
    assert!(session.request_probe());

    let drained = session.end("exited (0)");
    assert_eq!(
        drained,
        vec![
            SessionEffect::Log("exited (0)".to_owned()),
            SessionEffect::Ended {
                cancel_reads: vec![2, 7],
                cancel_calls: vec![5],
                cancel_probes: 2,
            },
        ]
    );
    assert_eq!(session.phase(), &SessionPhase::Ended("exited (0)".to_owned()));
    assert_eq!(session.subscription_count(), 0);
    assert_eq!(session.call_count(), 0);
    assert_eq!(session.pending_probes(), 0);
    assert!(session.end("crashed (signal 9)").is_empty());
    assert!(session.stop().is_empty());
    assert!(session.set_dark(false).is_empty());
    assert!(session.tap("btn").is_empty());
    assert!(!session.request_probe());
}

#[test]
fn outbound_frames_roundtrip_through_wire_codec() {
    let cases = vec![
        SessionEffect::SendHello {
            app: "chats-glance".to_owned(),
            title: "Chats Glance".to_owned(),
            width: 340,
            height: 460,
            grants: vec!["chats.read".to_owned(), "messages.write".to_owned()],
            dark: true,
        },
        SessionEffect::SendDocument { version: 3 },
        SessionEffect::SendDiagnostic("main.loom:1:2: bad".to_owned()),
        SessionEffect::SendComplete(42),
        SessionEffect::ReplyError {
            call_id: 9,
            code: ReplyErrorCode::RateLimited,
            operation: "telegram.write.sendText".to_owned(),
        },
        SessionEffect::ReplyError {
            call_id: 10,
            code: ReplyErrorCode::PermissionDenied,
            operation: "telegram.write.sendText".to_owned(),
        },
        SessionEffect::ReplyError {
            call_id: 11,
            code: ReplyErrorCode::InvalidArguments,
            operation: "plugin.openChat".to_owned(),
        },
        SessionEffect::SendTheme(false),
        SessionEffect::SendTap("send-btn".to_owned()),
    ];

    for effect in cases {
        let (code, fields) = effect.encode_outbound_frame().unwrap();
        let message = Message::from_index(code).unwrap();
        let encoded = encode_fields(message, &fields, &[]).unwrap();
        let decoded = Reader::default().append(&encoded).unwrap();
        assert_eq!(decoded.len(), 1);
        assert_eq!(decoded[0].message, message);
        let parsed = decoded[0].fields().unwrap();
        match &effect {
            SessionEffect::SendHello { app, title, width, height, dark, .. } => {
                assert_eq!(parsed.string("app"), Some(app.as_str()));
                assert_eq!(parsed.string("title"), Some(title.as_str()));
                assert_eq!(parsed.int("width"), Some(*width));
                assert_eq!(parsed.int("height"), Some(*height));
                assert_eq!(parsed.boolean("dark"), Some(*dark));
                assert_eq!(parsed.list("grants").unwrap().count(), 2);
            }
            SessionEffect::SendDocument { version } => assert_eq!(parsed.int("version"), Some(*version)),
            SessionEffect::SendDiagnostic(text) => assert_eq!(parsed.string("message"), Some(text.as_str())),
            SessionEffect::SendComplete(sub) => assert_eq!(parsed.int("sub"), Some(*sub)),
            SessionEffect::ReplyError { call_id, code, operation } => {
                assert_eq!(parsed.int("call"), Some(*call_id));
                assert_eq!(parsed.boolean("ok"), Some(false));
                let Some(codec::Value::Record(mut record)) = parsed.get("value") else {
                    panic!("expected error record");
                };
                assert!(matches!(record.next(), Some(("code", codec::Value::String(s))) if s == code.api_code()));
                assert!(matches!(record.next(), Some(("message", codec::Value::String(s))) if s == code.summary()));
                assert!(matches!(record.next(), Some(("ok", codec::Value::Bool(false)))));
                assert!(matches!(record.next(), Some(("operation", codec::Value::String(s))) if s == operation.as_str()));
                assert!(matches!(record.next(), Some(("retryable", codec::Value::Bool(r))) if r == code.retryable()));
                assert!(record.next().is_none());
            }
            SessionEffect::SendTheme(dark) => assert_eq!(parsed.boolean("dark"), Some(*dark)),
            SessionEffect::SendTap(id) => assert_eq!(parsed.string("id"), Some(id.as_str())),
            _ => unreachable!(),
        }
    }
}
