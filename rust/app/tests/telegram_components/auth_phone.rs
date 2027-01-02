use super::*;
use language::{input, list, record};
use loom_compiler::language::Fields;
use loom_runtime::{
    environment::Environment,
    host::PureHost,
    session::Input,
    values::{Result, Values},
};

struct PhoneText;

impl PureHost for PhoneText {
    fn text_size(&self, text: &str, _: f64, _: i64) -> Option<([f64; 2], i64)> {
        Some(([8. * text.chars().count() as f64, 17.], 1))
    }
    fn reply(&self, _: &str, _: Values<'_>, _: &[loom_runtime::model::Value]) -> Result<Option<Input<'_>>> {
        Ok(None)
    }
}

fn country(id: &str) -> Value {
    let (name, code, sort, flag) = match id {
        "US" => ("United States", "1", "United States", "🇺🇸"),
        "GB" => ("United Kingdom", "44", "United Kingdom", "🇬🇧"),
        "CA" => ("Canada", "1", "Canada", ""),
        "CP" => ("Canada VoIP", "1", "Canada VoIP", ""),
        "CY" => ("Zypern", "357", "zypern", ""),
        "AT" => ("Österreich", "43", "osterreich", ""),
        "DE" => ("Deutschland", "49", "deutschland", ""),
        _ => panic!("unknown country {id}"),
    };
    let codes = record([
        ("code", code.into()),
        ("prefixes", if id == "CA" { list(["204"]) } else { Value::list(vec![]) }),
        ("patterns", list([if id == "GB" { "XXXX XXXXXX" } else { "XXX XXX XXXX" }])),
    ]);
    record([
        ("id", id.into()),
        ("name", name.into()),
        ("sortName", sort.into()),
        ("englishName", name.into()),
        ("flag", flag.into()),
        ("hidden", (id == "CP").into()),
        ("codes", list([codes])),
    ])
}

fn state(countries: &[&str], patch: &[(&str, Value)]) -> Value {
    let mut fields = record([
        ("ready", true.into()),
        ("locked", false.into()),
        ("error", "".into()),
        ("qrEnabled", false.into()),
        ("passkeyAvailable", false.into()),
        ("appName", "Telegram".into()),
        ("countries", list(countries.iter().map(|id| country(id)))),
        ("region", "US".into()),
        ("entry", Value::Null),
        ("external", "".into()),
    ]);
    if let Value::Record(ref mut r) = fields {
        for (key, value) in patch {
            r.set(key, value.clone());
        }
    }
    fields
}

fn phone(data: Value) -> (Page, SlotId, u64) {
    let screen = screen("AuthUI", "auth.phone");
    assert_eq!(screen.document.meta.get("analytics"), Some(&"auth.phone".into()));
    let calls = bindings(
        &screen,
        &["auth.step", "auth.submitPhone", "ui.focus", "auth.useQr", "auth.passkey", "ui.menu", "auth.clearError", "ui.pass"],
    );
    let mut p = Page::open(&screen.document, Trust::App, &[], &calls, Environment::default().with_pure_host(&PhoneText));
    let (slot, generation, args) = subscription(&p, "auth.step");
    assert_eq!(args, ["phone".into()]);
    p.session.step(&[Event::Source { slot, generation, value: input(&data) }]).unwrap();
    (p, slot, generation)
}

fn typed(p: &Page, code: &str, number: &str) {
    assert_eq!(p.value("code"), code.into());
    assert_eq!(p.value("number"), number.into());
}

fn selected(p: &Page, id: Option<&str>) {
    assert_eq!(p.value("country").string("id"), id);
}

fn focus(p: &Page, expected: &[Value]) {
    let calls: Vec<_> = p.performed().into_iter().filter(|a| a.0 == "ui.focus").map(|a| a.1).collect();
    if expected.is_empty() {
        assert!(calls.is_empty());
    } else {
        assert_eq!(calls, [expected]);
    }
}

#[test]
fn phone_fields_are_text_fields_with_labels() {
    let (p, _, _) = phone(state(&[], &[]));
    for (id, label) in [("phoneCode", "VoiceOver.Login.PhoneCountryCode"), ("phoneNumber", "VoiceOver.Login.PhoneNumber")] {
        let at = p.find(id).unwrap();
        assert!(p.kinds(NodeKind::TextField).contains(&at));
        assert_eq!(p.property(at, PropKey::AccessibilityLabel), Some(label.into()));
        assert_eq!(p.property(at, PropKey::Disabled), Some(false.into()));
    }
    assert_eq!(p.property(p.find("phoneNumber").unwrap(), PropKey::ContentType), Some("username".into()));
}

#[test]
fn waiting_step_picks_regions_country() {
    let (mut p, slot, generation) = phone(record([("ready", false.into())]));
    p.session
        .step(&[Event::Source { slot, generation, value: input(&state(&["GB", "US"], &[("region", "GB".into())])) }])
        .unwrap();
    selected(&p, Some("GB"));
    typed(&p, "+44", "");
    assert_eq!(p.value("edited"), false.into());
}

#[test]
fn type_before_countries_arrive() {
    let (mut p, slot, generation) = phone(state(&[], &[]));
    type_text(&mut p, "phoneNumber", "4");
    type_text(&mut p, "phoneCode", "+447700900123");
    selected(&p, None);
    p.session.step(&[Event::Source { slot, generation, value: input(&state(&["GB", "US"], &[])) }]).unwrap();
    selected(&p, Some("GB"));
    typed(&p, "+44", "7700 900123");
}

#[test]
fn number_field_starts_after_code() {
    let (mut p, _, _) = phone(state(&["US"], &[]));
    let widths = |p: &Page| {
        ["phoneCode", "phoneNumber"]
            .map(|id| p.property(p.find(id).unwrap(), PropKey::Width).unwrap().as_double().unwrap().round())
    };
    let short = widths(&p);
    type_text(&mut p, "phoneCode", "+1234");
    let long = widths(&p);
    assert!(long[0] > short[0]);
    assert_eq!(long.iter().sum::<f64>(), 250.);
    assert_eq!(short.iter().sum::<f64>(), 250.);
}

#[test]
fn next_and_return_submit_code_and_number() {
    let (mut p, _, _) = phone(state(&["US"], &[]));
    for id in ["phoneNumber", "next"] {
        p.tap(id);
        assert!(p.performed().is_empty());
    }
    type_text(&mut p, "phoneNumber", "5550100");
    focus(&p, &[]);
    assert_eq!(p.property(p.find("next").unwrap(), PropKey::Disabled), Some(false.into()));
    for id in ["phoneNumber", "next"] {
        p.tap(id);
        assert_eq!(p.performed(), [("auth.submitPhone".into(), vec!["+1555 010 0".into()])]);
    }
    p.tap("phoneCode");
    focus(&p, &["phoneNumber".into(), true.into()]);
    for (from, to) in [("phoneCode", "phoneNumber"), ("phoneNumber", "phoneCode")] {
        p.handle("fieldKey", &["tab".into(), from.into(), false.into(), Value::list(vec![])]);
        focus(&p, &[to.into(), true.into()]);
    }
}

#[test]
fn formats_and_caps_number_as_you_type() {
    let (mut p, _, _) = phone(state(&["US", "GB"], &[]));
    for (text, number) in [
        ("5551", "555 1"),
        ("555", "555 "),
        ("555", "555"),
        ("55", "55"),
        ("5955 123", "595 512 3"),
        ("555123456789012345678", "555 123 456789012"),
    ] {
        type_text(&mut p, "phoneNumber", text);
        typed(&p, "+1", number);
    }
    type_text(&mut p, "phoneNumber", "");
    focus(&p, &[]);
    p.act("phoneNumber", PropKey::OnRemove, &[]);
    focus(&p, &["phoneCode".into()]);
}

#[test]
fn unique_code_picks_country_and_moves_on() {
    let (mut p, _, _) = phone(state(&["US", "GB"], &[("region", "ZZ".into())]));
    typed(&p, "+", "");
    assert!(p.texts().contains(&"Login.InvalidCountryCode".into()));
    type_text(&mut p, "phoneCode", "+1");
    selected(&p, Some("US"));
    focus(&p, &["phoneNumber".into(), true.into()]);
    type_text(&mut p, "phoneCode", "+447700900123");
    typed(&p, "+44", "7700 900123");
    selected(&p, Some("GB"));
    focus(&p, &["phoneNumber".into()]);
    type_text(&mut p, "phoneCode", "+88888888");
    selected(&p, None);
    typed(&p, "+88888888", "7700 900123");
    type_text(&mut p, "phoneNumber", "1555");
    typed(&p, "+1555", "");
    focus(&p, &["phoneCode".into()]);
}

#[test]
fn shared_code_waits_for_number() {
    let (mut p, _, _) = phone(state(&["US", "CA"], &[("region", "ZZ".into())]));
    type_text(&mut p, "phoneCode", "+1");
    selected(&p, Some("US"));
    focus(&p, &[]);
    type_text(&mut p, "phoneNumber", "2045550142");
    selected(&p, Some("CA"));
    type_text(&mut p, "phoneNumber", "2125550142");
    selected(&p, Some("US"));
}

#[test]
fn digits_from_other_keyboards_become_latin() {
    for zero in [0x660, 0x6F0, 0x966, 0x1E950] {
        let digits =
            |s: &str| s.chars().map(|c| c.to_digit(10).and_then(|d| char::from_u32(zero + d)).unwrap_or(c)).collect::<String>();
        let (mut p, _, _) = phone(state(&["US", "GB"], &[]));
        type_text(&mut p, "phoneNumber", &digits("5955123"));
        typed(&p, "+1", "595 512 3");
        type_text(&mut p, "phoneNumber", "");
        type_text(&mut p, "phoneCode", &digits("+447700900123"));
        typed(&p, "+44", "7700 900123");
    }
}

#[test]
fn entry_and_single_external_number_cannot_overwrite_later_edits() {
    let data = |number: &str, external: &str| {
        state(
            &["US", "GB"],
            &[
                ("region", "GB".into()),
                ("entry", record([("code", 1.into()), ("number", number.into())])),
                ("external", external.into()),
            ],
        )
    };
    let (mut p, slot, generation) = phone(data("5550100123", ""));
    typed(&p, "+1", "555 010 0123");
    for (number, external) in [("5550100123", "+447700900123"), ("5", "+15550100123")] {
        p.session.step(&[Event::Source { slot, generation, value: input(&data(number, external)) }]).unwrap();
        typed(&p, "+44", "7700 900123");
    }
}

fn menu(p: &mut Page) -> Value {
    p.tap("country");
    let calls = p.performed();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].0, "ui.menu");
    assert_eq!(calls[0].1[0], "countryPicked".into());
    calls[0].1[1].clone()
}

#[test]
fn picked_country_keeps_its_code_when_countries_return() {
    let data = |ids: &[&str]| state(ids, &[("entry", record([("code", 44.into()), ("number", "".into())]))]);
    let (mut p, slot, generation) = phone(data(&["US", "CA", "GB"]));
    typed(&p, "+44", "");
    menu(&mut p);
    p.handle("countryPicked", &["CA".into()]);
    typed(&p, "+1", "");
    p.session.step(&[Event::Source { slot, generation, value: input(&data(&["GB", "CA", "US"])) }]).unwrap();
    selected(&p, Some("CA"));
    type_text(&mut p, "phoneNumber", "2125550142");
    selected(&p, Some("CA"));
    typed(&p, "+1", "212 555 0142");
}

#[test]
fn locked_step_disables_fields_ignores_next_and_shows_spinner() {
    let (mut p, slot, generation) = phone(state(&[], &[("locked", true.into())]));
    for id in ["next", "phoneCode", "phoneNumber"] {
        assert_eq!(p.property(p.find(id).unwrap(), PropKey::Disabled), Some(true.into()));
    }
    p.tap("next");
    assert!(p.performed().is_empty());
    let spinner = |p: &Page| {
        let next = p.find("next").unwrap();
        p.kinds(NodeKind::InfiniteProgress).into_iter().find(|&at| {
            std::iter::successors(Some(at), |&i| p.session.instances()[i].parent.map(|n| n as usize)).any(|i| i == next)
        })
    };
    assert_eq!(p.property(spinner(&p).unwrap(), PropKey::AccessibilityLabel), Some("VoiceOver.Common.Loading".into()));
    p.session.step(&[Event::Source { slot, generation, value: input(&state(&[], &[])) }]).unwrap();
    assert_eq!(spinner(&p), None);
}

#[test]
fn qr_replaces_next_until_typing() {
    let qr = [("qrEnabled", true.into())];
    let (mut p, slot, generation) = phone(state(&[], &qr));
    assert!(p.find("next").is_none() && p.find("passkey").is_none());
    p.tap("qr");
    assert_eq!(p.performed(), [("auth.useQr".into(), vec![])]);
    p.session.step(&[Event::Source { slot, generation, value: input(&state(&["US"], &qr)) }]).unwrap();
    type_text(&mut p, "phoneNumber", "5");
    assert!(p.find("qr").is_none() && p.find("next").is_some());
    type_text(&mut p, "phoneNumber", "");
    assert!(p.find("qr").is_some());
    assert!(phone(state(&[], &[])).0.find("qr").is_none());
}

#[test]
fn passkey_under_qr() {
    let (mut p, _, _) = phone(state(&[], &[("qrEnabled", true.into()), ("passkeyAvailable", true.into())]));
    p.tap("passkey");
    assert_eq!(p.performed(), [("auth.passkey".into(), vec![])]);
}

#[test]
fn every_phone_error_has_its_text() {
    for (error, text) in [
        ("invalidPhoneNumber", "PHONE_NUMBER_INVALID"),
        ("limitExceeded", "Login.FloodWait"),
        ("phoneBanned", "Login.New.PhoneBannedError"),
        ("generic", "UnknownError"),
        ("phoneLimitExceeded", "Login.FloodWait"),
        ("codeExpired", "PHONE_CODE_EXPIRED"),
        ("timeout", "Email.NetworkError"),
        ("appOutdated", "Login.Error.AppOutdated"),
    ] {
        let (p, _, _) = phone(state(&[], &[("error", error.into())]));
        assert!(p.texts().contains(&text.into()), "{error}");
    }
}

#[test]
fn header() {
    let (p, _, _) = phone(state(&[], &[]));
    assert!(p.texts().contains(&"Telegram".into()));
    assert!(p.texts().contains(&"Login.New.PhoneNumber".into()));
}

#[test]
fn country_picker_lists_latest_visible_countries_and_selects_one() {
    let region = [("region", "GB".into())];
    let (mut p, slot, generation) = phone(state(&["GB"], &region));
    assert!(p.texts().contains(&"🇬🇧 United Kingdom".into()));
    let gb = record([("id", "GB".into()), ("title", "🇬🇧 United Kingdom +44".into())]);
    assert_eq!(menu(&mut p), list([gb.clone()]));
    p.session.step(&[Event::Source { slot, generation, value: input(&state(&["GB", "US", "CP"], &region)) }]).unwrap();
    let choices = menu(&mut p);
    p.handle("countryPicked", &["US".into()]);
    assert_eq!(choices, list([gb, record([("id", "US".into()), ("title", "🇺🇸 United States +1".into())])]));
    assert!(p.texts().contains(&"🇺🇸 United States".into()));
    typed(&p, "+1", "");
}

#[test]
fn country_menu_sorts_by_folded_localized_name() {
    let (mut p, _, _) = phone(state(&["CY", "AT", "DE"], &[]));
    assert_eq!(menu(&mut p).as_list().unwrap().iter().map(|v| v.string("id").unwrap()).collect::<Vec<_>>(), ["DE", "AT", "CY"]);
}
