mod support;

use telegram_speech_routing::{Routing, Verdict, language_code, speech_only};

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
