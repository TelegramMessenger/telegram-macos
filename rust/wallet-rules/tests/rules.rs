use telegram_wallet_rules::approval::{self, Action::*, InputGate, Once, Outcome};
use telegram_wallet_rules::gift::{Holds, Intent, Offers, RequestIds};
use telegram_wallet_rules::recovery::{Import, Paste, mismatched, suggestions, words};
use telegram_wallet_rules::send::{Comment, Draft, Estimate, Readiness::*, collectible_slug};
use telegram_wallet_rules::{Refusal, hashes};

#[test]
fn amounts_stay_exact_and_restore_only_unlocks() {
    let mut draft = Draft {
        amount: 9_007_199_254_740_993,
        balance: Some(9_007_199_254_740_992),
        resolving_signing_access: true,
        recipient: Some(""),
        ..Draft::default()
    };
    draft.restore_retry();
    assert!(!draft.can_send());
    draft.balance = Some(draft.amount);
    assert!(draft.can_send());
    assert!(draft.fee_request().is_none());
    assert!(!draft.send_all(|a| a == draft.amount));
    draft.self_transfer = true;
    assert!(draft.send_all(|_| unreachable!()));
    draft.transfer_link = true;
    assert!(!draft.send_all(|_| false));
    draft.sending = true;
    draft.restore_retry();
    assert!(!draft.can_open_chat());
}

#[test]
fn estimate_matches_sender_recipient_and_comment_cost() {
    let mut draft =
        Draft {
            sender: Some(("mine", "key")), recipient: Some("é"), comment: Some("  👩‍💻\n"), ..Draft::default()
        };
    let request = draft.fee_request().unwrap();
    assert_eq!(request.comment, Comment::PlainText(11));
    assert_eq!(draft.readiness(request, None, 9), Estimating);
    let mut estimate = Estimate { request, fee: Some(i64::MAX), error: Some(7) };
    draft.recipient = Some("e\u{301}");
    draft.comment = Some("abcdefghijk");
    assert_eq!(draft.initial_fee(Some(&estimate)), Some(i64::MAX));
    assert_eq!(draft.readiness(request, Some(&estimate), 9), Ready(i64::MAX));
    estimate.fee = None;
    assert_eq!(draft.readiness(request, Some(&estimate), 9), Failed(7));
    estimate.error = None;
    assert_eq!(draft.readiness(request, Some(&estimate), 9), Failed(9));
    estimate.fee = Some(3);
    for changed in [
        Draft { sender: Some(("other", "key")), ..draft },
        Draft { sender: Some(("mine", "key2")), ..draft },
        Draft { recipient: Some("other"), ..draft },
        Draft { peer_mode: true, ..draft },
        Draft { comment: None, ..draft },
    ] {
        assert_eq!(changed.initial_fee(Some(&estimate)), None);
        assert_eq!(changed.readiness(request, Some(&estimate), 9), Changed);
        assert_eq!(changed.readiness(changed.fee_request().unwrap(), Some(&estimate), 9), Estimating);
    }
}

#[test]
fn verification_changes_only_inserted_fields() {
    let mut state = Import {
        words: vec!["a".into(), "b".into(), "c".into()],
        mismatches: [0, 1, 2].into(),
        suggestions: Some((0, vec![])),
        ..Import::default()
    };
    assert_eq!(state.distribute(4, &[], true), Err(Refusal::InvalidIndex));
    assert_eq!(state.distribute(3, &[], true), Ok(Paste::Unchanged));
    assert!(state.suggestions.is_some());
    assert_eq!(state.distribute(1, &words("X Y Z").unwrap(), true), Ok(Paste::Inserted(1..3)));
    assert_eq!(state.words, ["a", "x", "y"]);
    assert_eq!(state.mismatches, [0].into());
    assert!(state.suggestions.is_none());
    state.fill(0, "q".into());
    state.fill(3, "r".into());
    assert!(state.mismatches.is_empty());
    state.resize(2).unwrap();
    state.resize(4).unwrap();
    assert_eq!(state.words, ["q", "x", "", ""]);
    assert!(!state.valid(true, |_| true));
    assert_eq!(state.resize(usize::MAX), Err(Refusal::Capacity));
}

#[test]
fn import_requires_a_complete_paste_and_an_idle_wallet() {
    let mut state = Import { suggestions: Some((0, vec![])), ..Import::default() };
    assert_eq!(state.distribute(0, &["word".into()], false), Ok(Paste::InvalidCount));
    assert!(state.suggestions.is_none());
    assert!(!state.valid(false, |_| true));
    for size in [12, 24] {
        let phrase = (1..=size).rev().map(|i| format!("• [{i}] “W{i}” ")).collect::<String>();
        let sorted = words(&phrase).unwrap();
        assert_eq!(sorted[0], "w1");
        assert_eq!(words(&format!("{phrase} 1")).unwrap()[0], format!("w{size}"));
        assert_eq!(state.distribute(3, &sorted, false), Ok(Paste::Inserted(0..size)));
        assert!(state.can_submit(true, false, |w| w.starts_with('w')));
        assert!(!state.can_submit(false, false, |_| true));
        assert!(!state.can_submit(true, true, |_| true));
    }
    state.importing = true;
    assert!(!state.valid(false, |_| true));
    assert!(state.valid(true, |_| false));
    assert_eq!(mismatched(&words("É b c d").unwrap(), &[" E\u{301} ".into()], &[0, -1, 1]), [1, 2, 3].into());
    assert_eq!(suggestions(" A ", 1, |s| vec![s.into()], |_| false), None);
    assert_eq!(suggestions("b", 2, |_| vec![], |_| false), Some((2, vec![])));
    assert_eq!(suggestions("b", 2, |_| vec![], |_| true), None);
    assert_eq!(words("1\u{301}.word"), Err(Refusal::CharacterBoundary));
}

#[test]
fn approval_orders_callbacks_and_rearms_after_reopening() {
    assert_eq!(approval::begin(false), [StartProcessing, Approve]);
    assert!(approval::begin(true).is_empty());
    assert_eq!(approval::complete(Outcome::Success, false), [Finish, Close, Connected]);
    assert_eq!(approval::complete(Outcome::Success, true), [Finish, Close]);
    assert_eq!(approval::complete(Outcome::Cancelled, false), [StopProcessing]);
    assert_eq!(approval::complete(Outcome::Failed, false), [StopProcessing, Failure]);
    let mut retry = Once::default();
    assert!(retry.take());
    assert!(!retry.take());
    assert!(retry.dismiss().is_empty());
    assert_eq!(retry.reject_and_close(), [Close]);
    let mut cancel = Once::default();
    assert_eq!(cancel.reject_and_close(), [Cancel, Close]);
    assert_eq!(cancel.reject_and_close(), [Close]);
    assert_eq!(Once::default().dismiss(), [Close]);
    let mut gate = InputGate::default();
    gate.appear(10., 2.);
    assert!(gate.allows(12.));
    gate.appear(12., 1.);
    assert!(!gate.allows(12.));
    assert!(gate.allows(13.));
}

#[test]
fn hold_survives_drop_but_not_finish() {
    let offers = Offers::default();
    let mut holds = Holds::new();
    let first = offers.begin(1, "é", &mut holds, || 10).unwrap();
    assert!(offers.begin(1, "e\u{301}", &mut holds, || 10).is_none());
    first.hold(&mut holds, Some(20));
    drop(first);
    assert!(offers.begin(1, "e\u{301}", &mut holds, || 19).is_none());
    assert!(offers.begin(2, "é", &mut holds, || 19).is_some());
    assert!(offers.begin(1, "other", &mut holds, || 19).is_some());
    let retry = offers.begin(1, "é", &mut holds, || 20).unwrap();
    assert!(holds.is_empty());
    retry.hold(&mut holds, Some(30));
    retry.finish(&mut holds);
    assert!(offers.begin(1, "é", &mut holds, || 21).is_some());
}

#[test]
fn only_one_concurrent_submission_starts() {
    let offers = &Offers::default();
    std::thread::scope(|scope| {
        let tasks: Vec<_> = (0..32).map(|_| scope.spawn(|| offers.begin(7, "gift", &mut Holds::new(), || 0))).collect();
        let started: Vec<_> = tasks.into_iter().filter_map(|task| task.join().unwrap()).collect();
        assert_eq!(started.len(), 1);
    });
}

#[test]
fn retries_reuse_ids_without_refreshing_the_creation_date() {
    let mut ids = RequestIds::default();
    let key = |n| Intent::new(1, "gift", n, 100);
    assert_eq!(ids.get(key(0), 0., || 0), Err(Refusal::InvalidRequestId));
    assert_eq!(ids.get(key(0), f64::NAN, || 1), Err(Refusal::InvalidDate));
    for i in 1..=128 {
        assert_eq!(ids.get(key(i), i as f64, || i), Ok(i));
    }
    assert_eq!(ids.get(key(1), 129., || unreachable!()), Ok(1));
    assert_eq!(ids.get(key(129), 130., || 129), Ok(129));
    assert_eq!(ids.get(key(1), 131., || 130), Ok(130));
    ids.forget(&key(1));
    assert_eq!(ids.get(key(1), 132., || 131), Ok(131));
    let mut tied = RequestIds::default();
    for i in 1..=128 {
        tied.get(key(i), 0., || i).unwrap();
    }
    assert_eq!(tied.get(key(129), 1., || 129), Err(Refusal::AmbiguousOldest));
}

#[test]
fn hash_comparison_prefers_bytes_then_untrimmed_lowercase() {
    let hex = "ff".repeat(32);
    let url = format!("{}8", "_".repeat(42));
    assert_eq!(hashes::matches(Some(&url), Some(&hex)), Ok(true));
    assert_eq!(hashes::matches(Some("Pending"), Some("pending")), Ok(true));
    assert_eq!(hashes::matches(Some(" Pending"), Some("pending")), Ok(false));
    assert_eq!(hashes::matches(None, None), Ok(false));
    assert_eq!(hashes::normalized(&format!("{url}==")), Err(Refusal::Base64Padding));
    assert_eq!(hashes::message_hash("a:ton:in:::one:nft:out:two"), Ok(Some("one")));
    assert_eq!(hashes::message_hash(":ton:out:"), Ok(None));
    assert_eq!(hashes::message_hash(":ton:in:\u{301}"), Err(Refusal::CharacterBoundary));
    assert_eq!(collectible_slug("🎁#1"), Err(Refusal::CharacterBoundary));
}
