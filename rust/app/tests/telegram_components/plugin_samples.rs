use super::*;
use language::{binding, input, list, record};
use loom_compiler::Builtin;
use loom_runtime::environment::{Answer, Environment, Fact};
use loom_runtime::session::Input;

const PLUGIN: &str = r#"{"name":"plugin","functions":[
    {"name":"grants","kind":"source","access":"user"},
    {"name":"request","kind":"async","access":"user","parameters":["permission"]},
    {"name":"confirm","kind":"async","access":"user","parameters":["title","message","button","destructive"],"optional":2},
    {"name":"scheduleNotification","kind":"async","access":"user","parameters":["id","at","title","body"],"optional":1},
    {"name":"cancelNotification","kind":"action","access":"user","parameters":["id"]},
    {"name":"openChat","kind":"async","access":"user","parameters":["peerId","messageId"],"optional":1},
    {"name":"openURL","kind":"async","access":"user","parameters":["url"]}
]}"#;

fn message(id: &str, text: &str) -> Value {
    record([
        ("author", Value::Null),
        ("editedAt", Value::Null),
        ("entities", list::<Value>([])),
        ("forwards", Value::Null),
        ("groupingKey", Value::Null),
        ("hasSummary", false.into()),
        ("hasTranslation", false.into()),
        ("id", id.into()),
        ("isEdited", false.into()),
        ("isIncoming", true.into()),
        ("isPinned", false.into()),
        ("isRead", false.into()),
        ("media", list::<Value>([])),
        ("peerId", "peer:2:42".into()),
        ("reactions", list::<Value>([])),
        ("replyCount", 0.into()),
        ("replyToAuthorId", Value::Null),
        ("replyToMessageId", Value::Null),
        ("text", text.into()),
        ("threadId", Value::Null),
        ("timestamp", 1795342800.into()),
        ("views", Value::Null),
        ("webPage", Value::Null),
    ])
}

#[test]
fn reminders_refill_the_note_with_the_newly_chosen_message() {
    let mut libraries = language::declared(&[
        PLUGIN,
        r#"{"name":"telegram","functions":[{"name":"messages.get","kind":"source","access":"user","parameters":["id"]}]}"#,
    ]);
    libraries.declare(component_environment("store").libraries.library("store").unwrap().clone());
    let (compiled, _) = language::built_with(
        include_str!("../../../../tools/loom-plugins/reminders/documents/main.loom"),
        None,
        &[
            ("./chrome.loom", include_str!("../../../../tools/loom-plugins/reminders/documents/chrome.loom")),
            ("./model.loom", include_str!("../../../../tools/loom-plugins/reminders/documents/model.loom")),
        ],
        &libraries,
    )
    .unwrap();
    let calls = [
        binding("time.now", Kind::Source, Trust::Untrusted, [0, 2]),
        binding("plugin.grants", Kind::Source, Trust::User, [0, 0]),
        binding("store.watch", Kind::Source, Trust::User, [1, 2]),
        binding("telegram.messages.get", Kind::Source, Trust::User, [1, 1]),
    ];
    let context = |id: &str| {
        record([("point", "floatingPanel".into()), ("peerId", "peer:2:42".into()), ("messageId", id.into())])
    };
    let state =
        [("context", context("message:2:42:0:1")), ("grants", list(["messages.read", "notifications", "store"]))];
    let env = Environment::new(
        &[],
        &[
            Fact {
                opcode: Builtin::FormatDate as u8,
                arguments: &[Input::Int(1795351800), Input::Text("dateTime")],
                answer: Answer::Value(Input::Text("12:30")),
            },
            Fact {
                opcode: Builtin::FormatDate as u8,
                arguments: &[Input::Int(1795355400), Input::Text("dateTime")],
                answer: Answer::Value(Input::Text("13:30")),
            },
            Fact {
                opcode: Builtin::RelativeDate as u8,
                arguments: &[Input::Int(1795351800), Input::Int(1795350000)],
                answer: Answer::Value(Input::Text("in 30 minutes")),
            },
            Fact {
                opcode: Builtin::RelativeDate as u8,
                arguments: &[Input::Int(1795355400), Input::Int(1795350000)],
                answer: Answer::Value(Input::Text("in 90 minutes")),
            },
        ],
    )
    .unwrap();
    let mut page = Page::open(&compiled.document, Trust::User, &state, &calls, env);
    for id in ["message:2:42:0:1", "message:2:42:0:2"] {
        page.set("context", context(id));
        page.handle("invoke", &[context(id)]);
        let (slot, generation, args) = subscription(&page, "telegram.messages.get");
        assert_eq!(args, [Value::from(id)]);
        page.session.step(&[Event::Source { slot, generation, value: input(&message(id, id)) }]).unwrap();
        assert_eq!(page.value("noteDraft"), Value::from(id));
    }
}

#[test]
fn paged_samples_keep_earlier_rows_when_loading_more() {
    let mut libraries = language::declared(&[
        PLUGIN,
        r#"{"name":"telegram","functions":[
            {"name":"chats.list","kind":"source","access":"user","parameters":["folder","count"]},
            {"name":"messages.media","kind":"source","access":"user","parameters":["peerId","filter","count","cursor"]},
            {"name":"messages.resolveLink","kind":"source","access":"user","parameters":["slug"]},
            {"name":"search.messages","kind":"source","access":"user","parameters":["query","filter","peerId","count","cursor","fromPeerId","minDate","maxDate","scope","folderId"]},
            {"name":"search.count","kind":"source","access":"user","parameters":["query","filter","peerId","fromPeerId","minDate","maxDate","scope","folderId"]},
            {"name":"search.count","kind":"async","access":"user","parameters":["query","filter","peerId","fromPeerId","minDate","maxDate","scope","folderId"]}
        ]}"#,
    ]);
    libraries.declare(component_environment("store").libraries.library("store").unwrap().clone());
    for (slug, module, source, cursor, prefix, grants) in [
        (
            "link-collector",
            "parser",
            "telegram.messages.media",
            3,
            "link-",
            list(["chats.read", "links:*", "links:telegram", "messages.read", "store"]),
        ),
        ("smart-search", "filters", "telegram.search.messages", 4, "hit-", list(["messages.read", "store"])),
    ] {
        let folder = format!("../../tools/loom-plugins/{slug}/documents");
        let read = |file: &str| std::fs::read_to_string(format!("{folder}/{file}.loom")).unwrap();
        let (compiled, _) = language::built_with(
            &read("main"),
            None,
            &[("./chrome.loom", &read("chrome")), (&format!("./{module}.loom"), &read(module))],
            &libraries,
        )
        .unwrap();
        let calls = [
            binding("time.now", Kind::Source, Trust::Untrusted, [0, 2]),
            binding("plugin.grants", Kind::Source, Trust::User, [0, 0]),
            binding("store.watch", Kind::Source, Trust::User, [1, 2]),
            binding("telegram.chats.list", Kind::Source, Trust::User, [2, 2]),
            binding("telegram.messages.media", Kind::Source, Trust::User, [4, 4]),
            binding("telegram.messages.resolveLink", Kind::Source, Trust::User, [1, 1]),
            binding("telegram.search.messages", Kind::Source, Trust::User, [10, 10]),
            binding("telegram.search.count", Kind::Source, Trust::User, [8, 8]),
        ];
        let context = record([("point", "sidePanel".into()), ("peerId", "peer:2:42".into())]);
        let mut view = View::open(
            &compiled.document,
            &[("context", context.clone()), ("grants", grants)],
            Opening { trust: Trust::User, size: [390., 900.], ..CHAT },
            &calls,
            Environment::new(
                &[],
                &[Fact {
                    opcode: Builtin::RelativeDate as u8,
                    arguments: &[Input::Int(1795342800), Input::Int(1795350000)],
                    answer: Answer::Value(Input::Text("2 hours ago")),
                }],
            )
            .unwrap(),
        );
        view.page.with_session(|s| s.step(&[Event::Handler("invoke", &[input(&context)])])).unwrap();
        view.page.with_session(|s| s.activate_sources()).unwrap();
        let next = Value::from("m:2:42:0:2:1795342800");
        for (index, id) in ["message:2:42:0:2", "message:2:42:0:1"].into_iter().enumerate() {
            let first = index == 0;
            if !first {
                view.tap("load-more");
            }
            let session = view.session();
            let (slot, generation, args) = session
                .effects()
                .iter()
                .find_map(|effect| {
                    let Effect::Subscribe { slot, generation, args, function, .. } = effect else { return None };
                    let doc = session.document();
                    (doc.constants.string(doc.functions[*function as usize]) == Some(source)).then_some((
                        *slot,
                        *generation,
                        args,
                    ))
                })
                .unwrap();
            assert_eq!(language::read(session.values(), args[cursor]), if first { Value::Null } else { next.clone() });
            let rows = list([message(id, "spec https://example.org")]);
            let reply = record([
                ("items", rows.clone()),
                ("messages", rows),
                ("totalCount", 2.into()),
                ("isComplete", (!first).into()),
                ("hasEarlier", first.into()),
                ("hasLater", (!first).into()),
                ("nextCursor", if first { next.clone() } else { Value::Null }),
            ]);
            view.page.with_session(|s| s.step(&[Event::Source { slot, generation, value: input(&reply) }])).unwrap();
            view.layout();
        }
        let [earlier, later] = [2, 1].map(|id| {
            let row = view.named(&format!("{prefix}message:2:42:0:{id}"));
            let instance = view.page.snapshot().unwrap().layout.instance(row).unwrap();
            view.page.inspected_frame(instance).unwrap().y
        });
        assert!(earlier < later, "{slug}: {earlier} >= {later}");
    }
}

#[test]
fn chat_insights_ranges_end_today() {
    use std::time::{SystemTime, UNIX_EPOCH};

    let libraries = language::declared(&[
        PLUGIN,
        r#"{"name":"telegram","functions":[
            {"name":"chats.list","kind":"source","access":"user","parameters":["folder","count"]},
            {"name":"messages.inRange","kind":"source","access":"user","parameters":["peerId","from","to","count"]},
            {"name":"messages.mediaCounts","kind":"source","access":"user","parameters":["peerId"]},
            {"name":"stats.group","kind":"source","access":"user","parameters":["peerId"]}
        ]}"#,
    ]);
    let (compiled, _) = language::built_with(
        include_str!("../../../../tools/loom-plugins/chat-insights/documents/main.loom"),
        None,
        &[
            ("./chrome.loom", include_str!("../../../../tools/loom-plugins/chat-insights/documents/chrome.loom")),
            ("./metrics.loom", include_str!("../../../../tools/loom-plugins/chat-insights/documents/metrics.loom")),
        ],
        &libraries,
    )
    .unwrap();
    let calls = [
        binding("plugin.grants", Kind::Source, Trust::User, [0, 0]),
        binding("telegram.chats.list", Kind::Source, Trust::User, [2, 2]),
        binding("telegram.messages.inRange", Kind::Source, Trust::User, [4, 4]),
        binding("telegram.messages.mediaCounts", Kind::Source, Trust::User, [1, 1]),
        binding("telegram.stats.group", Kind::Source, Trust::User, [1, 1]),
    ];
    let context = record([("point", "sidePanel".into()), ("peerId", "peer:2:42".into())]);
    let state = [("context", context.clone()), ("grants", list(["chats.read", "messages.read", "stats.read"]))];
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64;
    let end = now / 86400 * 86400 + 86399;
    let start = end + 1 - 7 * 86400;
    let author = |id: &str, title: &str, username: &str| {
        record([
            ("avatars", list::<Value>([])),
            ("id", id.into()),
            ("kind", "user".into()),
            ("title", title.into()),
            ("username", username.into()),
        ])
    };
    let authors = [author("peer:0:9", "Avery Chen", "avery"), author("peer:0:12", "Sam Patel", "sampatel")];
    let mut items = Vec::new();
    let mut timezone = Vec::new();
    for (day, count) in [2, 4, 3, 6, 5, 8, 4].into_iter().enumerate() {
        for index in 0..count {
            let id = 100 + items.len();
            let timestamp = start + day as i64 * 86400 + 3600 + index as i64 * 1800;
            let mut item = message(&format!("message:2:42:0:{id}"), &format!("Activity log #{id}"));
            let Value::Record(fields) = &mut item else { unreachable!() };
            fields.set("author", authors[index % 2].clone());
            fields.set("timestamp", timestamp.into());
            fields.set("isIncoming", (index % 2 == 0).into());
            fields.set("isRead", true.into());
            let row = input(&item);
            let Input::Record(fields) = row else { unreachable!() };
            let (_, time) = fields.iter().find(|(key, _)| *key == "timestamp").unwrap();
            timezone.push(loom_runtime::environment::LibraryFact {
                name: "time.dateParts",
                arguments: std::slice::from_ref(time),
                facts: &[Input::Int(0)],
            });
            items.push(row);
        }
    }
    let env = Environment::default().with_library_facts(&timezone).unwrap();
    let mut page = Page::open(&compiled.document, Trust::User, &state, &calls, env);
    page.handle("invoke", &[context]);
    let (slot, generation, args) = subscription(&page, "telegram.messages.inRange");
    assert_eq!(args, ["peer:2:42".into(), start.into(), end.into(), 200.into()]);

    let reply = Input::Record(&[
        ("from", Input::Int(start)),
        ("hasEarlier", Input::Bool(true)),
        ("hasLater", Input::Bool(false)),
        ("items", Input::List(&items)),
        ("nextCursor", Input::Text("m:2:42:0:100:1794877200")),
        ("to", Input::Int(end)),
    ]);
    page.session.step(&[Event::Source { slot, generation, value: reply }]).unwrap();
    assert!(page.find("daily-chart").is_some());
    page.tap("range-day");
    let (_, _, args) = subscription(&page, "telegram.messages.inRange");
    assert_eq!(args, ["peer:2:42".into(), (end + 1 - 2 * 86400).into(), end.into(), 200.into()]);
}
