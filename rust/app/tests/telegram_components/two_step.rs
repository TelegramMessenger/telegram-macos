use super::*;
use language::record;
use loom_compiler::language::Fields;

const ROOT: &str = "settings.twostep";
const ENTRY: &str = "settings.twostep.entry";
const RESET: &str = "settings.twostep.reset";

fn open(name: &str, state: &[(&str, Value)]) -> Page {
    let screen = screen("SettingsUI", name);
    let env = &screen.setup.env;
    let root = loom_tools::files::module_root(&screen.file);
    let resolve = |name: &str, from: Option<&str>| env.resolve(root, name, from);
    let options = loom_compiler::Options {
        trust: loom_compiler::Trust::User,
        resolver: Some(&resolve),
        prelude: env.prelude.as_ref(),
        source_id: screen.file.to_str(),
        ..language::options(&env.libraries)
    };
    let source = std::fs::read_to_string(&screen.file).unwrap();
    assert!(loom_compiler::compile(&source, &options).is_err());
    let meta = &screen.document.meta;
    assert_eq!(meta.get("doneState"), Some(&"bar".into()));
    assert_eq!(meta.get("backKeyPassThrough"), Some(&true.into()));
    assert_eq!(meta.get("swipeBackUsesDistanceThreshold"), Some(&true.into()));
    if name == ROOT {
        assert_eq!(meta.get("analytics"), Some(&"settings.privacy.two_step".into()));
    }
    let calls = bindings(
        &screen,
        &[
            "account.twoStepForgetNew",
            "account.twoStepConfiguration",
            "account.twoStepCheck",
            "account.twoStepConfirmEmail",
            "account.twoStepDisable",
            "account.twoStepAbort",
            "account.twoStepRecoveryCode",
            "account.twoStepRecover",
            "account.twoStepReset",
            "account.twoStepDeclineReset",
            "account.twoStepHoldPassword",
            "account.twoStepMatchPassword",
            "account.twoStepSetPassword",
            "account.twoStepSetEmail",
            "ui.publish",
            "ui.shake",
            "ui.focus",
            "ui.beep",
            "ui.success",
            "ui.info",
            "ui.toast",
            "ui.confirm",
        ],
    );
    let page = Page::open(&screen.document, Trust::App, state, &calls, loom_tools::runner::menus::environment(&[]).unwrap());
    for handler in ["appear", "input", "done"] {
        assert!(page.session.has_handler(handler));
    }
    page
}

fn password(hint: &str, email: bool) -> Value {
    record([
        ("set", true.into()),
        ("hint", hint.into()),
        ("hasRecoveryEmail", email.into()),
        ("hasSecureValues", false.into()),
        ("resetAt", 0.into()),
    ])
}

fn pending(pattern: &str, length: i64) -> Value {
    record([("set", false.into()), ("pendingEmail", record([("pattern", pattern.into()), ("codeLength", length.into())]))])
}

#[test]
fn counters_follow_each_inputs_limit() {
    let long = Value::string(&"1".repeat(170));
    let check = |name, state: &[(&str, Value)], limit: i64| {
        let page = open(name, state);
        let field = *page.kinds(NodeKind::TextField).last().unwrap();
        assert_eq!(page.property(field, PropKey::Limit).unwrap_or(0.into()), limit.into());
        assert_eq!(page.texts().contains(&"85".into()), limit == 0);
    };
    check(ROOT, &[("config", password("", false)), ("pwdLength", 170.into())], 0i64);
    for limit in [0, 6] {
        check(ROOT, &[("config", pending("", limit)), ("code", long.clone())], limit);
        check(ENTRY, &[("stage", "code".into()), ("codeLength", limit.into()), ("value", long.clone())], limit);
    }
    for stage in ["entry", "reentry"] {
        check(ENTRY, &[("stage", stage.into()), ("valueLength", 170.into())], 0);
    }
    for stage in ["hint", "email"] {
        check(ENTRY, &[("stage", stage.into()), ("value", long.clone())], 0);
    }
    check(RESET, &[("code", long)], 0);
}

const DONE: &str = "Navigation.Done";
const NEXT: &str = "Navigation.Next";
const SKIP: &str = "TwoStep.AuthEmailSkip";
const SETUP: &str = "TwoStepAuth.SetupPasswordTitle";
const EMAIL: &str = "TwoStepAuth.SetupEmailTitle";

fn bar(p: &Page, title: &str, enabled: bool) {
    assert_eq!(
        p.value("bar"),
        record([("title", title.into()), ("enabled", enabled.into()), ("hidden", false.into()), ("loading", false.into())])
    );
}

fn hidden(p: &Page) {
    assert_eq!(p.value("bar").field("hidden"), &true.into());
}

fn loading(p: &Page) {
    let bar = p.value("bar");
    assert_eq!(bar.field("hidden"), &false.into());
    assert_eq!(bar.field("loading"), &true.into());
}

fn shown(call: &(String, Vec<Value>), screen: &str, root: bool, animated: bool, extra: &[Value]) -> Value {
    assert_eq!(call.0, "ui.publish");
    let args = call.1[0].as_list().unwrap();
    assert_eq!(args[0], screen.into());
    assert_eq!(args[2], root.into());
    assert_eq!(args[3], animated.into());
    assert_eq!(&args[4..], extra);
    args[1].clone()
}

fn input(p: &mut Page, field: &str, value: impl Into<Value>) {
    assert!(p.session.has_handler("input"));
    p.handle("input", &[field.into(), value.into()]);
}

fn done(p: &mut Page) {
    assert!(p.session.has_handler("done"));
    p.handle("done", &[]);
}

fn confirm(p: &mut Page, event: &str, title: Value, cancel: bool) {
    let calls = p.performed();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].0, "ui.confirm");
    let args = &calls[0].1;
    assert_eq!(args[0], event.into());
    assert_eq!(args[1], title);
    assert_eq!(args.get(5), cancel.then_some("Alert.NO".into()).as_ref());
    p.handle(event, &[]);
}

#[test]
fn unlock_checks_the_password_and_opens_manage() {
    let mut p = open(ROOT, &[]);
    assert!(!p.has_slot("analytics"));
    p.handle("appear", &[]);
    assert_eq!(p.performed(), [("account.twoStepConfiguration".into(), vec!["configured".into()])]);
    hidden(&p);
    p.handle("configured", &[password("cat", true)]);
    bar(&p, DONE, false);
    done(&mut p);
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["password".into()]), ("ui.focus".into(), vec!["password".into()])]);
    input(&mut p, "password", 6);
    assert_eq!(p.value("pwdLength"), 6.into());
    assert!(!p.has_slot("pwd") && !p.has_slot("password"));
    bar(&p, DONE, true);
    done(&mut p);
    assert_eq!(p.performed(), [("account.twoStepCheck".into(), vec!["checked".into()])]);
    loading(&p);
    done(&mut p);
    assert_eq!(p.performed(), [("ui.beep".into(), vec![])]);
    p.handle("checked", &[record([("error", "invalidPassword".into())])]);
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["password".into()]), ("ui.focus".into(), vec!["password".into()])]);
    assert_eq!(p.value("error"), "TwoStepAuth.InvalidPasswordError".into());
    input(&mut p, "password", 6);
    assert_eq!(p.value("error"), "".into());
    done(&mut p);
    p.handle(
        "checked",
        &[record([
            ("error", "".into()),
            ("email", "a@b.c".into()),
            ("hasSecureValues", true.into()),
            ("pendingEmail", Value::Null),
        ])],
    );
    assert_eq!(
        shown(p.performed().last().unwrap(), ROOT, true, true, &[]),
        record([
            ("mode", "manage".into()),
            ("emailSet", true.into()),
            ("pending", false.into()),
            ("pendingPattern", "".into()),
            ("pendingCodeLength", 0.into()),
            ("hasSecureValues", true.into())
        ])
    );
}

fn reset(result: &str, at: i64) -> Value {
    record([("result", result.into()), ("at", at.into())])
}

#[test]
fn forgot_without_email_resets_and_offers_a_new_password() {
    let mut p = open(ROOT, &[("config", password("", false))]);
    p.handle("appear", &[]);
    bar(&p, DONE, false);
    p.handle("link", &["forgot".into()]);
    confirm(&mut p, "forgotConfirmed", "TwoStepAuth.Error.HaventEmail.ResetHeader".into(), false);
    assert_eq!(p.performed(), [("account.twoStepReset".into(), vec!["resetDone".into()])]);
    loading(&p);
    for (name, args) in [("link", vec!["forgot".into()]), ("forgotConfirmed", vec![]), ("link", vec!["reset".into()])] {
        p.handle(name, &args);
        assert!(p.performed().is_empty());
    }
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs() as i64;
    let at = now + 3 * 86400 + 30;
    p.handle("resetDone", &[reset("waiting", at)]);
    bar(&p, DONE, false);
    assert_eq!(p.value("config").field("resetAt"), &at.into());
    p.handle("link", &["reset".into()]);
    confirm(&mut p, "cancelResetConfirmed", "TwoStepAuth.CancelReset.Confirm".into(), true);
    assert_eq!(p.performed(), [("account.twoStepDeclineReset".into(), vec!["resetDeclined".into()])]);
    loading(&p);
    p.handle("link", &["reset".into()]);
    assert!(p.performed().is_empty());
    p.handle("cancelResetConfirmed", &[]);
    assert!(p.performed().is_empty());
    p.handle("resetDeclined", &[password("", false)]);
    bar(&p, DONE, false);
    assert_eq!(p.value("config").field("resetAt"), &0.into());
    p.handle("link", &["forgot".into()]);
    confirm(&mut p, "forgotConfirmed", "TwoStepAuth.Error.HaventEmail.ResetHeader".into(), false);
    loading(&p);
    p.handle("resetDone", &[reset("limit", 100)]);
    assert_eq!(p.performed(), [("ui.info".into(), vec!["TwoStepAuth.UnableToReset".into()])]);
    bar(&p, DONE, false);
    p.handle("resetDone", &[reset("done", 0)]);
    assert_eq!(p.value("config").field("set"), &false.into());
    hidden(&p);
    confirm(&mut p, "createPassword", "TwoStepAuth.ResetSuccess.Header".into(), true);
    shown(p.performed().last().unwrap(), ENTRY, true, true, &[SETUP.into()]);
}

#[test]
fn forgot_with_email_sends_a_code_and_opens_recovery() {
    let mut p = open(ROOT, &[("config", password("", true))]);
    p.handle("appear", &[]);
    p.handle("link", &["forgot".into()]);
    assert_eq!(p.performed(), [("account.twoStepRecoveryCode".into(), vec!["recoverySent".into()])]);
    loading(&p);
    p.handle("recoverySent", &["".into(), "a***@b.c".into()]);
    bar(&p, DONE, false);
    assert_eq!(shown(p.performed().last().unwrap(), RESET, false, true, &[]), record([("pattern", "a***@b.c".into())]));
    p.handle("link", &["forgot".into()]);
    p.handle("recoverySent", &["generic".into(), "".into()]);
    assert_eq!(p.performed(), [("ui.info".into(), vec!["UnknownError".into()])]);
}

#[test]
fn pending_email_confirms_or_aborts() {
    let mut p = open(ROOT, &[("config", pending("a**b**@c.d", 6))]);
    p.handle("appear", &[]);
    bar(&p, DONE, false);
    input(&mut p, "code", "12a3");
    assert_eq!(p.value("code"), "123".into());
    bar(&p, DONE, true);
    done(&mut p);
    assert_eq!(p.performed(), [("account.twoStepConfirmEmail".into(), vec!["emailConfirmed".into(), "123".into()])]);
    p.handle("emailConfirmed", &["flood".into()]);
    assert_eq!(p.value("error"), "Login.FloodWait".into());
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["code".into()]), ("ui.focus".into(), vec!["code".into()])]);
    done(&mut p);
    p.handle("emailConfirmed", &["".into()]);
    shown(p.performed().last().unwrap(), ROOT, true, true, &[Value::Null, "settings.privacy.two_step.password".into()]);
    p.handle("link", &["".into()]);
    assert_eq!(p.performed(), [("account.twoStepAbort".into(), vec!["aborted".into()])]);
    loading(&p);
    p.handle("aborted", &["generic".into()]);
    assert_eq!(p.performed(), [("ui.info".into(), vec!["UnknownError".into()])]);
    bar(&p, DONE, false);
}

fn success(p: &Page) -> Value {
    let calls = p.performed();
    assert_eq!(calls.len(), 2);
    assert_eq!(calls[1], ("ui.success".into(), vec![]));
    shown(&calls[0], ROOT, true, true, &[])
}

#[test]
fn manage_opens_each_stage_and_disables() {
    let mut p = open(
        ROOT,
        &[
            ("mode", "manage".into()),
            ("emailSet", true.into()),
            ("pending", true.into()),
            ("pendingPattern", "x@y.z".into()),
            ("pendingCodeLength", 5.into()),
            ("hasSecureValues", true.into()),
        ],
    );
    p.handle("appear", &[]);
    assert_eq!(p.performed(), [("account.twoStepForgetNew".into(), vec![])]);
    hidden(&p);
    done(&mut p);
    assert!(p.performed().is_empty());
    p.handle("open", &["change".into()]);
    let change = shown(p.performed().last().unwrap(), ENTRY, false, true, &["TwoStepAuth.ChangePassword".into()]);
    assert_eq!(change.field("mode"), &"change".into());
    assert!(!change.contains("current") && !change.contains("password"));
    p.handle("open", &["email".into()]);
    let email = shown(p.performed().last().unwrap(), ENTRY, false, true, &[EMAIL.into()]);
    assert_eq!(email.field("stage"), &"email".into());
    assert_eq!(email.field("change"), &true.into());
    p.handle("open", &["enterCode".into()]);
    let code = shown(p.performed().last().unwrap(), ENTRY, false, true, &[EMAIL.into()]);
    assert_eq!(code.field("codeLength"), &5.into());
    assert_eq!(code.field("pattern"), &"x@y.z".into());
    p.handle("open", &["remove".into()]);
    confirm(&mut p, "disableConfirmed", Value::Null, false);
    assert_eq!(p.performed(), [("account.twoStepDisable".into(), vec!["disabled".into()])]);
    loading(&p);
    p.handle("open", &["change".into()]);
    assert_eq!(p.performed(), [("ui.beep".into(), vec![])]);
    p.handle("disabled", &["".into()]);
    success(&p);
    hidden(&p);
}

#[test]
fn not_set_opens_setup() {
    let mut p = open(ROOT, &[("config", record([("set", false.into()), ("pendingEmail", Value::Null)]))]);
    p.handle("appear", &[]);
    hidden(&p);
    p.handle("open", &["setPassword".into()]);
    shown(p.performed().last().unwrap(), ENTRY, false, true, &[SETUP.into()]);
    done(&mut p);
    assert_eq!(
        shown(p.performed().last().unwrap(), ENTRY, false, true, &[SETUP.into()]),
        record([("mode", "setup".into()), ("stage", "entry".into())])
    );
}

fn next_stage(state: &Value) -> Page {
    let fields: Vec<_> = state.as_record().unwrap().iter().map(|(k, v)| (&**k, v.clone())).collect();
    let mut page = open(ENTRY, &fields);
    page.handle("appear", &[]);
    page
}

fn saved(pending: Value) -> Value {
    record([("error", "".into()), ("result", "password".into()), ("pendingEmail", pending)])
}

#[test]
fn setup_stages_push_and_save() {
    let mut entry = next_stage(&record([("mode", "setup".into()), ("stage", "entry".into())]));
    bar(&entry, NEXT, false);
    assert_eq!(entry.performed(), [("account.twoStepForgetNew".into(), vec![])]);
    done(&mut entry);
    assert!(entry.performed().is_empty());
    input(&mut entry, "value", 4);
    assert_eq!(entry.value("valueLength"), 4.into());
    assert_eq!(entry.value("value"), "".into());
    bar(&entry, NEXT, true);
    done(&mut entry);
    let calls = entry.performed();
    assert_eq!(calls.len(), 2);
    assert_eq!(calls[0], ("account.twoStepHoldPassword".into(), vec![]));
    let state = shown(&calls[1], ENTRY, false, true, &[SETUP.into()]);
    assert!(!state.contains("first") && !state.contains("password") && !state.contains("current"));

    let mut reentry = next_stage(&state);
    bar(&reentry, NEXT, false);
    assert!(reentry.performed().is_empty());
    done(&mut reentry);
    assert!(reentry.performed().is_empty());
    input(&mut reentry, "value", 4);
    done(&mut reentry);
    assert_eq!(reentry.performed(), [("account.twoStepMatchPassword".into(), vec!["matched".into()])]);
    reentry.handle("matched", &[false.into()]);
    assert_eq!(reentry.performed(), [("ui.shake".into(), vec!["value".into()]), ("ui.focus".into(), vec!["value".into()])]);
    assert_eq!(reentry.value("error"), "TwoStepAuth.SetupPasswordConfirmFailed".into());
    input(&mut reentry, "value", 4);
    assert_eq!(reentry.value("error"), "".into());
    done(&mut reentry);
    reentry.handle("matched", &[true.into()]);
    let state = shown(reentry.performed().last().unwrap(), ENTRY, false, true, &["TwoStepAuth.SetupHintTitle".into()]);
    assert!(!state.contains("password"));

    let mut hint = next_stage(&state);
    bar(&hint, SKIP, true);
    hint.set("value", "h");
    input(&mut hint, "value", "h");
    bar(&hint, NEXT, true);
    done(&mut hint);
    let state = shown(hint.performed().last().unwrap(), ENTRY, false, true, &[EMAIL.into()]);
    assert_eq!(state.field("hint"), &"h".into());

    let mut email = next_stage(&state);
    bar(&email, SKIP, true);
    done(&mut email);
    confirm(&mut email, "save", Value::Null, false);
    assert_eq!(
        email.performed(),
        [("account.twoStepSetPassword".into(), vec!["saved".into(), false.into(), "h".into(), "".into()])]
    );
    loading(&email);
    email.handle("saved", &[record([("error", "invalidEmail".into())])]);
    assert_eq!(email.performed(), [("ui.shake".into(), vec!["value".into()]), ("ui.focus".into(), vec!["value".into()])]);
    email.set("value", "me@x.y");
    input(&mut email, "value", "me@x.y");
    done(&mut email);
    assert_eq!(
        email.performed(),
        [("account.twoStepSetPassword".into(), vec!["saved".into(), false.into(), "h".into(), "me@x.y".into()])]
    );
    email.handle("saved", &[saved(record([("pattern", "".into()), ("codeLength", 6.into())]))]);
    let calls = email.performed();
    assert_eq!(calls.len(), 2);
    assert_eq!(shown(&calls[0], ROOT, true, false, &[]).field("pendingPattern"), &"me@x.y".into());
    let state = shown(&calls[1], ENTRY, false, true, &[EMAIL.into()]);
    assert_eq!(state.field("codeLength"), &6.into());
    assert!(!state.contains("current"));

    let mut code = next_stage(&state);
    bar(&code, NEXT, false);
    assert!(code.performed().is_empty());
    input(&mut code, "value", "12345");
    assert!(code.performed().is_empty());
    input(&mut code, "value", "12345x6");
    assert_eq!(code.value("value"), "123456".into());
    assert_eq!(code.performed(), [("account.twoStepConfirmEmail".into(), vec!["codeConfirmed".into(), "123456".into()])]);
    input(&mut code, "value", "123456x");
    assert!(code.performed().is_empty());
    code.handle("codeConfirmed", &["expired".into()]);
    assert_eq!(code.value("error"), "PHONE_CODE_EXPIRED".into());
    done(&mut code);
    code.handle("codeConfirmed", &["".into()]);
    let state = success(&code);
    assert_eq!(state.field("emailSet"), &true.into());
    assert!(!state.contains("password"));
}

#[test]
fn change_saves_at_hint_and_setup_email_needs_an_address() {
    let mut hint = open(ENTRY, &[("mode", "change".into()), ("stage", "hint".into()), ("hasSecureValues", true.into())]);
    hint.handle("appear", &[]);
    done(&mut hint);
    assert_eq!(
        hint.performed(),
        [("account.twoStepSetPassword".into(), vec!["saved".into(), true.into(), "".into(), "".into()])]
    );
    hint.handle("saved", &[record([("error", "generic".into())])]);
    assert_eq!(hint.performed(), [("ui.info".into(), vec!["UnknownError".into()])]);
    done(&mut hint);
    hint.handle("saved", &[saved(Value::Null)]);
    let state = success(&hint);
    assert_eq!(state.field("hasSecureValues"), &true.into());
    assert_eq!(state.field("emailSet"), &false.into());
    let mut with_email = open(ENTRY, &[("mode", "change".into()), ("stage", "hint".into()), ("change", true.into())]);
    done(&mut with_email);
    with_email.handle("saved", &[saved(Value::Null)]);
    assert_eq!(success(&with_email).field("emailSet"), &true.into());

    let mut email = open(ENTRY, &[("mode", "setupEmail".into()), ("stage", "email".into()), ("change", true.into())]);
    email.handle("appear", &[]);
    bar(&email, NEXT, false);
    done(&mut email);
    assert_eq!(email.performed(), [("ui.shake".into(), vec!["value".into()]), ("ui.focus".into(), vec!["value".into()])]);
    email.set("value", "a@b.c");
    input(&mut email, "value", "a@b.c");
    done(&mut email);
    assert_eq!(email.performed(), [("account.twoStepSetEmail".into(), vec!["saved".into(), "a@b.c".into()])]);
    email.handle("saved", &[record([("error", "generic".into())])]);
    assert_eq!(email.value("error"), "UnknownError".into());
    done(&mut email);
    email.handle("saved", &[saved(Value::Null)]);
    assert_eq!(success(&email).field("emailSet"), &true.into());
}

#[test]
fn recovery_code_screen() {
    let mut p = open(RESET, &[("pattern", "a***@b.c".into())]);
    p.handle("appear", &[]);
    bar(&p, DONE, false);
    input(&mut p, "code", "1x2");
    assert_eq!(p.value("code"), "12".into());
    done(&mut p);
    assert_eq!(p.performed(), [("account.twoStepRecover".into(), vec!["recovered".into(), "12".into()])]);
    loading(&p);
    p.handle("recovered", &["expired".into()]);
    assert_eq!(p.value("error"), "PHONE_CODE_EXPIRED".into());
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["code".into()]), ("ui.focus".into(), vec!["code".into()])]);
    done(&mut p);
    p.handle("recovered", &["".into()]);
    shown(p.performed().last().unwrap(), ROOT, true, true, &[]);
    p.handle("link", &["".into()]);
    confirm(&mut p, "resetConfirmed", "TwoStepAuth.ResetSuccess.Header".into(), false);
    assert_eq!(p.performed(), [("account.twoStepReset".into(), vec!["resetDone".into()])]);
    p.handle("resetDone", &[reset("limit", 1765803600)]);
    assert_eq!(p.performed(), [("ui.toast".into(), vec!["Login.FloodWait (Time.PreciseDate_m12)".into()])]);
    p.handle("resetDone", &[reset("waiting", 5)]);
    shown(p.performed().last().unwrap(), ROOT, true, true, &[]);
}
