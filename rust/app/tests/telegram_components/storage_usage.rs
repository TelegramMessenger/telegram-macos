use super::*;
use language::{input, list, record};
use loom_runtime::environment::{Answer, Environment, Fact};
use loom_runtime::layout::page::plain_text;
use loom_runtime::session::Input;

fn storage(categories: &[(&str, i64)], exceptions: &[Value], cleared: bool) -> Page {
    let s = screen("SettingsUI", "storage.usage");
    let calls = bindings(&s, &["storageUsageScreen.state"]);
    let strings = [
        ("StorageUsage.KeepMedia.Exceptions_other", "%d exceptions"),
        ("StorageUsage.Controller.UsageText", "Telegram uses **%1$@** of the total storage available on this device."),
    ];
    let state = [("viewport", 800.into()), ("width", 600.into()), ("otherRevealed", true.into())];
    let separator = Fact {
        opcode: loom_compiler::Builtin::FormatUnits as u8,
        arguments: &[Input::Int(15), Input::Int(1)],
        answer: Answer::Format(&[Input::Text("."), Input::Text(",")]),
    };
    let env = Environment::new(&strings, &[separator]).unwrap().with_pure_host(&SingleLineText);
    let mut p = Page::open(&s.document, Trust::App, &state, &calls, env);
    let (slot, generation, _) = subscription(&p, "storageUsageScreen.state");
    let total = categories.iter().map(|c| c.1).sum::<i64>();
    let keep = ["privateChats", "groups", "channels", "stories"].map(|key| (key, i64::from(i32::MAX).into()));
    let data = record([
        ("ready", true.into()),
        ("headerAppearance", 1.into()),
        ("peer", "".into()),
        ("avatar", "".into()),
        ("title", "".into()),
        ("cleared", cleared.into()),
        ("hasStats", true.into()),
        ("total", total.into()),
        ("allTotal", total.into()),
        ("device", 2_000_000_000_000_000_i64.into()),
        ("categories", list(categories.iter().map(|&(id, bytes)| record([("id", id.into()), ("bytes", bytes.into())])))),
        ("limit", i64::from(i32::MAX).into()),
        ("keep", record(keep)),
        ("exceptions", list(exceptions.iter().cloned())),
        ("tabs", list(Vec::<Value>::new())),
        ("editing", false.into()),
        ("selecting", false.into()),
        ("selectedBytes", (-1).into()),
    ]);
    p.session.step(&[Event::Source { slot, generation, value: input(&data) }]).unwrap();
    p
}

fn row_text(p: &Page, id: &str) -> Vec<String> {
    let row = p.find(id).unwrap_or_else(|| panic!("no row {id}"));
    let nodes = p.session.instances();
    p.kinds(NodeKind::Text)
        .into_iter()
        .filter(|&i| std::iter::successors(Some(i), |&n| nodes[n].parent.map(|x| x as usize)).any(|n| n == row))
        .map(|i| {
            let props = nodes[i].properties.slice(p.session.properties()).unwrap();
            match props.iter().find(|v| v.key == PropKey::Spans as u16 && v.value != loom_runtime::model::Value::Null) {
                Some(spans) => plain_text(p.session.values(), spans.value).unwrap(),
                None => p.property(i, PropKey::Text).unwrap_or(Value::Null).text(),
            }
        })
        .collect()
}

#[test]
fn categories_keep_size_order_and_decimal_labels() {
    let p = storage(
        &[
            ("photos", 1_099_511_627_776),
            ("videos", 1_234_567_890_123_456),
            ("files", 1_073_741_824),
            ("music", 999_950),
            ("stickers", 9_950),
            ("avatars", 1023),
            ("misc", 999),
            ("stories", 1),
        ],
        &[],
        false,
    );
    let mut previous = None;
    for (id, label) in [
        ("videos", "1234.6 TB"),
        ("photos", "1.1 TB"),
        ("files", "1.1 GB"),
        ("music", "1.0 MB"),
        ("stickers", "9.9 KB"),
        ("other", "2.0 KB"),
        ("avatars", "1.0 KB"),
        ("misc", "999 B"),
        ("stories", "1 B"),
    ] {
        let row = format!("category.{id}");
        assert_eq!(row_text(&p, &row).last().unwrap(), label, "{id}");
        let index = p.find(&row).unwrap();
        assert!(previous.is_none_or(|n| n < index), "{id}");
        previous = Some(index);
    }
    assert_eq!(row_text(&p, "clear").last().unwrap(), "1235.7 TB");
}

#[test]
fn categories_at_unit_boundaries() {
    let p = storage(&[("photos", 1_048_575), ("videos", 1_048_576), ("files", 1024), ("music", 1)], &[], false);
    for (id, label) in [("photos", "1.0 MB"), ("videos", "1.0 MB"), ("files", "1.0 KB"), ("music", "1 B")] {
        assert_eq!(row_text(&p, &format!("category.{id}")).last().unwrap(), label, "{id}");
    }
}

#[test]
fn usage_progress_is_a_passive_rounded_linear_track() {
    let p = storage(&[("photos", 1_000_000_000_000_000)], &[], false);
    let track = p.find("usageProgress").unwrap();
    assert_eq!(p.session.instances()[track].kind, NodeKind::Slider as u8);
    let prop = |key| p.property(track, key).unwrap();
    assert_eq!(prop(PropKey::Value).as_double(), Some(0.5));
    assert_eq!(prop(PropKey::Width).as_double(), Some(260.));
    assert_eq!(prop(PropKey::Height).as_double(), Some(4.));
    assert_eq!(prop(PropKey::LineWidth).as_double(), Some(4.));
    assert_eq!(prop(PropKey::Linear), record([("round", true.into())]));
    assert_eq!(prop(PropKey::Tint), "accent@0.8".into());
    assert_eq!(prop(PropKey::Background), "accent@0.2".into());
    assert_eq!(prop(PropKey::Animation), record([("duration", 0.2.into()), ("curve", "linear".into())]));
    assert_eq!(prop(PropKey::HitThrough), true.into());
    assert_eq!(prop(PropKey::AccessibilityRole), "none".into());
}

#[test]
fn cleared_indicator_keeps_ring_and_check() {
    assert!(storage(&[], &[], false).find("cleared").is_none());
    let p = storage(&[], &[], true);
    let indicator = p.find("cleared").unwrap();
    let mut children = p.session.instances().iter().enumerate().filter(|(_, n)| n.parent == Some(indicator as u32));
    let ring = children.next().unwrap().0;
    let check = children.next_back().unwrap().0;
    assert_eq!(p.property(ring, PropKey::Width).unwrap().as_double(), Some(95.));
    assert_eq!(p.property(ring, PropKey::Height).unwrap().as_double(), Some(95.));
    assert_eq!(p.property(ring, PropKey::BorderWidth).unwrap().as_double(), Some(5.));
    assert_eq!(p.property(check, PropKey::Image), Some("theme:Icon_StorageCleared_Check:green".into()));
    assert_eq!(p.property(check, PropKey::Width).unwrap().as_double(), Some(100.));
}

#[test]
fn keep_media_counts_every_matching_exception() {
    let peer = |user: bool, group: bool, channel: bool| {
        record([("user", user.into()), ("group", group.into()), ("channel", channel.into())])
    };
    let user = peer(true, false, false);
    let group = peer(false, true, false);
    let channel = peer(false, false, true);
    let peers = [user.clone(), user.clone(), user, group.clone(), group, channel.clone(), peer(false, true, true)];
    for (exceptions, expected) in
        [(&[][..], [0, 0, 0, 0]), (&peers[..], [3, 3, 2, 0]), (std::slice::from_ref(&channel), [0, 0, 1, 0])]
    {
        let p = storage(&[("photos", 1_500_000)], exceptions, false);
        for (id, count) in ["privateChats", "groups", "channels", "stories"].into_iter().zip(expected) {
            let text = row_text(&p, &format!("keep.{id}")).join("|");
            if count == 0 {
                assert!(!text.contains("exceptions"), "{id}: {text}");
            } else {
                assert!(text.contains(&format!("{count} exceptions")), "{id}: {text}");
            }
        }
    }
}
