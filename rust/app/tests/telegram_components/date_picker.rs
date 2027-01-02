use super::*;
use language::{input, record};
use loom_compiler::language::Fields;
use loom_runtime::{
    environment::{Answer, Environment, FactHost, Query},
    host::PureHost,
    session::Input,
    values::{Result, Values},
};

const DAY: i64 = 86400;
const TODAY: i64 = 20 * DAY;
const TOMORROW: i64 = TODAY + DAY;
struct Clock(i64);
const NOW: &Clock = &Clock(TODAY + 10 * 3600 + 30 * 60 + 15);

impl FactHost for Clock {
    fn resolve(&self, values: Values<'_>, queries: &[Query<'_>]) -> Result<Vec<Answer<'_>>> {
        Ok(queries
            .iter()
            .map(|q| {
                if q.opcode == loom_compiler::Builtin::ShortTime as u8 {
                    return match (values.integer(q.arguments[0]), values.integer(q.arguments[1])) {
                        (Some(12), Some(0)) => Answer::Format(&[Input::Text("12:00")]),
                        (Some(13), Some(0)) => Answer::Format(&[Input::Text("13:00")]),
                        other => panic!("{other:?}"),
                    };
                }
                assert_eq!(q.opcode, loom_compiler::Builtin::DateParts as u8);
                Answer::Format(&[Input::Int(0)])
            })
            .collect())
    }
}
impl PureHost for Clock {
    fn text_size(&self, text: &str, _: f64, _: i64) -> Option<([f64; 2], i64)> {
        Some(([7. * text.chars().count() as f64, 16.], 1))
    }
    fn reply(&self, name: &str, values: Values<'_>, args: &[loom_runtime::model::Value]) -> Result<Option<Input<'_>>> {
        if name == "app.now" {
            return Ok(Some(Input::Double(self.0 as f64)));
        }
        assert_eq!(name, "app.dateMoment");
        let seconds = values.double(args[0]).unwrap() as i64;
        let start = seconds / DAY * DAY;
        let h = seconds % DAY / 3600;
        let m = seconds / 60 % 60;
        let title = if start == TODAY { "Today".into() } else { Value::string(&format!("Day {}", start / DAY)) };
        Ok(Some(input(&record([
            ("start", start.into()),
            ("title", title),
            ("today", (start == self.0 / DAY * DAY).into()),
            ("hours", h.into()),
            ("minutes", m.into()),
            ("seconds", (seconds % 60).into()),
            ("time", Value::string(&format!("{h:02}:{m:02}"))),
        ]))))
    }
}

const TIP: &str = "Subscribe to Telegram Premium to schedule repeating messages. [Read More]()";
const INFO: &str = "Publish the post at the chosen time.";
fn environment(clock: &'static Clock) -> Environment<'static> {
    Environment::new(
        &[
            ("Schedule.SendToday", "Send today at %@"),
            ("Schedule.SendDate", "Send on %@ at %@"),
            ("Schedule.SendWhenOnline", "Send When Online"),
            ("ScheduleController.at", "at"),
            ("DateSelector.Schedule.Repeat", "Repeat"),
            ("DateSelector.Schedule.Repeat.Never", "Never"),
            ("DateSelector.Schedule.Repeat.EveryDay", "Every Day"),
            ("DateSelector.Schedule.Repeat.EveryWeek", "Every Week"),
            ("DateSelector.Schedule.Repeat.EveryTwoWeeks", "Every Two Weeks"),
            ("DateSelector.Schedule.Repeat.EveryMonth", "Every Month"),
            ("DateSelector.Schedule.Repeat.EveryThreeMonths", "Every Three Months"),
            ("DateSelector.Schedule.Repeat.EverySixMonths", "Every Six Months"),
            ("DateSelector.Schedule.Repeat.EveryYear", "Every Year"),
            ("DateSelector.Schedule.Repeat.PremiumInfo", TIP),
            ("Timer.Never", "Never (timer)"),
            ("Chat.SuggestPost.Publish.DateConfirm", "Publish %@"),
            ("Time.PreciseMediumDate_m1", "Jan %@ at %@"),
        ],
        &[],
    )
    .unwrap()
    .with_fact_host(&[loom_compiler::Builtin::DateParts as u8, loom_compiler::Builtin::ShortTime as u8], clock)
    .with_pure_host(clock)
}
fn time(h: i64, m: i64, s: Value) -> Value {
    record([("hours", h.into()), ("minutes", m.into()), ("seconds", s)])
}
const CALLS: &[&str] = &[
    "app.dateMoment",
    "app.now",
    "peers.peer",
    "account.isPremium",
    "ui.pickDay",
    "ui.shakeWhole",
    "ui.menu",
    "ui.alert",
    "ui.pass",
    "navigate.premium",
    "ui.done",
];
fn open(mode: &str, title: &str, start: Value, period: Value, online: bool, premium: bool, clock: &'static Clock) -> Page {
    let s = screen("FeatureScreensUI", "app.date_picker");
    for (key, v) in [
        ("presentation", Value::from("modal")),
        ("analytics", "app.date_picker".into()),
        ("closeButton", true.into()),
        ("width", 330.into()),
        ("ready", "online".into()),
        ("returnKey", "primary".into()),
        ("buttonState", "button".into()),
    ] {
        assert_eq!(s.document.meta.get(key), Some(&v));
    }
    let calls = bindings(&s, CALLS);
    let state = [
        ("mode", mode.into()),
        ("peerId", if mode == "schedule" { "2" } else { "" }.into()),
        ("start", start),
        ("period", period),
        ("info", if mode == "dateAction" && title.is_empty() { INFO } else { "" }.into()),
        ("action", if mode == "dateAction" { "Publish Now" } else { "" }.into()),
        ("doneTitleKey", title.into()),
    ];
    let mut p = Page::open(&s.document, Trust::App, &state, &calls, environment(clock));
    let (slot, generation, _) = subscription(&p, "peers.peer");
    let (limit, rev, _) = subscription(&p, "account.isPremium");
    let peer = if mode == "schedule" {
        record([("isSelf", false.into()), ("presence", record([("status", if online { "present" } else { "recently" }.into())]))])
    } else {
        Value::Null
    };
    p.session
        .step(&[
            Event::Source { slot, generation, value: input(&peer) },
            Event::Source { slot: limit, generation: rev, value: Input::Bool(premium) },
        ])
        .unwrap();
    assert!(p.performed().is_empty());
    p
}

fn schedule(start: i64) -> Page {
    open("schedule", "", start.into(), Value::Null, false, true, NOW)
}
fn prop(p: &Page, id: &str, key: PropKey) -> Value {
    p.property(p.find(id).unwrap(), key).unwrap()
}
fn texts(p: &Page) -> Vec<String> {
    p.texts().into_iter().filter(|s| !s.is_empty()).collect()
}
fn result(p: &Page, date: i64, period: Value) {
    assert_eq!(p.performed(), [("ui.done".into(), vec![record([("date", date.into()), ("period", period)])])]);
}

#[test]
fn default_schedule_date() {
    let p = schedule(TODAY + 15 * 3600 + 20 * 60 + 40);
    let t = time(15, 20, Value::Null);
    assert_eq!(p.value("time"), t);
    assert_eq!(p.session.instances()[p.find("time.picker").unwrap()].kind, NodeKind::TimePicker as u8);
    assert_eq!(prop(&p, "time.picker", PropKey::Markers), t);
    for id in ["time.picker", "day"] {
        assert_eq!(prop(&p, id, PropKey::Width).as_double(), Some(120.));
    }
    assert_eq!(texts(&p), ["Today", "at", "Repeat", "Never", "Send today at 15:20"]);
    assert!(p.find("send").is_some());
    for id in ["online", "info", "action"] {
        assert!(p.find(id).is_none());
    }
    assert_eq!(p.value("button"), record([]));
}

#[test]
fn later_day_titles_send_button() {
    assert_eq!(texts(&schedule(TODAY + 3 * DAY + 9 * 3600)), ["Day 23", "at", "Repeat", "Never", "Send on Day 23 at 09:00"]);
}

#[test]
fn past_time_moves_to_next_minute() {
    let p = schedule(TODAY + 8 * 3600);
    assert_eq!(p.value("time"), time(10, 31, Value::Null));
    assert!(texts(&p).contains(&"Send today at 10:31".into()));
}

#[test]
fn send_when_online() {
    let mut p = open("schedule", "", TOMORROW.into(), 604800.into(), true, true, NOW);
    assert_eq!(texts(&p), ["Day 21", "at", "Repeat", "Every Week", "Send on Day 21 at 00:00", "Send When Online"]);
    p.tap("online");
    assert_eq!(p.performed(), [("ui.done".into(), vec![record([("online", true.into()), ("period", 604800.into())])])]);
}

#[test]
fn picked_day_keeps_time() {
    let mut p = schedule(TOMORROW + 7 * 3600 + 5 * 60);
    assert_eq!(prop(&p, "day", PropKey::TapOnPress), true.into());
    p.tap("day");
    assert_eq!(p.performed(), [("ui.pickDay".into(), vec!["dayPicked".into(), "day".into(), TOMORROW.into()])]);
    let date = TODAY + 5 * DAY;
    p.handle("dayPicked", &[date.into()]);
    assert_eq!(p.value("day"), record([("start", date.into()), ("title", "Day 25".into())]));
    assert_eq!(p.value("time"), time(7, 5, Value::Null));
    assert!(texts(&p).contains(&"Send on Day 25 at 07:05".into()));
}

#[test]
fn picking_today_clamps_past_time() {
    let mut p = schedule(TOMORROW + 7 * 3600);
    p.handle("dayPicked", &[TODAY.into()]);
    assert_eq!(p.value("time"), time(10, 31, Value::Null));
    assert!(texts(&p).contains(&"Send today at 10:31".into()));
}

#[test]
fn suggested_time_tracks_clock_until_day_is_picked() {
    let mut p = open("schedule", "", Value::Null, Value::Null, false, true, &Clock(TODAY + 23 * 3600 + 52 * 60));
    for (h, m, title) in [(23, 58, "Send today at 23:58"), (0, 30, "Send on Day 21 at 00:30"), (23, 58, "Send today at 23:58")] {
        p.act("time.picker", PropKey::OnChange, &[time(h, m, Value::Null)]);
        assert_eq!(p.value("sendTitle"), title.into());
    }
    p.handle("dayPicked", &[TOMORROW.into()]);
    p.act("time.picker", PropKey::OnChange, &[time(23, 57, Value::Null)]);
    assert_eq!(p.value("sendTitle"), "Send on Day 21 at 23:57".into());
}

#[test]
fn send_and_primary_finish_once() {
    let start = TODAY + 12 * 3600;
    let new = || open("schedule", "", start.into(), DAY.into(), false, true, NOW);
    let mut p = new();
    p.tap("send");
    result(&p, start, DAY.into());
    assert!(p.session.has_handler("primary"));
    p.handle("primary", &[]);
    assert!(p.performed().is_empty());
    let mut p = new();
    p.handle("primary", &[]);
    result(&p, start, DAY.into());
}

#[test]
fn last_minute_advances_to_midnight() {
    let p = open("schedule", "", (TODAY + 23 * 3600).into(), Value::Null, false, true, &Clock(TODAY + 23 * 3600 + 59 * 60 + 10));
    assert_eq!(p.value("sendTitle"), "Send on Day 21 at 00:00".into());
    assert_eq!(p.value("time"), time(0, 0, Value::Null));
    assert_eq!(p.value("day"), record([("start", TOMORROW.into()), ("title", "Day 21".into())]));
}

fn lock(p: &Page) -> bool {
    p.kinds(NodeKind::Image).into_iter().any(|i| p.property(i, PropKey::Image) == Some("theme:Icon_EmojiLock:text".into()))
}

#[test]
fn repeat_menu_with_premium() {
    let mut p = schedule(TOMORROW);
    assert_eq!(p.property(p.find("repeat").unwrap(), PropKey::TapOnPress).unwrap_or(false.into()), false.into());
    p.tap("repeat");
    let calls = p.performed();
    assert_eq!(calls[0].0, "ui.menu");
    assert_eq!(calls[0].1[0], "periodPicked".into());
    let rows = calls[0].1[1].as_list().unwrap();
    assert_eq!(
        rows.iter().map(|v| v.string("title").unwrap()).collect::<Vec<_>>(),
        [
            "Never",
            "Every Day",
            "Every Week",
            "Every Two Weeks",
            "Every Month",
            "Every Three Months",
            "Every Six Months",
            "Every Year"
        ]
    );
    assert_eq!(rows.iter().map(|v| v.field("id").as_int().unwrap()).collect::<Vec<_>>(), (0..8).collect::<Vec<_>>());
    p.handle("periodPicked", &[4.into()]);
    assert_eq!(p.value("period"), 2592000.into());
    assert!(texts(&p).contains(&"Every Month".into()));
    assert!(!p.texts().iter().any(|t| t.is_empty()));
    p.handle("periodPicked", &[0.into()]);
    assert_eq!(p.value("period"), Value::Null);
    p.handle("periodPicked", &[7.into()]);
    p.handle("primary", &[]);
    result(&p, TOMORROW, 31536000.into());
    assert!(!lock(&p));
}

#[test]
fn locked_repeat_shows_tip() {
    let mut p = open("schedule", "", TOMORROW.into(), DAY.into(), false, false, NOW);
    assert!(lock(&p));
    assert!(texts(&p).contains(&"Every Day".into()));
    p.tap("repeat");
    assert_eq!(p.performed(), [("ui.alert".into(), vec![TIP.into(), "".into(), "premiumInfo".into()])]);
    p.handle("premiumInfo", &[]);
    assert_eq!(p.performed(), [("navigate.premium".into(), vec![])]);
    p.handle("primary", &[]);
    result(&p, TOMORROW, DAY.into());
}

#[test]
fn unknown_period_is_preserved() {
    let mut p = open("schedule", "", TOMORROW.into(), 3600.into(), false, true, NOW);
    assert!(texts(&p).contains(&"Never (timer)".into()));
    p.handle("primary", &[]);
    result(&p, TOMORROW, 3600.into());
}

#[test]
fn close_and_escape_cancel_once_other_keys_pass() {
    let mut p = schedule(TOMORROW);
    p.handle("closeButton", &[]);
    assert_eq!(p.performed(), [("ui.done".into(), vec!["cancel".into()])]);
    p.handle("key", &["escape".into()]);
    assert!(p.performed().is_empty());
    let mut another = schedule(TOMORROW);
    another.handle("key", &["escape".into()]);
    assert_eq!(another.performed(), [("ui.done".into(), vec!["cancel".into()])]);
    for name in ["return", "tab", "up", "down", "left", "right", "delete", "search", "cmd1"] {
        p.handle("key", &[name.into()]);
        assert_eq!(p.performed(), [("ui.pass".into(), vec![])]);
    }
    assert!(!p.session.has_handler("close"));
}

#[test]
fn date_action_offers_info_and_publish_now() {
    let start = TOMORROW + 3600 + 42;
    let new = || open("dateAction", "", start.into(), Value::Null, false, true, NOW);
    let mut p = new();
    assert_eq!(prop(&p, "info", PropKey::Text), INFO.into());
    assert_eq!(texts(&p), ["Day 21", "at", INFO, "Publish Now"]);
    assert!(p.find("repeat").is_none() && p.find("send").is_none());
    assert_eq!(p.value("time"), time(1, 0, 42.into()));
    assert_eq!(prop(&p, "time.picker", PropKey::Markers), time(1, 0, 42.into()));
    p.tap("action");
    assert_eq!(p.performed(), [("ui.done".into(), vec!["action".into()])]);
    p.handle("primary", &[]);
    assert!(p.performed().is_empty());
    let mut p = new();
    p.handle("primary", &[]);
    result(&p, start, Value::Null);
}

#[test]
fn date_mode_keeps_seconds() {
    let start = TODAY + 2 * DAY + 6 * 3600 + 7 * 60 + 8;
    let mut p = open("date", "", start.into(), Value::Null, false, true, NOW);
    assert_eq!(p.value("time"), time(6, 7, 8.into()));
    assert_eq!(prop(&p, "time.picker", PropKey::Markers), time(6, 7, 8.into()));
    for id in ["time.picker", "day"] {
        assert_eq!(prop(&p, id, PropKey::Width).as_double(), Some(135.));
    }
    assert_eq!(texts(&p), ["Day 22"]);
    for id in ["repeat", "send", "online", "info", "action"] {
        assert!(p.find(id).is_none());
    }
    assert_eq!(p.value("button"), record([]));
    p.handle("primary", &[]);
    result(&p, start, Value::Null);
}

#[test]
fn past_time_shakes_until_future_day_selected() {
    let mut p = schedule(TODAY + 12 * 3600);
    p.act("time.picker", PropKey::OnChange, &[time(9, 0, Value::Null)]);
    p.tap("send");
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["time".into()])]);
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["time".into()])]);
    p.session.refresh_environment(environment(&Clock(TOMORROW + 60))).unwrap();
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["time".into()])]);
    let future = TODAY + 2 * DAY;
    p.handle("dayPicked", &[future.into()]);
    assert!(texts(&p).contains(&"Send on Day 22 at 09:00".into()));
    p.handle("primary", &[]);
    result(&p, future + 9 * 3600, Value::Null);
}

#[test]
fn rows_match_picker_width() {
    let p = schedule(TOMORROW);
    let s = screen("FeatureScreensUI", "app.date_picker");
    let calls = bindings(&s, CALLS);
    let state: Vec<_> = s.document.state.iter().map(|slot| (&*slot.name, p.value(&slot.name))).collect();
    let v = View::open(&s.document, &state, Opening { size: [330., 400.], ..CHAT }, &calls, environment(NOW));
    let pickers = v.named("pickers");
    assert_eq!(v.frame(pickers), [0., 0., 284., 30.]);
    assert_eq!(v.frame(v.named("day")), [0., 0., 120., 30.]);
    assert_eq!(v.frame(v.named("time")), [164., 0., 120., 30.]);
    let repeat = v.named("repeat");
    let parent = |e| v.tree().n(e).parent;
    assert_eq!(v.frame(parent(repeat)), [0., 50., 284., 50.]);
    let [x, _, w, _] = v.frame(repeat);
    assert_eq!(x + w, 284.);
    assert_eq!(v.frame(v.named("send")), [0., 110., 284., 40.]);
    assert_eq!(v.frame(parent(parent(pickers)))[0], 23.);
}

#[test]
fn time_edits_retitle_schedule_and_action() {
    let noon = TODAY + 12 * 3600;
    let mut p = schedule(noon);
    p.act("time.picker", PropKey::OnChange, &[time(18, 45, Value::Null)]);
    assert_eq!(p.value("time"), time(18, 45, Value::Null));
    assert!(texts(&p).contains(&"Send today at 18:45".into()));
    let mut action = open("dateAction", "Chat.SuggestPost.Publish.DateConfirm", noon.into(), Value::Null, false, true, NOW);
    let before = action.value("button").field("title").text();
    action.act("time.picker", PropKey::OnChange, &[time(13, 0, 30.into())]);
    let after = action.value("button").field("title").text();
    assert!(before.starts_with("Publish ") && after.starts_with("Publish "));
    assert_ne!(before, after);
}
