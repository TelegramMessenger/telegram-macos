use super::*;
use language::{input, list, record};
use loom_compiler::language::Fields;
use loom_runtime::{
    environment::Environment,
    host::{PureHost, TextFacts, TextQuery, TextRow},
    session::Input,
    values::{Result, Values},
};

struct TopicText;
impl PureHost for TopicText {
    fn text_facts(&self, q: &TextQuery<'_>) -> Option<TextFacts> {
        let text = q.values.text(q.text).unwrap();
        if q.name == "text.measure" {
            return Some(TextFacts::Size([7. * text.chars().count() as f64, 16.], 1));
        }
        let ink = (!text.is_empty()).then_some([0., -8., 7., 8.]);
        Some(TextFacts::Rows(vec![TextRow { text, width: 7., baseline: 10., ink }]))
    }
    fn reply(&self, _: &str, _: Values<'_>, _: &[loom_runtime::model::Value]) -> Result<Option<Input<'_>>> {
        Ok(None)
    }
}

const INITIALS: [(&str, &str, &str); 4] =
    [("empty", "", "A"), ("accent", "e\u{301}clair", "É"), ("family", "👨‍👩‍👧‍👦Family", "👨‍👩‍👧‍👦"), ("flag", "🇯🇵Japan", "🇯🇵")];

fn items(forum: bool) -> Value {
    let red = Value::Int(0xfb6f5f);
    let row = |id: &str, title: &str, topic: Value, thread: &str, color: Value, avatar: &str, media: Value| {
        let saved = id == "peer:1";
        let peer = saved || id == "peer:300";
        record([
            ("id", id.into()),
            ("kind", if peer { "peer" } else { "topic" }.into()),
            ("peerId", if saved { "1" } else { "300" }.into()),
            ("threadId", thread.into()),
            ("avatar", avatar.into()),
            ("topicTitle", topic),
            ("topicMedia", media),
            ("isSaved", saved.into()),
            ("iconColor", color),
            ("title", title.into()),
            ("isCommunity", false.into()),
            ("isForum", (id == "peer:300").into()),
            ("isMonoforum", false.into()),
        ])
    };
    let topic = |id: &str, title: &str| row(id, "Forum", title.into(), "", red.clone(), "", Value::Null);
    let (rows, saved) = if forum {
        let mut rows = vec![];
        for (id, title, initial) in INITIALS {
            rows.extend([topic(id, title), topic(&format!("{id}.initial"), initial)])
        }
        rows.extend([
            topic("blank", " "),
            row("blue", "Forum", "A".into(), "", 0x6fb9f0i64.into(), "", Value::Null),
            row("general", "Forum", "🇯🇵Japan".into(), "", red.clone(), "topic:general", Value::Null),
            row("custom", "Forum", "👨‍👩‍👧‍👦Family".into(), "", red.clone(), "", "shareExt:topic:42".into()),
            row("topic:2", "News", Value::Null, "2", red.clone(), "", Value::Null),
            row("topic:3", "", Value::Null, "3", 123456i64.into(), "", Value::Null),
            row("topic:4", "", Value::Null, "4", Value::Null, "", Value::Null),
        ]);
        (list(rows), Value::Null)
    } else {
        (
            list([row("peer:300", "Forum", Value::Null, "", red.clone(), "peer:300", Value::Null)]),
            row("peer:1", "", Value::Null, "", red.clone(), "peerLook:saved", Value::Null),
        )
    };
    record([
        ("ready", true.into()),
        ("loading", false.into()),
        ("mode", if forum { "forum" } else { "chats" }.into()),
        ("id", if forum { "300" } else { "" }.into()),
        ("query", "".into()),
        ("title", if forum { "Forum" } else { "" }.into()),
        ("saved", saved),
        ("rows", rows),
        ("communityChildren", record([])),
    ])
}

fn first(p: &Page, i: usize) -> usize {
    let nodes = p.session.instances();
    let j = nodes.iter().position(|node| node.parent == Some(i as u32)).unwrap();
    if loom_runtime::layout::tree::Kind::from_code(nodes[j].kind).unwrap().transparent() { first(p, j) } else { j }
}

fn badge(p: &Page, id: &str, content: Option<&[&str]>, colors: &[[&str; 2]]) {
    let nodes = p.session.instances();
    let root = p.find(id).unwrap_or_else(|| panic!("missing {id}"));
    let mut actual = vec![];
    let mut gradients = vec![];
    for (i, node) in nodes.iter().enumerate() {
        if !std::iter::successors(Some(i), |&n| nodes[n].parent.map(|j| j as usize)).any(|n| n == root) {
            continue;
        }
        if let Some(g @ Value::Record(_)) = p.property(i, PropKey::Gradient) {
            gradients.push(g.field("colors").clone())
        }
        let key = if node.kind == NodeKind::Text as u8 {
            PropKey::Text
        } else if [NodeKind::Image as u8, NodeKind::Media as u8].contains(&node.kind) {
            PropKey::Image
        } else {
            continue;
        };
        actual.push(p.property(i, key).unwrap_or(Value::Null).text());
    }
    if let Some(expected) = content {
        assert_eq!(actual, expected, "{id}")
    }
    assert_eq!(gradients, colors.iter().map(|&c| list(c)).collect::<Vec<_>>(), "{id}");
}

#[test]
fn topic_badges() {
    let s = Options::parse(&[
        "../../TelegramShare/Loom/share.extension.loom".into(),
        "--prelude".into(),
        "../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom".into(),
    ])
    .unwrap()
    .load()
    .unwrap();
    let calls = bindings(
        &s,
        &[
            "shareExtension.accounts",
            "shareExtension.folders",
            "shareExtension.items",
            "shareExtension.ready",
            "shareExtension.scrollTop",
            "shareExtension.clearSearchField",
            "shareExtension.cancel",
            "shareExtension.trackSearchSelection",
            "shareExtension.selectionChanged",
            "shareExtension.send",
            "shareExtension.insertNewline",
            "shareExtension.switchAccount",
            "ui.pass",
        ],
    );
    let mut env = Environment::default().with_pure_host(&TopicText);
    env.eager_rows = true;
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, env);
    let accounts = record([
        ("primary", "1".into()),
        ("accounts", list([record([("id", "1".into()), ("title", "Primary".into()), ("avatar", "account:1".into())])])),
    ]);
    let folders = list([record([]), record([("id", 2i64.into()), ("title", "Folder 2".into())])]);
    let events =
        [("shareExtension.accounts", accounts), ("shareExtension.folders", folders), ("shareExtension.items", items(false))].map(
            |(name, data)| {
                let (slot, generation, _) = subscription(&p, name);
                Event::Source { slot, generation, value: input(&data) }
            },
        );
    p.session.step(&events).unwrap();
    let icon = first(&p, first(&p, p.find("peer:1").unwrap()));
    assert_eq!(p.property(icon, PropKey::Image), Some("theme:Icon_SearchSaved:white".into()));
    badge(&p, "peer:1", None, &[["peerAvatarBlueTop", "peerAvatarBlueBottom"]]);
    p.tap("peer:300");
    let (slot, generation, args) = subscription(&p, "shareExtension.items");
    assert_eq!(args[0], "forum".into());
    p.session.step(&[Event::Source { slot, generation, value: input(&items(true)) }]).unwrap();
    badge(&p, "topic:2", Some(&["N", "News"]), &[["#fb6f5f", "#d72615"], ["#dc1908", "#b61506"]]);
    badge(&p, "topic:3", Some(&["A", ""]), &[["#6fb9f0", "#0261e4"], ["#026cb5", "#064bb7"]]);
    badge(&p, "topic:4", Some(&[""]), &[]);
    for (id, title, initial) in INITIALS {
        let expected = if id == "accent" { "E\u{301}" } else { initial };
        badge(&p, id, Some(&[expected, title]), &[["#fb6f5f", "#d72615"], ["#dc1908", "#b61506"]])
    }
    for (id, kind, image) in [("general", NodeKind::Image, "topic:general"), ("custom", NodeKind::Media, "shareExt:topic:42")] {
        let slot = first(&p, p.find(id).unwrap());
        assert_eq!(p.session.instances()[slot].kind, kind as u8);
        assert_eq!(p.property(slot, PropKey::Image), Some(image.into()));
        badge(&p, id, None, &[]);
    }
}
