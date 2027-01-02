#![forbid(unsafe_code)]

use telegram_app_manifest::{
    CallTarget, DEFAULT_HEIGHT, DEFAULT_WIDTH, Decision, DenyReason, Failure, MAX_ARGUMENTS,
    MAX_EMIT_BYTES, MAX_ICON_BYTES, MAX_MANIFEST_BYTES, MAX_PENDING_CALLS, MAX_PERMISSIONS,
    MAX_SOURCE_BYTES, MAX_SUBSCRIPTIONS, MAX_TITLE_CHARACTERS, Manifest, OPEN_CHAT_FUNCTION,
    Policy, ReadTarget, RequestKind, filter_grants, icon_size, valid_id, valid_open_chat_arguments,
    valid_source, valid_title,
};
use telegram_script_arguments::{Kind, Parameter, Value};

const ALLOWED: &[&str] = &[
    "chats.read",
    "messages.read",
    "contacts.read",
    "profile.read",
    "messages.write",
    "messages.markRead",
    "drafts.write",
    "chats.write",
    "chats.mute",
    "chats.mute.scheduled",
    "contacts.write",
];

const CHATS_FILTERED_PARAMS: &[Parameter] = &[
    Parameter { kind: Kind::ChatFilter, omittable: true, nullable: true },
    Parameter { kind: Kind::Int32, omittable: true, nullable: true },
    Parameter { kind: Kind::Count, omittable: true, nullable: true },
];

const MESSAGES_HISTORY_PARAMS: &[Parameter] = &[
    Parameter { kind: Kind::PeerId, omittable: false, nullable: false },
];

#[test]
fn manifest_normalizes_permissions_and_roundtrips_json() {
    let manifest = Manifest::new(
        "chats-glance",
        "Chats Glance",
        &["chats.read", "chats.read", "messages.read"],
        DEFAULT_WIDTH,
        DEFAULT_HEIGHT,
        ALLOWED,
    )
    .unwrap();
    assert_eq!(manifest.permissions, ["chats.read", "messages.read"]);
    assert_eq!(manifest.width, DEFAULT_WIDTH);
    assert_eq!(manifest.height, DEFAULT_HEIGHT);
    assert_eq!(Manifest::parse(manifest.json().as_bytes(), ALLOWED), Ok(manifest));
}

#[test]
fn manifest_rejects_bad_identifiers_and_accepts_dotted_id() {
    let long = "a".repeat(49);
    for id in [
        "",
        "ab",
        "Chats",
        "1chats",
        "chats..glance",
        "chats--glance",
        "chats-",
        "chats.",
        "chats/glance",
        "../etc",
        long.as_str(),
        "chats glance",
    ] {
        assert!(!valid_id(id), "{id}");
        assert_eq!(
            Manifest::new(id, "T", &[], DEFAULT_WIDTH, DEFAULT_HEIGHT, ALLOWED),
            Err(Failure::InvalidId),
            "{id}"
        );
    }
    assert!(valid_id("org.example.glance2"));
    assert!(Manifest::new("org.example.glance2", "T", &[], DEFAULT_WIDTH, DEFAULT_HEIGHT, ALLOWED).is_ok());
}

#[test]
fn manifest_rejects_bad_titles() {
    let long = "x".repeat(MAX_TITLE_CHARACTERS + 1);
    for title in ["", " padded", "two\nlines", "tab\tinside", long.as_str()] {
        assert!(!valid_title(title), "{title:?}");
        assert_eq!(
            Manifest::new("chats-glance", title, &[], DEFAULT_WIDTH, DEFAULT_HEIGHT, ALLOWED),
            Err(Failure::InvalidTitle),
            "{title:?}"
        );
    }
}

#[test]
fn manifest_rejects_unknown_and_too_many_permissions() {
    assert_eq!(
        Manifest::new("chats-glance", "T", &["filesystem"], DEFAULT_WIDTH, DEFAULT_HEIGHT, ALLOWED),
        Err(Failure::UnknownPermission("filesystem".to_owned()))
    );
    assert_eq!(
        Manifest::new(
            "chats-glance",
            "T",
            &["network:example.com"],
            DEFAULT_WIDTH,
            DEFAULT_HEIGHT,
            ALLOWED
        ),
        Err(Failure::UnknownPermission("network:example.com".to_owned()))
    );
    let owned: Vec<String> = (0..=MAX_PERMISSIONS).map(|i| format!("perm.{i:02}")).collect();
    let many: Vec<&str> = owned.iter().map(String::as_str).collect();
    assert_eq!(many.len(), MAX_PERMISSIONS + 1);
    assert_eq!(
        Manifest::new("chats-glance", "T", &many, DEFAULT_WIDTH, DEFAULT_HEIGHT, &many),
        Err(Failure::TooManyPermissions)
    );
}

#[test]
fn manifest_rejects_window_sizes_out_of_range() {
    assert_eq!(
        Manifest::new("chats-glance", "T", &[], 100, DEFAULT_HEIGHT, ALLOWED),
        Err(Failure::InvalidSize)
    );
    assert_eq!(
        Manifest::new("chats-glance", "T", &[], DEFAULT_WIDTH, 5000, ALLOWED),
        Err(Failure::InvalidSize)
    );
    assert_eq!(
        Manifest::new("chats-glance", "T", &[], 239, 160, ALLOWED),
        Err(Failure::InvalidSize)
    );
    assert_eq!(
        Manifest::new("chats-glance", "T", &[], 1601, 1200, ALLOWED),
        Err(Failure::InvalidSize)
    );
    assert!(Manifest::new("chats-glance", "T", &[], 240, 160, ALLOWED).is_ok());
    assert!(Manifest::new("chats-glance", "T", &[], 1600, 1200, ALLOWED).is_ok());
}

#[test]
fn manifest_strict_json_rejects_malformed_types_extra_keys_and_oversized_payload() {
    let good = br#"{"id": "chats-glance", "title": "Chats Glance", "permissions": ["chats.read"], "width": 340}"#;
    let parsed = Manifest::parse(good, ALLOWED).unwrap();
    assert_eq!(parsed.width, 340);
    assert_eq!(parsed.height, DEFAULT_HEIGHT);

    let bad: &[&[u8]] = &[
        br#"{"id": "chats-glance", "title": "T", "entry": "main.loomb"}"#,
        br#"{"id": "chats-glance", "title": "T", "width": true}"#,
        br#"{"id": "chats-glance", "title": "T", "width": 340.5}"#,
        br#"{"id": "chats-glance", "title": "T", "permissions": "chats.read"}"#,
        br#"{"title": "T"}"#,
        br#"["chats-glance"]"#,
        b"not json",
        br#"{"id": "chats-glance", "title": "T", "height": false}"#,
    ];
    for bytes in bad {
        assert_eq!(Manifest::parse(bytes, ALLOWED), Err(Failure::InvalidManifest));
    }
    assert_eq!(
        Manifest::parse(&vec![b' '; MAX_MANIFEST_BYTES + 1], ALLOWED),
        Err(Failure::InvalidManifest)
    );
}

#[test]
fn manifest_icon_checks_png_signature_pixel_range_and_byte_limit() {
    let mut icon = b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\x01\0\0\0\x01\0".to_vec();
    assert_eq!(icon_size(&icon), Some((256, 256)));
    assert_eq!(icon_size(b"GIF89a"), None);

    let mut huge = icon.clone();
    huge[16..20].copy_from_slice(&[0, 0, 0x10, 0]);
    assert_eq!(icon_size(&huge), None);

    let mut tiny = icon.clone();
    tiny[16..20].copy_from_slice(&[0, 0, 0, 15]);
    assert_eq!(icon_size(&tiny), None);

    icon.resize(MAX_ICON_BYTES, 0);
    assert_eq!(icon_size(&icon), Some((256, 256)));
    icon.push(0);
    assert_eq!(icon_size(&icon), None);
}

#[test]
fn manifest_source_checks_empty_nul_and_byte_limit() {
    assert!(valid_source("Text(\"hi\")"));
    assert!(!valid_source(""));
    assert!(!valid_source("a\0b"));
    assert!(valid_source(&"a".repeat(MAX_SOURCE_BYTES)));
    assert!(!valid_source(&"a".repeat(MAX_SOURCE_BYTES + 1)));
}

#[test]
fn policy_limits_match_exact_constants() {
    assert_eq!(OPEN_CHAT_FUNCTION, "plugin.openChat");
    assert_eq!(MAX_SUBSCRIPTIONS, 16);
    assert_eq!(MAX_PENDING_CALLS, 8);
    assert_eq!(MAX_ARGUMENTS, 8);
    assert_eq!(MAX_EMIT_BYTES, 2 << 20);
    assert_eq!(DenyReason::UnknownFunction.as_str(), "unknownFunction");
    assert_eq!(DenyReason::PermissionDenied.as_str(), "permissionDenied");
    assert_eq!(DenyReason::InvalidArguments.as_str(), "invalidArguments");
    assert_eq!(DenyReason::ReadsUseSubscribe.as_str(), "readsUseSubscribe");
}

#[test]
fn policy_reads_require_matching_grant() {
    let reader = Policy::new(&["chats.read"], ALLOWED);
    let filtered = ReadTarget { permission: "chats.read", parameters: CHATS_FILTERED_PARAMS };
    let unread = ReadTarget { permission: "chats.read", parameters: &[] };
    let history = ReadTarget { permission: "messages.read", parameters: MESSAGES_HISTORY_PARAMS };

    assert_eq!(
        reader.subscribe(Some(filtered), Some(&[Value::Text("unread"), Value::Null, Value::Int(12)])),
        Decision::Allow(RequestKind::Read)
    );
    assert_eq!(reader.subscribe(Some(unread), Some(&[])), Decision::Allow(RequestKind::Read));
    assert_eq!(
        reader.subscribe(Some(history), Some(&[Value::Text("peer:0:9")])),
        Decision::Deny(DenyReason::PermissionDenied)
    );
    assert_eq!(
        Policy::new(&[], ALLOWED).subscribe(
            Some(ReadTarget { permission: "chats.read", parameters: CHATS_FILTERED_PARAMS }),
            Some(&[])
        ),
        Decision::Deny(DenyReason::PermissionDenied)
    );
}

#[test]
fn policy_reads_reject_unknown_functions_bad_arguments_and_over_limit_args() {
    let reader = Policy::new(&["chats.read"], ALLOWED);
    assert_eq!(reader.subscribe(None, Some(&[])), Decision::Deny(DenyReason::UnknownFunction));
    assert_eq!(
        reader.subscribe(None, Some(&[Value::Text("peer:0:9")])),
        Decision::Deny(DenyReason::UnknownFunction)
    );
    assert_eq!(
        reader.subscribe(
            Some(ReadTarget { permission: "chats.read", parameters: CHATS_FILTERED_PARAMS }),
            Some(&[Value::Int(42)])
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    let nine_nulls = vec![Value::Null; MAX_ARGUMENTS + 1];
    assert_eq!(
        reader.subscribe(
            Some(ReadTarget { permission: "chats.read", parameters: CHATS_FILTERED_PARAMS }),
            Some(&nine_nulls)
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    let nine_params = vec![
        Parameter { kind: Kind::String, omittable: true, nullable: true };
        MAX_ARGUMENTS + 1
    ];
    assert_eq!(
        reader.subscribe(
            Some(ReadTarget { permission: "chats.read", parameters: &nine_params }),
            Some(&nine_nulls)
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
}

#[test]
fn policy_grants_intersect_manifest_approved_and_allowed_permissions() {
    let manifest = Manifest::new(
        "chats-glance",
        "Chats Glance",
        &["chats.read", "messages.read"],
        DEFAULT_WIDTH,
        DEFAULT_HEIGHT,
        ALLOWED,
    )
    .unwrap();
    let policy = Policy::for_manifest(&manifest, &["chats.read", "contacts.read"], ALLOWED);
    assert_eq!(policy.grants(), ["chats.read"]);
    assert!(Policy::for_manifest(&manifest, &[], ALLOWED).grants().is_empty());
    assert_eq!(
        Policy::new(&["chats.read", "root", "network:evil.example"], ALLOWED).grants(),
        ["chats.read"]
    );
    assert_eq!(filter_grants(&[], ALLOWED), Vec::<String>::new());
}

#[test]
fn policy_open_chat_requires_chat_or_message_grant_and_valid_peer_and_optional_message() {
    let reader = Policy::new(&["chats.read"], ALLOWED);
    let messages = Policy::new(&["messages.read"], ALLOWED);
    let contacts = Policy::new(&["contacts.read"], ALLOWED);

    assert_eq!(
        reader.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, Some(&[Value::Text("peer:2:42")])),
        Decision::Allow(RequestKind::OpenChat)
    );
    assert_eq!(
        messages.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, Some(&[Value::Text("peer:2:42")])),
        Decision::Allow(RequestKind::OpenChat)
    );
    assert_eq!(
        reader.call(
            OPEN_CHAT_FUNCTION,
            CallTarget::Unknown,
            2,
            Some(&[Value::Text("peer:2:42"), Value::Null])
        ),
        Decision::Allow(RequestKind::OpenChat)
    );
    assert_eq!(
        reader.call(
            OPEN_CHAT_FUNCTION,
            CallTarget::Unknown,
            2,
            Some(&[Value::Text("peer:2:42"), Value::Text("message:2:42:0:7")])
        ),
        Decision::Allow(RequestKind::OpenChat)
    );
    assert_eq!(
        contacts.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, Some(&[Value::Text("peer:2:42")])),
        Decision::Deny(DenyReason::PermissionDenied)
    );
    assert_eq!(
        reader.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, Some(&[Value::Text("not a peer")])),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        reader.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 0, Some(&[])),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        reader.call(
            OPEN_CHAT_FUNCTION,
            CallTarget::Unknown,
            2,
            Some(&[Value::Text("peer:2:42"), Value::Int(7)])
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        reader.call(
            OPEN_CHAT_FUNCTION,
            CallTarget::Unknown,
            2,
            Some(&[Value::Text("peer:2:42"), Value::Text("not a message")])
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        reader.call(
            OPEN_CHAT_FUNCTION,
            CallTarget::Unknown,
            3,
            Some(&[Value::Text("peer:2:42"), Value::Null, Value::Null])
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert!(!valid_open_chat_arguments(&[Value::Other]));
}

#[test]
fn policy_writes_require_accepted_grants_and_reads_cannot_be_called() {
    let reader = Policy::new(&["chats.read"], ALLOWED);
    let writer = Policy::new(&["chats.read", "messages.write"], ALLOWED);
    let send_target = CallTarget::Write { accepted_permissions: &["messages.write"] };
    let mark_read_target =
        CallTarget::Write { accepted_permissions: &["messages.write", "messages.markRead"] };

    assert_eq!(
        reader.call("telegram.write.sendText", send_target, 2, Some(&[Value::Text("peer:0:9"), Value::Text("hi")])),
        Decision::Deny(DenyReason::PermissionDenied)
    );
    assert_eq!(
        writer.call(
            "telegram.write.sendText",
            CallTarget::Write { accepted_permissions: &["messages.write"] },
            2,
            Some(&[Value::Text("peer:0:9"), Value::Text("hi")])
        ),
        Decision::Allow(RequestKind::Write)
    );
    assert_eq!(
        Policy::new(&["messages.markRead"], ALLOWED).call("telegram.write.markRead", mark_read_target, 1, Some(&[Value::Text("peer:0:9")])),
        Decision::Allow(RequestKind::Write)
    );
    assert_eq!(
        writer.call("telegram.chats.filtered", CallTarget::Read, 0, Some(&[])),
        Decision::Deny(DenyReason::ReadsUseSubscribe)
    );
    assert_eq!(
        writer.call("plugin.notify", CallTarget::Unknown, 1, Some(&[Value::Text("x")])),
        Decision::Deny(DenyReason::UnknownFunction)
    );
    assert_eq!(
        writer.call("network.get", CallTarget::Unknown, 1, Some(&[Value::Text("https://example.com")])),
        Decision::Deny(DenyReason::UnknownFunction)
    );
}

#[test]
fn policy_call_enforces_argument_limit_before_dispatch_and_handles_store_codec_arguments() {
    let writer = Policy::new(&["chats.read", "messages.write"], ALLOWED);
    assert_eq!(
        writer.call("plugin.notify", CallTarget::Unknown, MAX_ARGUMENTS + 1, None),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        writer.call(OPEN_CHAT_FUNCTION, CallTarget::Unknown, MAX_ARGUMENTS + 1, None),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        writer.call(
            "telegram.write.sendText",
            CallTarget::Write { accepted_permissions: &["messages.write"] },
            MAX_ARGUMENTS + 1,
            None
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        writer.call_store(
            "telegram.write.sendText",
            CallTarget::Write { accepted_permissions: &["messages.write"] },
            2,
            &[]
        ),
        Decision::Allow(RequestKind::Write)
    );
    assert_eq!(
        writer.call_store(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, &[]),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    assert_eq!(
        writer.subscribe_store(
            Some(ReadTarget { permission: "chats.read", parameters: CHATS_FILTERED_PARAMS }),
            1,
            &[]
        ),
        Decision::Deny(DenyReason::InvalidArguments)
    );
    let peer_list = [6, 1, 5, 9, b'p', b'e', b'e', b'r', b':', b'2', b':', b'4', b'2'];
    assert_eq!(
        writer.call_store(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 1, &peer_list),
        Decision::Allow(RequestKind::OpenChat)
    );
    assert_eq!(
        writer.call_store(OPEN_CHAT_FUNCTION, CallTarget::Unknown, 2, &peer_list),
        Decision::Deny(DenyReason::InvalidArguments)
    );
}
