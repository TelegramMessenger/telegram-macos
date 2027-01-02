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
    assert_eq!(words("1\u{301}.word").unwrap(), ["word"]);
    assert_eq!(words("2\u{fe0f}\u{20e3} Baker 1\u{fe0f}\u{20e3} able").unwrap(), ["baker", "able"]);
    assert_eq!(words("9\u{fe0f}\u{20e3} able").unwrap(), ["9\u{fe0f}\u{20e3}", "able"]);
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
}

#[test]
fn a_full_offer_table_drops_exactly_one_of_the_oldest() {
    let key = |n| Intent::new(1, "gift", n, 100);
    for (stored, oldest, dropped) in
        [(127, &[5, 9][..], &[][..]), (128, &[5, 9], &[5]), (128, &[], &[1]), (129, &[], &[1, 2])]
    {
        let mut ids = RequestIds::default();
        for i in 1..=stored {
            let date = if oldest.is_empty() || oldest.contains(&i) { 0. } else { 1. };
            assert_eq!(ids.get(key(i), date, || i), Ok(i));
        }
        assert_eq!(ids.get(key(200), 2., || 200), Ok(200));
        for i in (1..=stored).filter(|i| !dropped.contains(i)) {
            assert_eq!(ids.get(key(i), 3., || unreachable!()), Ok(i));
        }
        assert_eq!(ids.get(key(200), 3., || unreachable!()), Ok(200));
        if let Some(&gone) = dropped.last() {
            assert_eq!(ids.get(key(gone), 3., || 300), Ok(300));
        }
    }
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
    assert_eq!(collectible_slug("🎁#1"), None);
}

#[test]
fn every_spelling_of_a_hash_is_the_same() {
    let bytes: Vec<u8> = (0..32).map(|i| i * 8 + 7).collect();
    let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
    let base64 = "Bw8XHycvNz9HT1dfZ293f4ePl5+nr7e/x8/X3+fv9/8=";
    let url = base64.replace('+', "-").replace('/', "_").replace('=', "");
    let spaced = format!(" 0X{}\n", hex.to_uppercase());
    for spelled in [hex.clone(), hex.to_uppercase(), format!("0x{hex}"), spaced, base64.into(), url] {
        assert_eq!(hashes::normalized(&spelled), Ok(Some(hex.clone())), "{spelled}");
        assert_eq!(hashes::matches(Some(&spelled), Some(&hex)), Ok(true), "{spelled}");
    }
}

#[test]
fn other_values_are_not_hashes() {
    let hex = "07".repeat(32);
    let short = "A".repeat(42);
    for value in ["", "abc", &hex[1..], &format!("{hex}00"), &short] {
        assert_eq!(hashes::normalized(value), Ok(None), "{value}");
    }
    assert_eq!(hashes::matches(None, None), Ok(false));
    assert_eq!(hashes::matches(Some(&hex), None), Ok(false));
    assert_eq!(hashes::matches(Some("Pending"), Some("pending")), Ok(true));
    assert_eq!(hashes::matches(Some(&hex), Some("pending")), Ok(false));
}

#[test]
fn message_hash_comes_from_the_server_id() {
    for (id, hash) in [("1:ton:in:abc:0", "abc"), ("1:ton:out:abc", "abc"), ("1:nft:in:def:2", "def")] {
        assert_eq!(hashes::message_hash(id), Ok(Some(hash)));
    }
    assert_eq!(hashes::message_hash("1:ton:in:"), Ok(None));
    assert_eq!(hashes::message_hash("pending:1"), Ok(None));
}

#[test]
fn recovery_normalization() {
    assert_eq!(words("  ALPHA, beta\n\tGamma  ").unwrap(), ["alpha", "beta", "gamma"]);
    assert_eq!(words("one;two\u{37e}three").unwrap(), ["one", "two", "three"]);
}

#[test]
fn recovery_paste_strips_numbering_bullets_and_quotes() {
    let list = ["alpha", "beta", "gamma"];
    for format in ["N. w", "N.w", "N) w", "(N) w", "[N] w", "N: w", "N w"] {
        let rows = list.iter().enumerate().map(|(i, w)| format.replace('N', &(i + 1).to_string()).replace('w', w));
        assert_eq!(words(&rows.collect::<Vec<_>>().join("\n")).unwrap(), list, "{format}");
    }
    assert_eq!(words("• alpha\n• beta\n• gamma").unwrap(), list);
    assert_eq!(words("“alpha”; “beta”; “gamma”").unwrap(), list);
    assert_eq!(words("\"spirit\"").unwrap(), ["spirit"]);
    assert!(words("• — 12. ;").unwrap().is_empty());
    assert!(words("2").unwrap().is_empty());
}

#[test]
fn recovery_paste_reorders_only_complete_numbered_lists() {
    let order = [1, 7, 2, 8, 3, 9, 4, 10, 5, 11, 6, 12];
    let text = |order: &[i32]| order.iter().map(|i| format!("{i}. word{i}")).collect::<Vec<_>>().join(" ");
    let named = |order: &[i32]| order.iter().map(|i| format!("word{i}")).collect::<Vec<_>>();
    assert_eq!(words(&text(&order)).unwrap(), named(&(1..=12).collect::<Vec<_>>()));
    assert_eq!(words(&text(&order[..11])).unwrap(), named(&order[..11]));
}

#[test]
fn recovery_paste_keeps_malformed_numbering_in_input_order() {
    let rows: Vec<String> = (1..=24).rev().map(|i| format!("[{i}] word{i}")).collect();
    let named: Vec<String> = (1..=24).rev().map(|i| format!("word{i}")).collect();
    let text = rows.join("\n");
    for extra in ["1.", "[25]", "999999999999999999999:"] {
        assert_eq!(words(&format!("{extra} {text}")).unwrap(), named, "{extra}");
        assert_eq!(words(&format!("{text} {extra}")).unwrap(), named, "{extra}");
    }
    assert_eq!(words("[2) (3] 4word ５. 6] 07:Word").unwrap(), ["[2)", "(3]", "4word", "５.", "6]", "word"]);
}

#[test]
fn verification_compares_only_the_asked_words() {
    let phrase: Vec<String> = ["alpha", "beta", "gamma", "delta"].map(String::from).into();
    let check = |entered: [&str; 2], asked: &[isize]| mismatched(&entered.map(String::from), &phrase, asked);
    assert_eq!(check([" Beta", "DELTA"], &[1, 3]), [].into());
    assert_eq!(check(["beta", "gamma"], &[1, 3]), [1].into());
    assert_eq!(check(["beta", "delta"], &[1]), [1].into());
    assert_eq!(check(["beta", "delta"], &[1, 9]), [1].into());
}

#[test]
fn offer_request_ids_are_reused_and_differ_by_offer() {
    let mut ids = RequestIds::default();
    let offer = |amount| Intent::new(1, "gift", amount, 3600);
    assert_eq!(ids.get(offer(10), 0., || 5), Ok(5));
    assert_eq!(ids.get(offer(10), 1., || 6), Ok(5));
    assert_eq!(ids.get(offer(11), 2., || 7), Ok(7));
    ids.forget(&offer(10));
    assert_eq!(ids.get(offer(10), 3., || 8), Ok(8));
}

#[test]
fn gift_names_become_slugs() {
    assert_eq!(collectible_slug("Plush Pepe #12").as_deref(), Some("PlushPepe-12"));
    assert_eq!(collectible_slug("Durov's Cap # 7 ").as_deref(), Some("DurovsCap-7"));
    assert_eq!(collectible_slug("Durov’s Cap #7").as_deref(), Some("DurovsCap-7"));
    for name in ["Plush Pepe", "Plush Pepe #", "#12", "Plush Pepe #1a", "Plush Pepe #\u{301}1"] {
        assert_eq!(collectible_slug(name), None, "{name}");
    }
}
