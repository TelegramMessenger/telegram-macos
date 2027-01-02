mod support;

use telegram_speech_routing::{
    CaptionSelection, Routing, Verdict, allows_download, language_code, should_refresh, speech_only,
};

#[test]
fn the_answers_of_swift_are_repeated() {
    for (number, line) in include_str!("swift.txt").lines().enumerate() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(support::answer(case).as_deref(), Some(expected), "case {number}");
    }
}

#[test]
fn what_it_does_not_answer_for_is_left_to_the_caller() {
    assert_eq!(language_code("nb_NO").as_deref(), Some("no"));
    assert_eq!(language_code("ру-RU"), None);
    assert!(Routing::new(vec![("é".into(), Vec::new())], Vec::new(), Vec::new()).is_none());
    assert!(Routing::new(vec![("a".into(), Vec::new()), ("a".into(), Vec::new())], Vec::new(), Vec::new()).is_none());
    for seconds in [f64::NAN, f64::INFINITY, 1e300] {
        let verdict = Verdict { probabilities: &[("en", 1.0)], speech_seconds: seconds };
        assert_eq!(verdict.language(None, None), None, "{seconds}");
    }
    assert_eq!(Verdict { probabilities: &[("en", f32::NAN)], speech_seconds: 10.0 }.language(None, None), None);
    assert!(speech_only(&[0.0, f32::NAN]).is_none());
    assert_eq!(speech_only(&[]), Some(Vec::new()));
}

#[test]
fn the_score_comes_first_then_installation_candidates_and_key() {
    let groups = vec![("z".into(), vec!["en".into(), "ru".into()]), ("a".into(), vec!["fr".into()])];
    let tie = [("en", 0.25), ("fr", 0.5), ("ru", 0.25)];
    for groups in [groups.clone(), groups.into_iter().rev().collect()] {
        let local = Routing::new(groups.clone(), vec!["a".into()], vec![]).unwrap();
        let current = local.starting(&["en"], false).unwrap();
        assert_eq!(local.route_among(&tie, &current, false).unwrap().key, "a");
        assert_eq!(local.route_among(&tie, &current, true).unwrap().key, "z");
        let winner = local.route_among(&[("fr", 0.25), ("ru", 0.5)], &current, false).unwrap();
        assert_eq!(winner.key, "z");
        assert_eq!(winner.languages, ["ru", "en"]);

        let remote = Routing::new(groups, vec![], vec![]).unwrap();
        assert_eq!(remote.route_among(&tie, &current, false).unwrap().key, "z");
        let empty = remote.starting(&[], true).unwrap();
        assert_eq!(remote.route_among(&tie, &empty, false).unwrap().key, "a");
    }
}

#[test]
fn a_route_needs_positive_supported_evidence() {
    let routing = Routing::new(vec![("a".into(), vec!["en".into()])], vec![], vec![]).unwrap();
    let current = routing.starting(&[], true).unwrap();
    assert_eq!(routing.route_among(&[], &current, false), None);
    assert_eq!(routing.route_among(&[("en", 0.099), ("other", 0.9)], &current, false), None);
    assert_eq!(routing.route_among(&[("en", 0.5), ("fr", f32::NAN)], &current, false), None);
    assert_eq!(routing.route_among(&[("en", f32::INFINITY)], &current, false), Some(current));
}

#[test]
fn saved_variant_survives_a_change_of_locale_separator() {
    use telegram_speech_routing::resolve;
    let selected = |codes: &[&'static str], saved| resolve(&["uz"], codes, &[("uz", saved)], |_| "latn".into());
    assert_eq!(selected(&["uz-Latn", "uz-Cyrl"], "uz_CYRL"), ["uz-Cyrl"]);
    assert_eq!(selected(&["uz_Latn", "uz_Cyrl"], "uz-Cyrl"), ["uz_Cyrl"]);
    assert_eq!(selected(&["uz_Cyrl", "uz-Cyrl"], "uz-Cyrl"), ["uz-Cyrl"]);
    assert_eq!(selected(&["uz-Latn", "uz-Cyrl"], "uz_Cyrl_UZ"), ["uz-Latn"]);
}

#[test]
fn language_choices_keep_spelling_aliases_and_preference_order() {
    use telegram_speech_routing::{ordered, resolve};
    let codes = ["en", "NB-no", "nn", "nb-NO", "NO", "zh_Hant", "zh_hans"];
    assert_eq!(ordered("no", &codes, ""), ["NO", "NB-no", "nn"]);
    assert_eq!(ordered("zh", &codes, "hans"), ["zh_hans", "zh_Hant"]);
    assert_eq!(resolve(&["no"], &codes, &[("no", "NN")], |_| String::new()), ["nn"]);
    assert_eq!(language_code("___ENG-US").as_deref(), Some("eng"));
    assert_eq!(language_code("es-ñ"), None);
}

#[test]
fn a_change_of_the_caption_language_needs_supported_evidence() {
    let groups = vec![("a".into(), vec!["no".into()]), ("b".into(), vec!["en".into()])];
    let routing = Routing::new(groups, vec!["a".into()], vec![]).unwrap();
    let initial = routing.caption_route("nb-NO").unwrap();
    assert_eq!(routing.starting_captions(&["en", "nn_NO"]).as_ref(), Some(&initial));
    let mut selection = CaptionSelection::default();
    for (code, speech_seconds, language) in
        [("en", 1.0, None), ("sk", 1.4, None), ("en", 3.0, Some("en")), ("no", 7.0, Some("no"))]
    {
        let verdict = Verdict { probabilities: &[(code, 0.95)], speech_seconds };
        let route = selection.route(verdict, Some("no"), &initial, &routing, true);
        assert_eq!(route.as_ref().map(|route| &route.languages[0][..]), language, "{code} for {speech_seconds} s");
    }
}

#[test]
fn an_explicit_download_needs_only_a_connection() {
    assert!(!allows_download(false, false, true, false, true));
    assert!(allows_download(true, false, false, true, true));
}

#[test]
fn a_download_on_its_own_needs_the_permission_and_an_update_wifi_too() {
    for (wifi, enabled) in [(false, false), (false, true), (true, false), (true, true)] {
        assert_eq!(allows_download(true, wifi, enabled, false, false), enabled);
        assert_eq!(allows_download(true, wifi, enabled, true, false), wifi && enabled);
    }
}

#[test]
fn the_list_is_asked_for_again_when_it_is_old_or_wanted() {
    assert!(!should_refresh(Some(59.0), None, f64::INFINITY, false, true, true));
    assert!(should_refresh(Some(60.0), Some(0.0), 0.0, true, false, true));
    for (is_available, interval) in [(false, 3_600.0), (true, 86_400.0)] {
        assert!(!should_refresh(None, None, interval - 1.0, is_available, false, false));
        assert!(should_refresh(None, None, interval, is_available, false, false));
        assert!(!should_refresh(None, Some(interval - 1.0), f64::INFINITY, is_available, true, false));
        assert!(should_refresh(None, Some(interval), 0.0, is_available, false, false));
    }
    assert!(should_refresh(None, None, 0.0, true, true, false));
}
