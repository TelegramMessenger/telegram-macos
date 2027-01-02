use super::*;
use language::{input, record};
use loom_runtime::environment::Environment;

fn passcode(mode: &str, wallet: bool, interactive: bool) -> Page {
    let screen = screen("FeatureScreensUI", "settings.passcode");
    assert_eq!(screen.document.meta.get("done"), Some(&"Navigation.Done".into()));
    let calls = bindings(
        &screen,
        &[
            "app.shortcuts",
            "motion.reduced",
            "passcodeSettings.state",
            "passcodeSettings.measure",
            "passcodeSettings.checkNew",
            "passcodeSettings.verifyCurrent",
            "passcodeSettings.apply",
            "ui.focus",
            "ui.shake",
            "ui.confirmOption",
            "ui.info",
            "ui.done",
        ],
    );
    let env = Environment::new(&[("PasscodeController.Cooldown_other", "Try in %1$d seconds")], &[]).unwrap();
    let mut p =
        Page::open(&screen.document, Trust::App, &[("mode", mode.into()), ("interactive", interactive.into())], &calls, env);
    let (motion, m, _) = subscription(&p, "motion.reduced");
    let (settings, s, _) = subscription(&p, "passcodeSettings.state");
    let state = record([("walletProtection", record([("enabled", wallet.into())]))]);
    p.session
        .step(&[
            Event::Source { slot: motion, generation: m, value: input(&false.into()) },
            Event::Source { slot: settings, generation: s, value: input(&state) },
        ])
        .unwrap();
    assert!(p.session.has_handler("appear"));
    p.handle("appear", &[]);
    p
}

fn edit(p: &mut Page, id: &str, text: &str) {
    let field = p.find(id).unwrap();
    assert!(p.kinds(NodeKind::TextField).contains(&field));
    assert_eq!(p.property(field, PropKey::Secure), Some(true.into()));
    assert_eq!(p.property(field, PropKey::Limit), Some(0.into()));
    assert_eq!(p.property(field, PropKey::SecretField).unwrap().text(), format!("passcode.{id}"));
    let properties = p.session.instances()[field].properties.slice(p.session.properties()).unwrap();
    assert!(properties.iter().all(|v| v.binding.is_none()));
    p.act(id, PropKey::OnChange, &[record([("kind", "type".into()), ("length", (text.len() as i64).into())])]);
    if id == "new" {
        assert_eq!(p.performed(), [("passcodeSettings.measure".into(), vec![])]);
        p.handle("measured", &[i64::from(!text.is_empty()).into()]);
    }
}

fn checked(p: &mut Page, code: &str, again: &str) {
    p.handle(
        "checked",
        &[code.is_empty().into(), again.is_empty().into(), (code != again).into(), (code == "reserved").into(), false.into()],
    );
}

fn bar(p: &Page, hidden: bool, loading: bool) {
    assert_eq!(p.value("bar"), record([("hidden", hidden.into()), ("enabled", (!loading).into()), ("loading", loading.into())]));
}

#[test]
fn long_passcodes_show_the_remaining_character_count() {
    let mut p = passcode("change", false, true);
    for id in ["current", "new", "again"] {
        for (length, counter, visible) in [(169, "86", false), (170, "85", true), (255, "0", false), (256, "-1", true)] {
            edit(&mut p, id, &"a".repeat(length));
            assert_eq!(p.texts().contains(&counter.into()), visible);
        }
        edit(&mut p, id, "");
    }
}

fn check_new(p: &mut Page) {
    p.handle("done", &[]);
    assert_eq!(p.performed(), [("passcodeSettings.checkNew".into(), vec!["checked".into(), false.into()])]);
}

fn apply(p: &Page, reset: bool) {
    assert_eq!(p.performed(), [("passcodeSettings.apply".into(), vec!["applied".into(), reset.into()])]);
}

fn saved(p: &mut Page) {
    p.handle("applied", &["saved".into(), 0.into()]);
    assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
}

#[test]
fn install_validates_both_inputs_and_closes_once() {
    let mut p = passcode("install", false, true);
    assert!(p.find("current").is_none());
    bar(&p, false, false);
    check_new(&mut p);
    checked(&mut p, "", "");
    assert_eq!(
        p.performed(),
        [
            ("ui.focus".into(), vec!["new".into()]),
            ("ui.shake".into(), vec!["new".into()]),
            ("ui.shake".into(), vec!["again".into()])
        ]
    );
    edit(&mut p, "new", "code");
    edit(&mut p, "again", "other");
    assert_eq!(p.value("level"), 1.into());
    p.tap("again");
    assert!(p.performed().is_empty());
    check_new(&mut p);
    checked(&mut p, "code", "other");
    assert_eq!(p.performed(), [("ui.focus".into(), vec!["again".into()]), ("ui.shake".into(), vec!["new".into()]), ("ui.shake".into(), vec!["again".into()])]);
    assert_eq!(p.value("repeatError"), "PasscodeController.Error.Different".into());
    for id in ["new", "again"] {
        edit(&mut p, id, "reserved");
    }
    check_new(&mut p);
    checked(&mut p, "reserved", "reserved");
    assert_eq!(p.performed(), [("ui.focus".into(), vec!["new".into()]), ("ui.shake".into(), vec!["new".into()])]);
    assert_eq!(p.value("newError"), "PasscodeController.Error.Current".into());
    for id in ["new", "again"] {
        edit(&mut p, id, "replacement");
    }
    check_new(&mut p);
    checked(&mut p, "replacement", "replacement");
    apply(&p, false);
    p.handle("done", &[]);
    assert!(p.performed().is_empty());
    saved(&mut p);
    bar(&p, false, true);
    assert_eq!(p.value("newError"), "".into());
}

#[test]
fn an_edit_discards_the_pending_check() {
    let mut p = passcode("install", false, true);
    for id in ["new", "again"] {
        edit(&mut p, id, "a");
    }
    check_new(&mut p);
    bar(&p, false, true);
    edit(&mut p, "new", "b");
    checked(&mut p, "b", "a");
    bar(&p, false, false);
    assert!(p.performed().is_empty());
}

fn verify(p: &mut Page) {
    p.handle("done", &[]);
    assert_eq!(p.performed(), [("passcodeSettings.verifyCurrent".into(), vec!["verified".into()])]);
}

#[test]
fn change_checks_current_first_and_ignores_stale_verification() {
    let mut p = passcode("change", false, true);
    edit(&mut p, "current", "wrong");
    edit(&mut p, "new", "next");
    edit(&mut p, "again", "different");
    verify(&mut p);
    p.handle("verified", &[false.into()]);
    assert_eq!(p.value("currentError"), "PasscodeController.Error.Current".into());
    assert_eq!(p.value("repeatError"), "".into());
    assert_eq!(p.performed(), [("ui.focus".into(), vec!["current".into()]), ("ui.shake".into(), vec!["current".into()])]);
    edit(&mut p, "current", "right");
    verify(&mut p);
    edit(&mut p, "again", "next");
    p.handle("verified", &[true.into()]);
    assert!(p.performed().is_empty());
    bar(&p, false, false);
    verify(&mut p);
    p.handle("verified", &[true.into()]);
    assert_eq!(p.performed(), [("passcodeSettings.checkNew".into(), vec!["checked".into(), false.into()])]);
    checked(&mut p, "next", "next");
    apply(&p, false);
    saved(&mut p);
}

#[test]
fn disable_warns_about_wallet_and_retries_after_cooldown() {
    let mut p = passcode("disable", true, true);
    assert!(p.find("new").is_none());
    assert!(p.texts().contains(&"PasscodeController.WalletDisableWarning".into()));
    edit(&mut p, "current", "code");
    verify(&mut p);
    p.handle("verified", &[true.into()]);
    apply(&p, false);
    p.handle("applied", &["cooldown".into(), 20.into()]);
    assert_eq!(p.value("currentError"), "Try in 20 seconds".into());
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["current".into()])]);
    edit(&mut p, "current", "retry");
    assert_eq!(p.value("currentError"), "".into());
    verify(&mut p);
    p.handle("verified", &[true.into()]);
    saved(&mut p);
}

#[test]
fn wallet_reset_requires_acknowledgement_for_the_unedited_attempt() {
    for mode in ["walletProtection", "walletBiometrics"] {
        let mut p = passcode(mode, false, true);
        assert!(p.find("again").is_none());
        assert!(p.texts().contains(&"PasscodeController.WalletProtectionInfo".into()));
        edit(&mut p, "current", "code");
        for attempt in 0..3 {
            verify(&mut p);
            p.handle("verified", &[true.into()]);
            apply(&p, false);
            p.handle("applied", &["differentWalletPasscode".into(), 0.into()]);
            let calls = p.performed();
            let call = calls.last().unwrap();
            assert_eq!(call.0, "ui.confirmOption");
            assert_eq!(call.1[0], "resetAcknowledged".into());
            assert_eq!(call.1[3], "Passcode.Controllers.WalletResetAcknowledgement".into());
            if attempt == 1 {
                edit(&mut p, "current", "corrected");
            }
            p.handle("resetAcknowledged", &[(attempt != 0).into()]);
            if attempt < 2 {
                assert!(p.performed().is_empty());
            }
            if attempt == 0 {
                bar(&p, false, false);
            }
        }
        apply(&p, true);
        saved(&mut p);
        assert_eq!(p.value("resetReason"), "".into());
    }
}

#[test]
fn install_reports_wallet_protection_failure_after_saving() {
    let mut p = passcode("install", false, true);
    for id in ["new", "again"] {
        edit(&mut p, id, "code");
    }
    check_new(&mut p);
    checked(&mut p, "code", "code");
    apply(&p, false);
    p.handle("applied", &["installedWithoutWalletProtection".into(), 0.into()]);
    assert_eq!(
        p.performed(),
        [("ui.info".into(), vec!["PasscodeController.WalletProtectionFailed".into()]), ("ui.done".into(), vec![])]
    );
}

#[test]
fn wide_form_centers_the_card() {
    let screen = screen("FeatureScreensUI", "settings.passcode");
    let calls = bindings(&screen, &["app.shortcuts", "passcodeSettings.state", "motion.reduced"]);
    let state = [
        ("shortcuts", record([("overrides", Value::list(vec![]))])),
        ("mode", "change".into()),
        ("interactive", true.into()),
        ("reduce", false.into()),
        ("settings", record([("walletProtection", record([("enabled", false.into())]))])),
    ];
    let mut view = View::open(&screen.document, &state, Opening { size: [881., 600.], ..CHAT }, &calls, Default::default());
    view.page.with_session(|s| s.step(&[Event::Handler("appear", &[])])).unwrap();
    view.layout();
    for id in ["current", "new", "again"] {
        let at = (0..view.session().instances().len()).find(|&at| view.property(at, PropKey::Id) == Some(id.into())).unwrap();
        assert_eq!(view.session().instances()[at].kind, NodeKind::TextField as u8);
        let frame = view.page.inspected_frame(at as u32).unwrap();
        assert_eq!([frame.x, frame.width], [154.5, 572.]);
    }
}

#[test]
fn strength_lab_has_no_save_action() {
    let mut p = passcode("install", false, false);
    edit(&mut p, "new", "code");
    p.handle("done", &[]);
    bar(&p, true, false);
    assert!(p.performed().is_empty());
}
