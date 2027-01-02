use super::*;

fn counted(out: &mut Vec<u8>, text: &str) {
    out.extend_from_slice(&(text.len() as u32).to_le_bytes());
    out.extend_from_slice(text.as_bytes());
}

fn encode(out: &mut Vec<u8>, value: &Value) {
    match value {
        Value::Other => out.push(0),
        Value::Boolean => out.extend_from_slice(&[1, 1]),
        Value::Number(number) => {
            out.push(2);
            out.extend_from_slice(&number.to_le_bytes());
        }
        Value::Text { flags, text } => {
            out.extend_from_slice(&[3, *flags]);
            counted(out, text);
        }
        Value::List(items) => {
            out.push(4);
            out.extend_from_slice(&(items.len() as u32).to_le_bytes());
            items.iter().for_each(|item| encode(out, item));
        }
    }
}

fn event(name: &str, params: &Params) -> Vec<u8> {
    let mut message = vec![0];
    counted(&mut message, name);
    message.extend_from_slice(&(params.len() as u32).to_le_bytes());
    for (key, value) in params {
        counted(&mut message, key);
        encode(&mut message, value);
    }
    message
}

fn check(name: &str, params: &Params) -> Vec<String> {
    let reply = answer(&event(name, params)).unwrap();
    let mut reader = Reader(&reply);
    let count = reader.count().unwrap();
    let problems = (0..count).map(|_| reader.text().unwrap().to_owned()).collect();
    reader.end().unwrap();
    problems
}

fn text(text: &str) -> Value<'_> {
    Value::Text { flags: METADATA, text }
}

fn number(number: f64) -> Value<'static> {
    Value::Number(number)
}

#[test]
fn unknown_events_and_params_are_refused() {
    assert_eq!(check("nope", &[]), ["unknown event nope"]);
    assert_eq!(check("chat.message.send", &[("kind", text("text"))]), [""; 0]);
    assert_eq!(
        check("chat.message.send", &[("text", text("hi"))]),
        ["chat.message.send has unknown param text", "chat.message.send is missing kind"]
    );
    assert_eq!(check("chat.message.send", &[("kind", text("hi"))]), ["chat.message.send has invalid param kind"]);
}

#[test]
fn every_kind_of_value_keeps_its_type() {
    assert_eq!(check("call.start", &[("video", Value::Boolean)]), [""; 0]);
    assert_eq!(check("call.start", &[("video", text("true"))]), ["call.start has invalid param video"]);
    assert_eq!(check("call.start", &[("video", number(1.0))]), ["call.start has invalid param video"]);
    for good in [0.0, -0.0, 5.0, MAXIMUM_INTEGER] {
        assert_eq!(check("app.background", &[("duration_ms", number(good))]), [""; 0], "{good}");
    }
    for bad in [-1.0, 0.5, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, MAXIMUM_INTEGER + 1.0] {
        assert_eq!(
            check("app.background", &[("duration_ms", number(bad))]),
            ["app.background has invalid param duration_ms"],
            "{bad}"
        );
    }
}

#[test]
fn common_params_are_checked() {
    let long = "a".repeat(MAXIMUM_METADATA + 1);
    let session = Value::Text { flags: METADATA | UUID, text: "id" };
    assert_eq!(check("app.foreground", &[("app_version", text(&long[1..]))]), [""; 0]);
    assert_eq!(
        check("app.foreground", &[("app_version", text(&long))]),
        ["app.foreground has invalid param app_version"]
    );
    let unsafe_text = Value::Text { flags: UUID, text: "a b" };
    assert_eq!(check("app.foreground", &[("build", unsafe_text)]), ["app.foreground has invalid param build"]);
    assert_eq!(check("app.foreground", &[("session_id", session)]), [""; 0]);
    assert_eq!(check("app.foreground", &[("session_id", text("id"))]), ["app.foreground has invalid session_id"]);
    assert_eq!(check("app.foreground", &[("schema_version", number(1.0))]), [""; 0]);
    assert_eq!(
        check("app.foreground", &[("schema_version", number(2.0))]),
        ["app.foreground has invalid schema_version"]
    );
    assert_eq!(check("app.foreground", &[("platform", text("macos"))]), [""; 0]);
    assert_eq!(check("app.foreground", &[("platform", text("ios"))]), ["app.foreground has invalid platform"]);
    assert_eq!(
        check("app.foreground", &[("platform", text("nope"))]),
        ["app.foreground has invalid param platform", "app.foreground has invalid platform"]
    );
}

#[test]
fn menu_items_and_setting_values_belong_to_their_own() {
    assert_eq!(check("menu.select", &[("item", text("reply")), ("menu", text("chat.message"))]), [""; 0]);
    assert_eq!(
        check("menu.select", &[("item", text("reply")), ("menu", text("chat.header"))]),
        ["menu.select has invalid param item"]
    );
    assert_eq!(
        check("menu.select", &[("item", text("reply"))]),
        ["menu.select has invalid param item", "menu.select is missing menu"]
    );
    assert_eq!(check("settings.change", &[("setting", text("privacy.last_seen")), ("value", text("nobody"))]), [""; 0]);
    assert_eq!(
        check("settings.change", &[("setting", text("privacy.last_seen")), ("value", text("disabled"))]),
        ["settings.change has invalid param value"]
    );
}

fn steps<'a>(list: &[(&'a str, f64)]) -> Value<'a> {
    Value::List(list.iter().map(|&(step, time)| Value::List(vec![text(step), number(time)])).collect())
}

fn quick_forward(list: Value<'_>, count: f64, duration: f64) -> Vec<String> {
    check(
        "flow.end",
        &[
            ("duration_ms", number(duration)),
            ("entry_point", text("quick_forward_menu")),
            ("flow", text("chat.quick_forward")),
            ("outcome", text("success")),
            ("step_count", number(count)),
            ("steps", list),
        ],
    )
}

#[test]
fn steps_of_a_flow_are_ordered_coarse_and_counted() {
    let flow = find(tables::FLOWS, "chat.quick_forward").unwrap();
    let (first, second) = (flow.steps[0], flow.steps[1]);
    let entry = find(flow.params, "entry_point").unwrap();
    let Rule::Values(entries) = entry else { panic!() };
    let run = |list: &[(&str, f64)], count, duration| {
        quick_forward(steps(list), count, duration)
            .into_iter()
            .filter(|problem| !(entries.first() != Some(&"quick_forward_menu") && problem.ends_with("entry_point")))
            .collect::<Vec<_>>()
    };
    let refused = ["flow.end has invalid param steps"];
    assert_eq!(run(&[(first, 0.0), (second, 1000.0)], 2.0, 1000.0), [""; 0]);
    assert_eq!(run(&[(first, 0.0), (first, 1000.0)], 2.0, 1000.0), refused);
    assert_eq!(run(&[(first, 1000.0), (second, 0.0)], 2.0, 1000.0), refused);
    assert_eq!(run(&[(first, 2000.0)], 1.0, 1000.0), refused);
    assert_eq!(run(&[(first, 500.0)], 1.0, 1000.0), refused);
    assert_eq!(run(&[(first, 0.0)], 1.0, 1500.0), refused);
    assert_eq!(run(&[("nope", 0.0)], 1.0, 1000.0), refused);
    assert_eq!(run(&[(first, 0.0)], 2.0, 1000.0), refused);
    assert_eq!(run(&[(first, 0.0), (second, 0.0)], 1.0, 1000.0), refused);
    let full: Vec<_> = (0..MAXIMUM_STEPS).map(|index| (if index % 2 == 0 { first } else { second }, 0.0)).collect();
    assert_eq!(run(&full, 60.0, 0.0), [""; 0]);
    let mut over = full.clone();
    over.push((first, 0.0));
    assert_eq!(run(&over, 60.0, 0.0), refused);
    assert_eq!(run(&over, 51.0, 0.0), refused);
}

#[test]
fn flows_answer_for_their_values_and_steps() {
    let ask = |flow: &str, key: &str, value: Option<Value>| {
        let mut message = vec![1];
        counted(&mut message, flow);
        counted(&mut message, key);
        message.push(u8::from(value.is_some()));
        value.iter().for_each(|value| encode(&mut message, value));
        answer(&message).unwrap()
    };
    assert_eq!(ask("chat.media_edit", "scheduled", Some(Value::Boolean)), [1]);
    assert_eq!(ask("chat.media_edit", "scheduled", Some(text("yes"))), [0]);
    assert_eq!(ask("chat.media_edit", "scheduled", None), [1]);
    assert_eq!(ask("chat.media_edit", "nope", None), [0]);
    assert_eq!(ask("nope", "scheduled", None), [0]);
    let step = |flow: &str, step: &str| {
        let mut message = vec![2];
        counted(&mut message, flow);
        counted(&mut message, step);
        answer(&message).unwrap()
    };
    assert_eq!(step("chat.quick_forward", ""), [232, 3, 0, 0, 0]);
    assert_eq!(step("chat.media_edit", "paste")[4], 1);
    assert_eq!(step("chat.media_edit", "nope")[4], 0);
    assert_eq!(step("nope", "paste"), [0u8; 0]);
}

#[test]
fn unreadable_messages_get_no_answer() {
    let good = event("app.foreground", &[("build", text("1"))]);
    assert!(answer(&good).is_some());
    for end in 0..good.len() {
        assert_eq!(answer(&good[..end]), None, "{end}");
    }
    assert_eq!(answer(&[good.as_slice(), &[0]].concat()), None);
    assert_eq!(answer(&[9]), None);
}

#[test]
fn only_registered_screens_are_reported() {
    assert_eq!(check("screen.show", &[("screen", text("chat"))]), [""; 0]);
    assert_eq!(check("screen.show", &[("screen", text("chat.secret_name"))]), ["screen.show has invalid param screen"]);
}

#[test]
fn a_result_goes_only_with_its_outcomes() {
    let share = |outcome: &str| {
        check(
            "flow.end",
            &[("flow", text("chat.quick_forward")), ("outcome", text(outcome)), ("result", text("success"))],
        )
        .into_iter()
        .filter(|problem| problem.ends_with("incompatible param result"))
        .count()
    };
    assert_eq!(share("success"), 0);
    assert_eq!(share("fail"), 0);
    assert_eq!(share("abandoned"), 1);
}
