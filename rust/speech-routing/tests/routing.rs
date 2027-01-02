use telegram_speech_routing::{Route, Routing, Verdict, labels, ordered, resolve};

fn route_codes<'a>(route: &Route, codes: &[&'a str]) -> Vec<&'a str> {
    let languages: Vec<&str> = route.languages.iter().map(String::as_str).collect();
    let variants: Vec<(&str, &str)> = route.variants.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
    resolve(&languages, codes, &variants, |_| String::new())
}

#[test]
fn language_labels_and_variants() {
    assert_eq!(labels(&["nb-NO", "nn_NO", "en-US", "EN"]), Some(vec!["no".into(), "en".into()]));
    assert_eq!(labels(&["en", "en--US"]), None);
    assert_eq!(labels(&["en", "123"]), None);
    assert_eq!(labels(&[]), None);
    assert_eq!(ordered("en", &["en-US", "EN", "en", "en-GB"], "latn"), ["EN", "en-US", "en-GB"]);
    assert_eq!(
        resolve(&["uz", "en"], &["uz-Cyrl", "uz-Latn", "en"], &[("uz", "UZ-LATN")], |_| String::new()),
        ["uz-Latn", "en"]
    );
}

#[test]
fn starting_route_prefers_installed_matching_pack() {
    let routing = Routing::new(
        vec![
            ("a".into(), vec!["en".into(), "fr".into()]),
            ("b".into(), vec!["en".into(), "de".into()]),
            ("c".into(), vec!["no".into()]),
        ],
        vec!["b".into()],
        vec![],
    )
    .unwrap();
    let route = routing.starting(&["EN-us", "de", "en", "fr"], false).unwrap();
    assert_eq!(route.key, "b");
    assert_eq!(route.languages, ["en", "de"]);
    assert_eq!(routing.starting(&["xx"], false), None);
    assert_eq!(routing.starting(&["xx"], true).map(|r| r.key), Some("b".into()));
}

#[test]
fn route_switch_requires_installed_or_certain_evidence() {
    let routing = Routing::new(
        vec![("a".into(), vec!["en".into()]), ("b".into(), vec!["no".into()]), ("c".into(), vec!["fr".into()])],
        vec!["a".into(), "b".into()],
        vec![],
    )
    .unwrap();
    let initial = routing.starting(&["en"], false).unwrap();
    assert_eq!(routing.route_for("no", &initial, false).map(|r| r.key), Some("b".into()));
    assert_eq!(routing.route_for("fr", &initial, false), None);
    assert_eq!(routing.route_for("fr", &initial, true).map(|r| r.key), Some("c".into()));
    assert_eq!(routing.route_for("nospeech", &initial, true), None);
    assert_eq!(routing.route_for("xx", &initial, true), None);
}

#[test]
fn live_routing_only_uses_candidate_languages() {
    let routing = Routing::new(
        vec![("a".into(), vec!["en".into(), "fr".into()]), ("b".into(), vec!["de".into()])],
        vec!["a".into()],
        vec![],
    )
    .unwrap();
    let initial = routing.starting(&["en", "fr"], false).unwrap();
    let probabilities = [("en", 0.1), ("fr", 0.2), ("de", 0.6), ("other", 0.1)];
    assert_eq!(routing.route_among(&probabilities, &initial, true).map(|r| r.languages), Some(vec!["fr".into(), "en".into()]));
    assert_eq!(routing.route_among(&probabilities, &initial, false).map(|r| r.key), Some("b".into()));
}

#[test]
fn verdict_threshold_and_switch_hysteresis() {
    let verdict = |probability: f32, speech_seconds: f64, previous: Option<&str>| {
        Verdict { probabilities: &[("en", probability)], speech_seconds }.language(None, previous).map(str::to_owned)
    };
    let en = Some("en".to_owned());
    assert_eq!(verdict(1.0, 0.99, None), None);
    assert_eq!(verdict(0.84, 1.0, None), None);
    assert_eq!(verdict(0.85, 1.0, None), en);
    assert_eq!(verdict(0.75, 2.0, None), en);
    assert_eq!(verdict(0.6, 5.0, None), en);
    assert_eq!(verdict(0.5, 10.0, None), en);
    assert_eq!(verdict(0.79, 10.0, Some("fr")), None);
    assert_eq!(verdict(0.8, 10.0, Some("fr")), en);
    assert_eq!(Verdict { probabilities: &[("other", 0.9), ("en", 0.1)], speech_seconds: 10.0 }.language(None, None), None);
    assert_eq!(Verdict { probabilities: &[("fr", 0.9), ("en", 0.9)], speech_seconds: 10.0 }.language(None, None), Some("en"));
}

#[test]
fn changing_uzbek_script_only_invalidates_uzbek_captions() {
    let codes = ["uz-Cyrl", "uz-Latn"];
    let cyrl_routing = Routing::new(
        vec![("pack".into(), vec!["uz".into(), "en".into()])],
        vec!["pack".into()],
        vec![("uz".into(), "uz-Cyrl".into())],
    )
    .unwrap();
    let cyrillic = cyrl_routing.caption_route("uz").unwrap();
    let english = cyrl_routing.caption_route("en").unwrap();
    assert_eq!(route_codes(&cyrillic, &codes), ["uz-Cyrl"]);

    let latn_routing = Routing::new(
        vec![("pack".into(), vec!["uz".into(), "en".into()])],
        vec!["pack".into()],
        vec![("uz".into(), "uz-Latn".into())],
    )
    .unwrap();
    let latin = latn_routing.caption_route("uz").unwrap();
    assert_ne!(latin, cyrillic);
    assert_eq!(latin.key, cyrillic.key);
    assert_eq!(route_codes(&latin, &codes), ["uz-Latn"]);
    assert_eq!(latn_routing.caption_route("en"), Some(english));
    assert_eq!(latn_routing.caption_route("uz-Cyrl"), Some(latin));

    let back_routing = Routing::new(
        vec![("pack".into(), vec!["uz".into(), "en".into()])],
        vec!["pack".into()],
        vec![("uz".into(), "uz-Cyrl".into())],
    )
    .unwrap();
    assert_eq!(back_routing.caption_route("uz"), Some(cyrillic));
}
