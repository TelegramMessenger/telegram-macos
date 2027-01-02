use super::*;
use language::{input, list, record};
use loom_compiler::language::Fields;
use loom_runtime::{
    controls::{Point, submenu},
    layout::box_model::Size,
    session::Event,
};

pub(super) fn descendants(view: &View, row: i64) -> Vec<usize> {
    let instances = view.session().instances();
    let at = view.page.named_instance(&format!("menu.{row}")).unwrap();
    (0..instances.len())
        .filter(|&i| std::iter::successors(instances[i].parent, |&p| instances[p as usize].parent).any(|p| p == at))
        .collect()
}

fn menu(items: Value) -> View {
    let source = include_str!("../../../../packages/InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom");
    let markdown = include_str!("../../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/markdown.loom");
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[("telegram:markdown", markdown)]).unwrap();
    View::open(&compiled.document, &[("items", items)], CHAT, &[], Default::default())
}

fn hover(view: &mut View, row: Option<usize>) {
    let items = view.value("items");
    let entries = items
        .as_list()
        .unwrap()
        .iter()
        .map(|item| submenu::Entry {
            selectable: item.field("separator") != &Value::Bool(true),
            enabled: item.field("enabled") != &Value::Bool(false),
            ..Default::default()
        })
        .collect::<Vec<_>>();
    let point = match row {
        Some(i) => {
            let at = view.page.named_instance(&format!("menu.{i}")).unwrap();
            let rect = view.page.inspected_frame(at).unwrap();
            Point {
                x: rect.x + rect.width / 2.,
                y: rect.y + rect.height / 2.,
            }
        }
        None => Point {
            x: -1.,
            y: view.size[1] / 2.,
        },
    };
    let hit = view.page.menu_rows(&entries, point, false).unwrap();
    assert_eq!(hit.hovered, row);
    view.change("hovered", hit.hovered.map_or(-1, |i| i as i64));
}

fn icon(view: &View, row: i64) -> usize {
    let media = descendants(view, row)
        .into_iter()
        .filter(|&i| view.session().instances()[i].kind == NodeKind::Media as u8)
        .collect::<Vec<_>>();
    assert_eq!(media.len(), 1);
    media[0]
}

fn image(view: &View, row: i64) -> String {
    view.property(icon(view, row), PropKey::Image).unwrap().text()
}

#[test]
fn block_alignment_and_icon_replay_after_refresh_and_end() {
    let copy = record([("title", "Copy".into()), ("lottie", "menu_copy".into())]);
    let separator = record([("separator", true.into())]);
    let title = |name: &str| record([("title", name.into())]);
    let mut view = menu(list([
        copy.clone(),
        title("Plain"),
        separator.clone(),
        title("No icons"),
        separator.clone(),
        title("Other"),
        record([
            ("title", "Off".into()),
            ("enabled", false.into()),
            ("lottie", "menu_delete".into()),
        ]),
    ]));
    for (row, disabled, color) in [(0, false, "text@0.85"), (6, true, "secondary@0.75")] {
        let at = icon(&view, row);
        assert_eq!(view.property(at, PropKey::Disabled), Some(disabled.into()));
        assert_eq!(view.property(at, PropKey::Foreground), Some(color.into()));
    }
    assert_eq!(image(&view, 0), "frames:menu.menu_copy:once:end=first:tint:rate=60:play=0");
    let text = |v: &View, row| {
        descendants(v, row)
            .into_iter()
            .find(|&i| v.session().instances()[i].kind == NodeKind::Text as u8)
            .unwrap()
    };
    let [a, b, c, d] = [0, 1, 3, 5].map(|row| view.page.inspected_frame(text(&view, row) as u32).unwrap().x);
    assert_eq!((b, d, a - c), (a, a, 24.));
    hover(&mut view, Some(6));
    assert_eq!(image(&view, 6), "frames:menu.menu_delete:once:end=first:tint:rate=60:play=0");
    hover(&mut view, Some(0));
    assert_eq!(view.value("hovered"), 0.into());
    let playing = "frames:menu.menu_copy:once:end=first:tint:rate=60:play=1";
    assert_eq!(image(&view, 0), playing);
    view.change("items", list([copy, separator, title("Alice Smith")]));
    assert_eq!(view.property(text(&view, 2), PropKey::Text), Some("Alice Smith".into()));
    hover(&mut view, None);
    assert_eq!(image(&view, 0), playing);
    hover(&mut view, Some(0));
    assert_eq!(image(&view, 0), playing);
    hover(&mut view, None);
    let instance = icon(&view, 0) as u32;
    let arguments = [input(&record([("event", "end".into()), ("frame", 11.into())]))];
    view.page
        .with_session(|session| {
            session.step(&[Event::ActivateWith {
                instance,
                property: PropKey::OnChange as u16,
                arguments: &arguments,
            }])
        })
        .unwrap();
    view.layout();
    hover(&mut view, Some(0));
    assert_eq!(image(&view, 0), "frames:menu.menu_copy:once:end=first:tint:rate=60:play=2");
}

#[test]
fn lite_mode_keeps_templates_and_destructive_tint() {
    let mut view = menu(list([
        record([("title", "Copy".into()), ("lottie", "menu_copy".into())]),
        record([
            ("title", "Delete".into()),
            ("lottie", "menu_delete".into()),
            ("destructive", true.into()),
        ]),
    ]));
    view.change(
        "menuIcons",
        record([("templates", list(["menu_copy"])), ("still", true.into())]),
    );
    hover(&mut view, Some(0));
    let row = descendants(&view, 0);
    assert!(
        row.iter()
            .all(|&i| view.session().instances()[i].kind != NodeKind::Media as u8)
    );
    assert_eq!(
        row.iter()
            .filter(|&&i| view.property(i, PropKey::Image) == Some("menu_copy".into()))
            .count(),
        1
    );
    hover(&mut view, Some(1));
    assert_eq!(image(&view, 1), "frames:menu.menu_delete:once:end=first:tint:rate=60:play=0");
    assert_eq!(view.property(icon(&view, 1), PropKey::Foreground), Some("red".into()));
}

#[test]
fn text_hover_switches_labels_in_one_row_with_one_icon() {
    let item = record([
        ("title", "Live Captions".into()),
        ("hoverText", "Enabled".into()),
        ("lottie", "menu_voice".into()),
    ]);
    let mut view = menu(list([item]));
    for hovered in [false, true, false] {
        hover(&mut view, hovered.then_some(0));
        let at = view.page.named_instance("menu.0").unwrap();
        assert_eq!(view.page.inspected_frame(at).unwrap().height, 28.);
        let kind = |i: usize| view.session().instances()[i].kind;
        let nodes = descendants(&view, 0)
            .into_iter()
            .filter(|&i| [NodeKind::Hstack as u8, NodeKind::Text as u8].contains(&kind(i)))
            .collect::<Vec<_>>();
        for (label, visible) in [("Live Captions", !hovered), ("Enabled", hovered)] {
            let pair = nodes
                .windows(2)
                .find(|p| {
                    kind(p[0]) == NodeKind::Hstack as u8
                        && kind(p[1]) == NodeKind::Text as u8
                        && view.property(p[1], PropKey::Text) == Some(label.into())
                })
                .unwrap();
            assert_eq!(
                view.property(pair[0], PropKey::Opacity).unwrap().as_double(),
                Some(if visible { 1. } else { 0. })
            );
        }
        assert!(image(&view, 0).starts_with("frames:menu.menu_voice:"));
    }
}

fn width(item: Value) -> f64 {
    let source = "state items = []\nstate selected = -1\nMenu(items: items, selected: selected)";
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[("items", list([item]))], CHAT, &[], Default::default());
    let proposal = Size {
        width: f64::INFINITY,
        height: f64::INFINITY,
    };
    let natural = view.page.measure_host(&mut view.letters, proposal).unwrap();
    let screen = Point {
        x: f64::INFINITY,
        y: 900.,
    };
    let (size, _) = submenu::size(
        Point {
            x: natural.width,
            y: natural.height,
        },
        100.,
        600.,
        screen,
        [],
    );
    size.x
}

#[test]
fn receipt_reserves_the_timestamp_and_hover_icon() {
    let timestamp = "today at 19:36 in this time zone";
    let name = ("title", "Reader".into());
    let reserve = ("reserve", record([("texts", list([timestamp])), ("weight", "medium".into())]));
    let plain = width(record([name.clone(), reserve.clone()]));
    let receipt = width(record([
        name,
        reserve,
        ("hoverText", timestamp.into()),
        ("hoverLottie", "menu_seen".into()),
    ]));
    assert!(receipt - plain >= 19., "{receipt} vs {plain}");
}

#[test]
fn read_row_keeps_its_width_while_stats_load() {
    let widths = [
        ("2 Reacted", false, 3, false),
        ("", false, 3, true),
        ("1/11 Reacted", true, 1, false),
        ("2 Seen", true, 2, false),
        ("A reader with a name far too long to fit in here", true, 1, false),
        ("Nobody Viewed", false, 0, false),
    ]
    .map(|(title, submenu, avatars, loading)| {
        let slot = if avatars > 0 { 17 * avatars + 1 } else { 0 };
        let accessory = record([
            ("avatars", list(vec![""; avatars])),
            ("color", "secondary@0.5".into()),
            ("gap", 4.into()),
        ]);
        let Value::Record(mut row) = record([
            ("title", title.into()),
            ("full", true.into()),
            ("lottie", "menu_reactions".into()),
            ("arrowSpace", true.into()),
            ("accessory", accessory),
            ("reserve", record([("width", (96 + 52 - slot as i64).into())])),
        ]) else {
            unreachable!()
        };
        if loading {
            row.set("loading", "secondary@0.5".into());
        }
        if submenu {
            row.set("items", list([record([("title", "Reader".into())])]));
        }
        width(Value::Record(row))
    });
    assert!(widths.iter().all(|w| (w - widths[0]).abs() <= 0.5), "{widths:?}");
}
