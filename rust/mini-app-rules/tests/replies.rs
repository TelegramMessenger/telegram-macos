use loom_mini_app_rules::{reply, security};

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
