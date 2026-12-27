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
