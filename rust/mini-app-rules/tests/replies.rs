use loom_mini_app_rules::{json, reply, security};

#[test]
fn a_whole_number_has_no_point_and_a_small_one_an_exponent() {
    let event = reply::safe_area_changed(44.0, 0.5, f64::NAN, 0.000015);
    assert_eq!(event.data, "{\"bottom\":0.5,\"left\":0,\"right\":1.5e-05,\"top\":44}");
}

#[test]
fn a_sensitive_answer_goes_only_to_its_origin() {
    let origin = security::origin(Some("HTTPS"), Some("Example.com"), Some(443));
    assert_eq!(origin.as_deref(), Some("https://example.com"));
    assert_eq!(security::response_script("phone_requested", None, false, None), None);
    assert!(!security::accepts("web_app_data_send", false, false, &[], None, None));
}

#[test]
fn a_sign_that_needs_an_escape_is_found_wherever_it_stands() {
    let inside = |text: String| text[1..text.len() - 1].to_owned();
    let signs = [
        "\"", "\\", "/", "\n", "\r", "\t", "\u{8}", "\u{c}", "\u{0}", "\u{1f}", "\u{2028}", "\u{2029}", "\u{2027}", "€",
    ];
    for sign in signs {
        for before in 0..40 {
            let text = format!("{}{sign}{}{sign}", "a".repeat(before), "é".repeat(before % 5));
            for quote in [loom_mini_app_rules::text::json_string, loom_mini_app_rules::text::script_string] {
                let one_by_one: String = text.chars().map(|one| inside(quote(&one.to_string()))).collect();
                assert_eq!(inside(quote(&text)), one_by_one);
            }
        }
    }
    let json_string = loom_mini_app_rules::text::json_string;
    let script_string = loom_mini_app_rules::text::script_string;
    assert_eq!(json_string("a/\u{1}\u{2028}"), "\"a/\\u0001\\u2028\"");
    assert_eq!(script_string("a/\u{1}\u{2028}"), "\"a\\/\\u0001\u{2028}\"");
}

#[test]
fn while_the_window_is_hidden_only_requests_that_show_nothing_run() {
    for event in ["web_app_ready", "web_app_setup_main_button", "web_app_secure_storage_get_key"] {
        assert!(security::works_while_hidden(event), "{event}");
    }
    for event in ["web_app_request_phone", "web_app_open_popup", "web_app_secure_storage_restore_key", "web_app", ""] {
        assert!(!security::works_while_hidden(event), "{event}");
    }
}

#[test]
fn secure_storage_key_received_uses_snake_case_can_restore() {
    let restorable = reply::storage_key_received(reply::StorageKind::Secure, "r1", None, true);
    assert_eq!(restorable.name, "secure_storage_key_received");
    let body = json::object(restorable.data.as_bytes()).unwrap();
    assert_eq!(body.get("req_id").and_then(json::Json::string), Some("r1"));
    assert!(matches!(body.get("value"), Some(json::Json::Null)));
    assert_eq!(body.get("can_restore").and_then(json::Json::boolean), Some(true));
    assert!(body.get("canRestore").is_none());
    let plain = reply::storage_key_received(reply::StorageKind::Secure, "r2", None, false);
    assert!(json::object(plain.data.as_bytes()).unwrap().get("can_restore").is_none());
}

#[test]
fn safe_area_and_content_safe_area_use_distinct_event_names() {
    let safe = reply::safe_area_changed(60.0, 0.0, 0.0, 0.0);
    assert_eq!(safe.name, "safe_area_changed");
    assert_eq!(safe.data, r#"{"bottom":0,"left":0,"right":0,"top":60}"#);
    let content = reply::content_safe_area_changed(0.0, 0.0, 0.0, 0.0);
    assert_eq!(content.name, "content_safe_area_changed");
    assert_eq!(content.data, r#"{"bottom":0,"left":0,"right":0,"top":0}"#);
}

#[test]
fn biometry_info_safely_escapes_and_falls_back_when_nil() {
    let hostile = "dev\"}, alert(\"xss\"), {\"x\":\"\u{2028}\u{2029}\0\n\t\\";
    let escaped = reply::biometry_info(true, "face", true, true, false, Some(hostile));
    assert_eq!(escaped.name, "biometry_info_received");
    assert!(!escaped.data.contains('\u{2028}'));
    assert!(!escaped.data.contains('\u{2029}'));
    let parsed = json::object(escaped.data.as_bytes()).unwrap();
    assert_eq!(parsed.get("device_id").and_then(json::Json::string), Some(hostile));
    let fallback = reply::biometry_info(false, "unknown", false, false, false, None);
    let fallback_json = json::object(fallback.data.as_bytes()).unwrap();
    assert_eq!(fallback_json.get("device_id").and_then(json::Json::string), Some(""));
}

#[test]
fn all_replies_produce_valid_json_and_response_script() {
    let events = [
        reply::theme_changed(&[("bg_color", "#FFFFFF"), ("text_color", "#000000")]),
        reply::fullscreen_changed(true),
        reply::popup_closed(None),
        reply::popup_closed(Some("")),
        reply::popup_closed(Some("ok")),
        reply::biometry_token_updated("updated"),
        reply::biometry_auth_requested("authorized", Some("tok\"en")),
        reply::file_download_requested("downloading"),
        reply::write_access_requested(true),
        reply::phone_requested(false),
        reply::clipboard_text_received("c1", Some("a\nb")),
        reply::clipboard_text_received("c2", None),
        reply::storage_key_saved(reply::StorageKind::Device, "s1"),
        reply::storage_key_restored("s2", Some("sec")),
        reply::storage_cleared(reply::StorageKind::Secure, "s3"),
        reply::storage_failed(reply::StorageKind::Secure, "s4", reply::StorageFailure::StorageNotEmpty),
        reply::custom_method_invoked("m1", r#"{"ok":true}"#),
        reply::custom_method_invoked("m2", "42"),
        reply::custom_method_invoked("m3", "not-json"),
        reply::custom_method_failed("m4", "UNKNOWN_ERROR"),
        reply::invoice_closed("inv", "paid"),
        reply::requested_chat("rc1", true),
        reply::requested_chat("rc2", false),
        reply::prepared_message_failed("USER_DECLINED"),
        reply::emoji_status_failed("DURATION_INVALID"),
        reply::emoji_status_access_requested("allowed"),
    ];
    for event in &events {
        assert!(json::object(event.data.as_bytes()).is_some(), "{} => {}", event.name, event.data);
        assert!(
            security::response_script(&event.name, Some(&event.data), false, Some("https://shop.example")).is_some(),
            "{}",
            event.name
        );
    }
    assert_eq!(reply::popup_closed(None).data, "{}");
    assert_eq!(json::object(reply::popup_closed(Some("")).data.as_bytes()).unwrap().get("button_id").and_then(json::Json::string), Some(""));
    assert_eq!(json::object(reply::custom_method_invoked("m2", "42").data.as_bytes()).unwrap().get("result").map(json::Json::written), Some("42".to_owned()));
}

#[test]
fn a_sensitive_request_needs_its_origin_in_the_main_frame() {
    let events = [
        "web_app_biometry_request_auth",
        "web_app_biometry_update_token",
        "web_app_secure_storage_get_key",
        "web_app_device_storage_get_key",
        "web_app_request_phone",
        "web_app_read_text_from_clipboard",
        "web_app_invoke_custom_method",
        "web_app_open_tg_link",
        "web_app_verify_age",
        "web_app_request_chat",
        "web_app_request_location",
    ];
    let own = Some("https://bot.example");
    let other = Some("https://other.example");
    let trusted = ["https://bot.example"];
    for event in events {
        for same_origin in [false, true] {
            assert!(security::accepts(event, same_origin, true, &trusted, own, own), "{event}");
            assert!(!security::accepts(event, same_origin, false, &trusted, own, own), "{event}");
            assert!(!security::accepts(event, same_origin, true, &trusted, other, own), "{event}");
            assert!(!security::accepts(event, same_origin, true, &trusted, own, other), "{event}");
            assert!(!security::accepts(event, same_origin, true, &[], None, None), "{event}");
        }
    }
}

#[test]
fn another_site_keeps_only_the_requests_that_are_not_sensitive() {
    let trusted = ["https://bot.example"];
    let external = Some("https://external.example");
    for event in ["web_app_close", "web_app_ready", "web_app_open_link", "web_app_request_viewport"] {
        assert!(security::accepts(event, false, true, &trusted, external, external), "{event}");
        assert!(!security::accepts(event, true, true, &trusted, external, external), "{event}");
    }
}

#[test]
fn an_origin_drops_the_usual_port_and_needs_a_web_address() {
    let cases = [
        (Some("HTTPS"), Some("BOT.EXAMPLE"), Some(443), Some("https://bot.example")),
        (Some("https"), Some("bot.example"), Some(8443), Some("https://bot.example:8443")),
        (Some("https"), Some("::1"), Some(443), Some("https://[::1]")),
        (Some("file"), Some(""), None, None),
        (Some("data"), None, None, None),
        (Some(""), Some("bot.example"), None, None),
    ];
    for (scheme, host, port, expected) in cases {
        assert_eq!(security::origin(scheme, host, port).as_deref(), expected, "{scheme:?} {host:?}");
    }
}

#[test]
fn a_sensitive_answer_stays_away_from_an_external_page() {
    let trusted = "https://bot.example";
    let external = Some("https://external.example");
    for event in [
        "biometry_auth_requested",
        "biometry_info_received",
        "secure_storage_key_received",
        "device_storage_key_received",
        "clipboard_text_received",
        "custom_method_invoked",
        "location_requested",
    ] {
        assert!(!security::permits_response(event, false, &[trusted], external), "{event}");
        assert_eq!(security::response_script(event, Some("{}"), false, None), None, "{event}");
        assert_eq!(
            security::response_script(event, Some("{token: 'private'}"), false, Some(trusted)),
            Some(format!(
                "if (window.location.origin === \"https:\\/\\/bot.example\") {{ \
                 window.TelegramGameProxy.receiveEvent(\"{event}\", {{token: 'private'}}) }}"
            ))
        );
    }
    let both = ["https://example.com", "https://www.example.com"];
    let permits = |current| security::permits_response("secure_storage_key_received", false, &both, current);
    assert!(permits(Some("https://www.example.com")));
    assert!(!permits(Some("https://auth.example.com")));
    assert!(!permits(None));
}

#[test]
fn a_rejected_request_is_answered_without_its_secrets() {
    let cases = [
        ("web_app_biometry_request_auth", r#"{}"#, "biometry_auth_requested"),
        ("web_app_biometry_update_token", r#"{"token":"secret"}"#, "biometry_token_updated"),
        ("web_app_secure_storage_get_key", r#"{"req_id":"r1","key":"k"}"#, "secure_storage_failed"),
        ("web_app_device_storage_save_key", r#"{"req_id":"r2","key":"k","value":"v"}"#, "device_storage_failed"),
        ("web_app_read_text_from_clipboard", r#"{"req_id":"r3"}"#, "clipboard_text_received"),
        ("web_app_invoke_custom_method", r#"{"req_id":"r4","method":"m"}"#, "custom_method_invoked"),
        ("web_app_request_chat", r#"{"req_id":"r5"}"#, "requested_chat_failed"),
        ("web_app_request_phone", r#"{}"#, "phone_requested"),
        ("web_app_open_invoice", r#"{"slug":"s"}"#, "invoice_closed"),
        ("web_app_send_prepared_message", r#"{"id":"x"}"#, "prepared_message_failed"),
    ];
    for (event, data, name) in cases {
        let payload = json::object(data.as_bytes());
        let reply = security::rejection(event, payload.as_ref()).unwrap();
        assert_eq!(reply.name, name, "{event}");
        assert!(!reply.data.contains("secret") && !reply.data.contains("\"v\""), "{}", reply.data);
        if let Some(request) = payload.as_ref().and_then(|payload| payload.get("req_id")).and_then(json::Json::string) {
            assert!(reply.data.contains(request), "{event}");
        }
    }
    for (event, data) in [("web_app_secure_storage_get_key", r#"{"key":"k"}"#), ("web_app_data_send", r#"{}"#)] {
        assert!(security::rejection(event, json::object(data.as_bytes()).as_ref()).is_none(), "{event}");
    }
}
