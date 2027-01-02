#![forbid(unsafe_code)]

#[path = "../../../packages/Loom/rust/bridge/tests/language/page.rs"]
#[allow(dead_code)]
mod language;
#[path = "../../../packages/Loom/rust/bridge/tests/layouts/view.rs"]
#[allow(dead_code)]
mod view;

use language::Page;
use loom_compiler::{NodeKind, PropKey, Value};
use loom_runtime::model::Trust;
use view::{CHAT, Opening, View};

fn telegram_prelude() -> String {
    include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom")
        .replace("{{barFadeColors}}", "[]")
        .replace("{{barFadeStops}}", "[]")
}

#[test]
fn editable_photo_keeps_the_camera_and_upload_over_the_avatar() {
    let settings = include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/settings.loom");
    let source = r#"state progress = nil
state upload = ""
state radius = -1
VStack(spacing: 0, alignment: .leading) {
    EditablePhoto(image: "peer:1", size: 90, radius: radius, progress: progress, upload: upload, label: "Photo")
}"#;
    let (compiled, _) = language::built(source, Some(settings), &[]).unwrap();
    for uploading in [false, true] {
        let state = if uploading {
            vec![("progress", 0.4.into()), ("upload", "picked:7".into()), ("radius", 30.into())]
        } else {
            vec![]
        };
        let mut view = View::open(
            &compiled.document,
            &state,
            Opening {
                size: [300., 300.],
                ..CHAT
            },
            &[],
            Default::default(),
        );
        let mut order = Vec::new();
        let mut avatar = None;
        let mut overlay = None;
        let mut ring = None;
        for at in 0..view.session().instances().len() {
            let kind = view.session().instances()[at].kind;
            if view.property(at, PropKey::Id) == Some("photo".into()) {
                overlay = Some(view.page.inspected_frame(at as u32).unwrap());
            }
            if kind == NodeKind::Image as u8 {
                let name = view.property(at, PropKey::Image).unwrap().text();
                let frame = view.page.inspected_frame(at as u32).unwrap();
                match name.as_str() {
                    "peer:1" => avatar = Some(frame),
                    "picked:7" => assert_eq!([frame.width, frame.height], [90., 90.]),
                    "icon.profileEditPhoto" => assert_eq!(
                        view.property(at, PropKey::Opacity),
                        Some(if uploading { 0 } else { 1 }.into())
                    ),
                    _ => panic!("unexpected image {name}"),
                }
                order.push(name);
            } else if kind == NodeKind::Rect as u8 {
                assert_eq!(view.property(at, PropKey::Background), Some("#00000099".into()));
                order.push("overlay".into());
            } else if kind == NodeKind::RadialProgress as u8 {
                ring = Some(view.page.inspected_frame(at as u32).unwrap());
                order.push("ring".into());
            }
        }
        let avatar = avatar.unwrap();
        assert_eq!([avatar.width, avatar.height], [90., 90.]);
        assert_eq!(overlay.unwrap(), avatar);
        assert_eq!(view.value_of("photo", PropKey::AccessibilityLabel), Some("Photo".into()));
        let radius = view.value_of("photo", PropKey::CornerRadius).unwrap().as_double();
        let opacity = view.value_of("photo", PropKey::PressOpacity).unwrap().as_double();
        if uploading {
            assert_eq!(order, ["peer:1", "picked:7", "overlay", "icon.profileEditPhoto", "ring"]);
            assert_eq!(radius, Some(30.));
            assert_eq!(opacity, Some(1.));
            let ring = ring.unwrap();
            assert_eq!(
                [ring.x - avatar.x, ring.y - avatar.y, ring.width, ring.height],
                [25., 25., 40., 40.]
            );
        } else {
            assert_eq!(order, ["peer:1", "overlay", "icon.profileEditPhoto"]);
            assert_eq!(radius, Some(45.));
            assert_eq!(opacity, Some(0.8));
            assert!(ring.is_none());
        }
    }
    for progress in [Value::Null, 0.5.into()] {
        let mut page = Page::open(
            &compiled.document,
            Trust::App,
            &[("progress", progress)],
            &[],
            Default::default(),
        );
        let first_tap = page.session.instances().iter().position(|instance| {
            instance.properties.slice(page.session.properties()).unwrap().iter()
                .any(|p| p.key == PropKey::OnTap as u16 && p.action.is_some())
        });
        assert_eq!(first_tap, page.find("photo"));
        page.tap("photo");
        assert_eq!(page.emitted(), [("open".into(), vec!["photo".into()])]);
    }
}

#[test]
fn menu_rows_show_a_sized_spinner_only_for_a_busy_accessory() {
    let prelude = telegram_prelude();
    let source = "state items = []\nMenu(items: items)";
    let (compiled, _) = language::built(source, Some(&prelude), &[]).unwrap();
    let busy = language::record([
        ("spinner", true.into()),
        ("color", "#808080ff".into()),
        ("width", 14.into()),
        ("height", 14.into()),
        ("gap", 0.into()),
    ]);
    let text = language::record([("text", "3".into()), ("color", "#ffffffff".into()), ("gap", 0.into())]);
    let plain = language::record([("title", "Copy".into()), ("full", true.into())]);
    for (accessory, spinning) in [(busy, true), (text, false)] {
        let row = language::record([
            ("title", "Chat".into()),
            ("full", true.into()),
            ("accessory", accessory),
            ("extra", 9.into()),
        ]);
        let items = if spinning { vec![row] } else { vec![row, plain.clone()] };
        let page = Page::open(
            &compiled.document,
            Trust::App,
            &[("items", language::list(items))],
            &[],
            Default::default(),
        );
        let spinners = page.kinds(NodeKind::Spinner);
        if spinning {
            assert_eq!(spinners.len(), 1);
            assert_eq!(page.property(spinners[0], PropKey::Width), Some(14.into()));
            assert_eq!(page.property(spinners[0], PropKey::Height), Some(14.into()));
        } else {
            assert!(spinners.is_empty());
            assert!(page.texts().iter().any(|text| text == "3"));
        }
    }
}

#[test]
fn clear_documents_reject_only_the_preludes_opaque_screen_wrappers() {
    let prelude = telegram_prelude();
    for wrapper in ["Screen", "FillScreen"] {
        let source = format!(
            r#"meta background = "clear"
{wrapper} {{
    ZStack {{ Rect().fillWidth().frame(height: 10) }}.fillWidth().fillHeight()
}}"#
        );
        let error = language::built(&source, Some(&prelude), &[]).err().unwrap();
        assert!(error.message.contains("meta background"), "{wrapper}: {error}");
    }
    for source in [
        r#"meta background = "clear"
ZStack(alignment: .top) { Rect().fillWidth().frame(height: 10) }.fillWidth().fillHeight()"#,
        "Screen { Rect().fillWidth().frame(height: 10) }",
        r#"meta background = "clear"
component Screen() { ZStack { content }.fillWidth().fillHeight() }
Screen { Rect().fillWidth().frame(height: 10) }"#,
    ] {
        language::built(source, Some(&prelude), &[]).unwrap();
    }
}

#[test]
fn input_row_affixes_follow_state_without_changing_the_binding() {
    let prelude = telegram_prelude();
    let prefix = r#"state slug = "mytheme"
state host = "t.me/addtheme/"
Screen { Card { InputRow(text: $slug, id: "slug", placeholder: "Link", prefix: host) } }"#;
    let (compiled, _) = language::built(prefix, Some(&prelude), &[]).unwrap();
    let mut page = Page::of(&compiled.document);
    let field = page.kinds(NodeKind::TextField)[0];
    assert_eq!(page.property(field, PropKey::Prefix), Some("t.me/addtheme/".into()));
    assert_eq!(page.property(field, PropKey::Binding), Some("mytheme".into()));
    page.set("host", "t.me/");
    assert_eq!(page.property(page.kinds(NodeKind::TextField)[0], PropKey::Prefix), Some("t.me/".into()));
    assert_eq!(page.value("slug"), "mytheme".into());

    let suffix = r#"state username = "my"
func ending(text) = text == "" ? "" : "bot"
Screen { Card { InputRow(text: $username, id: "username", prefix: "@", suffix: ending(username)) } }"#;
    let (compiled, _) = language::built(suffix, Some(&prelude), &[]).unwrap();
    let mut page = Page::of(&compiled.document);
    let field = page.kinds(NodeKind::TextField)[0];
    let identity = page.session.instances()[field].identity;
    assert_eq!(page.property(field, PropKey::Prefix), Some("@".into()));
    assert_eq!(page.property(field, PropKey::Suffix), Some("bot".into()));
    assert_eq!(page.property(field, PropKey::Binding), Some("my".into()));
    page.set("username", "");
    assert_eq!(page.session.instances()[field].identity, identity);
    assert_eq!(page.property(field, PropKey::Suffix), Some("".into()));
    assert_eq!(page.value("username"), "".into());
}

#[test]
fn input_row_empty_affixes_are_elided_and_field_modifiers_survive() {
    let prelude = telegram_prelude();
    let row = r#"InputRow(text: $name, id: "name", placeholder: "Name")"#;
    for (modifier, key) in [("prefix", PropKey::Prefix), ("suffix", PropKey::Suffix)] {
        let source = format!(
            r#"state name = ""
Screen {{ Card {{ {row}; TextField("x", text: $name).{modifier}("") }} }}"#
        );
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        assert!(compiled.document.nodes.iter().flat_map(|node| &node.props).all(|prop| prop.key != key));
    }
    let source = format!("state name = \"\"\nScreen {{ Card {{ {row} }} }}");
    let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
    let page = Page::of(&compiled.document);
    assert_eq!(page.property(page.kinds(NodeKind::TextField)[0], PropKey::Prefix), None);
    for (name, modifier) in [("bot", ""), ("news", r#".suffix("_bot")"#)] {
        let source = format!(
            r#"state name = "{name}"
VStack {{ TextField("x", text: $name).prefix("@"){modifier} }}"#
        );
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let page = Page::of(&compiled.document);
        let field = page.kinds(NodeKind::TextField)[0];
        assert_eq!(page.property(field, PropKey::Prefix), Some("@".into()));
        if name == "news" {
            assert_eq!(page.property(field, PropKey::Suffix), Some("_bot".into()));
        }
    }
}

#[test]
fn load_more_tracks_distance_tokens_and_realized_rows() {
    let opening = Opening { size: [400., 400.], ..CHAT };
    let list = |container: &str, sticky: &str, rows: i32, threshold: i32| {
        let source = format!(
            r#"state rows = {rows}
state hasMore = true
state loading = false
state calls = 0
state lastId = ""
on loadMore(id) {{
    calls = calls + 1
    lastId = id
}}
ScrollView {{
    {container}(spacing: 0) {{
        for i in range(0, rows) key i {{ Rect().frame(height: 40).fillWidth(){sticky} }}
    }}.loadMore(id: "items", threshold: {threshold}, hasMore: hasMore, loading: loading, token: rows)
}}.id("scroll")"#
        );
        View::new(&source, &[], opening)
    };
    let update = |view: &mut View, calls: i64| {
        let frame = view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        if frame.layout.asks_for_more() {
            view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        }
        assert_eq!(view.value("calls"), calls.into());
    };
    let scroll = |view: &mut View, remaining: f64, calls| {
        view.scroll_to(view.furthest(view.named("scroll")) - remaining);
        update(view, calls);
    };
    for (container, sticky) in [("List", ""), ("VStack", ""), ("List", ".sticky(i % 10 == 0)")] {
        let mut view = list(container, sticky, 50, 300);
        update(&mut view, 0);
        scroll(&mut view, 600., 0);
        scroll(&mut view, 250., 1);
        assert_eq!(view.value("lastId"), "items".into());
        scroll(&mut view, 100., 1);
        scroll(&mut view, 0., 1);
        view.set("rows", 100);
        update(&mut view, 1);
        scroll(&mut view, 100., 2);
        view.set("hasMore", false);
        view.set("rows", 150);
        update(&mut view, 2);
        scroll(&mut view, 0., 2);
    }

    let mut view = list("List", "", 50, 300);
    update(&mut view, 0);
    assert!(!view.session().instances().iter().any(|row| row.row_index == Some(40)));
    scroll(&mut view, 360., 0);
    let row = view.session().instances().iter().find(|row| row.row_index == Some(40)).unwrap();
    assert_eq!(row.row_key, Some(loom_runtime::model::Value::Int(40)));
    update(&mut view, 0);
    scroll(&mut view, 0., 1);

    let mut short = list("List", "", 2, 300);
    update(&mut short, 1);
    update(&mut short, 1);

    let mut pending = list("List", "", 50, 300);
    update(&mut pending, 0);
    scroll(&mut pending, 0., 1);
    pending.set("loading", true);
    update(&mut pending, 1);
    pending.set("loading", false);
    update(&mut pending, 2);

    let mut gate = list("List", "", 50, 100);
    update(&mut gate, 0);
    scroll(&mut gate, 101., 0);
    scroll(&mut gate, 100., 1);
    scroll(&mut gate, 0., 1);
    gate.set("rows", 51);
    update(&mut gate, 2);
    gate.set("hasMore", false);
    gate.set("rows", 52);
    update(&mut gate, 2);
}

#[test]
fn load_more_follows_conditional_scrolls_and_property_updates() {
    let source = r#"state shown = false
state loading = true
state calls = 0
on loadMore(id) { calls = calls + 1 }
VStack {
    if shown {
        ScrollView { Text("short").loadMore(id: "page", hasMore: true, loading: loading, token: 0).id("target") }.id("first")
    }
    ScrollView { Text("other") }.id("second")
}"#;
    let mut view = View::new(source, &[], Opening { size: [400., 400.], ..CHAT });
    let first = |view: &View| view.first(loom_runtime::layout::tree::Kind::Scroll);
    assert_eq!(first(&view), view.named("second"));
    for (slot, value, id, calls) in [("shown", true, "first", 0), ("loading", false, "first", 1), ("shown", false, "second", 1)] {
        view.set(slot, value);
        let frame = view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        if frame.layout.asks_for_more() {
            view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        }
        assert_eq!(first(&view), view.named(id));
        assert_eq!(view.value("calls"), calls.into());
    }
}

#[test]
fn modal_header_buttons_and_mask_follow_page_dimensions() {
    let prelude = telegram_prelude();
    let source = r#"state active = false
ModalPage(height: 276, title: "Title", subtitle: "Sub", accept: "OK", fadeHeader: active) { Text("Body") }.frame(width: 360, height: 276)"#;
    let (compiled, _) = language::built(source, Some(&prelude), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [360., 276.], ..CHAT }, &[], Default::default());
    let mut frame = |text: &str| {
        let at = (0..view.session().instances().len())
            .rfind(|&at| {
                view.session().instances()[at].kind == NodeKind::Text as u8 && view.property(at, PropKey::Text) == Some(text.into())
            })
            .unwrap();
        view.page.inspected_frame(at as u32).unwrap()
    };
    let title = frame("Title");
    assert!((title.y + title.height - 27.).abs() <= 0.01);
    assert!((frame("Sub").y - 29.).abs() <= 0.01);
    let ok = frame("OK");
    assert!(ok.y >= 216. && ok.y + ok.height <= 256.);
    for active in [false, true] {
        if active {
            view.change("active", true);
        }
        let stops = (0..view.session().instances().len())
            .rev()
            .find_map(|at| view.property(at, PropKey::Gradient)?.as_record()?.get("stops").cloned())
            .unwrap();
        let stops: Vec<_> = stops.as_list().unwrap().iter().map(|v| v.as_double().unwrap()).collect();
        assert_eq!(stops.len(), 4);
        if active {
            assert!((stops[1] - 56. / 276.).abs() <= 1e-6);
        } else {
            assert!(stops[1].abs() <= 1e-9);
            assert!((stops[2] - (1. - 60. / 276.)).abs() <= 1e-6);
        }
    }
}

#[test]
fn modal_button_layouts_preserve_insets_and_disabled_opacity() {
    let prelude = telegram_prelude();
    for (layout, height, args) in [
        ("glass", 60., r#"accept: "Save", cancel: "Cancel", layout: "glass", glass: false"#),
        ("plain", 60., r#"accept: "Save", cancel: "Cancel", layout: "plain""#),
        ("disabled", 100., r#"accept: "Go", enabled: false, footer: "Terms", glass: false, height: 100"#),
    ] {
        let source = format!("ModalButtons({args}).frame(width: 360)");
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let mut view = View::open(&compiled.document, &[], Opening { size: [360., height], ..CHAT }, &[], Default::default());
        let mut texts = std::collections::HashMap::new();
        for at in 0..view.session().instances().len() {
            if view.session().instances()[at].kind == NodeKind::Text as u8 {
                let title = view.property(at, PropKey::Text).unwrap().text();
                texts.insert(title, (view.page.inspected_frame(at as u32).unwrap(), view.property(at, PropKey::Opacity)));
            }
        }
        if layout == "disabled" {
            assert_eq!(texts["Go"].1.as_ref().unwrap().as_double(), Some(0.5));
            let terms = texts["Terms"].0;
            assert!((terms.y + terms.height - 85.).abs() <= 0.5);
        } else {
            let cancel = texts["Cancel"].0;
            let save = texts["Save"].0;
            if layout == "glass" {
                assert!(cancel.x + cancel.width < 175.);
                assert!(save.x > 185.);
            } else {
                assert!((360. - save.x - save.width - 30.).abs() <= 1.);
                assert!((save.x - cancel.x - cancel.width - 30.).abs() <= 1.);
            }
        }
    }
}

#[test]
fn modal_sheet_and_destructive_actions_use_their_own_ink() {
    let prelude = telegram_prelude();
    let check = |source: String, title: &str, ink: &str| {
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let page = Page::of(&compiled.document);
        let at = page.kinds(NodeKind::Text).into_iter().rfind(|&at| page.property(at, PropKey::Text) == Some(title.into())).unwrap();
        assert_eq!(page.property(at, PropKey::Foreground), Some(ink.into()), "{source}");
    };
    for enabled in [true, false] {
        for (variant, ink) in [("sheetPrimary", "accentText"), ("sheet", "white")] {
            check(format!(r#"VStack {{ ActionButton(title: "Share", enabled: {enabled}, variant: .{variant}) }}"#), "Share", ink);
        }
    }
    for (destructive, ink) in [(true, "redText"), (false, "accent")] {
        for cancel in ["", "Cancel"] {
            check(
                format!(
                    r#"ModalButtons(accept: "Delete", cancel: "{cancel}", layout: "plain", destructive: {destructive}).frame(width: 360)"#
                ),
                "Delete",
                ink,
            );
        }
        let footer = format!(
            r#"["accept": "Delete", "subtitle": "", "label": "Delete", "busyLabel": "", "enabled": true, "hidden": false, "loading": false, "image": "", "cancel": "", "layout": "plain", "height": 60, "destructive": {destructive}]"#
        );
        check(format!("ModalChromeFooter(f: {footer}, width: 360).frame(width: 360)"), "Delete", ink);
    }
}

#[test]
fn modal_edges_replace_the_mask_and_title_follows_header_visibility() {
    let prelude = telegram_prelude();
    let page = |args: &str| {
        let source = format!(
            r#"state active = false
ModalPage(height: 276, title: "Title", {args}) {{ VStack(spacing: 0) {{ Rect().frame(height: 276).fillWidth().onTap {{ emit("content") }}.id("content") }} }}.frame(width: 360, height: 276)"#
        );
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        Page::of(&compiled.document)
    };
    let edges = page(r#"accept: "OK", glass: false, fade: false"#);
    let mut gradients = 0;
    for at in 0..edges.session.instances().len() {
        assert!(matches!(edges.property(at, PropKey::Mask), None | Some(Value::Null)));
        if matches!(edges.property(at, PropKey::Gradient), Some(Value::Record(_))) {
            gradients += 1;
        }
    }
    assert_eq!(gradients, 2);
    let mut header = page("fadeHeader: active, hideTitle: !active");
    for active in [false, true] {
        if active {
            header.set("active", true);
        }
        let at = header.kinds(NodeKind::Text).into_iter().rfind(|&at| header.property(at, PropKey::Text) == Some("Title".into())).unwrap();
        assert_eq!(header.property(at, PropKey::Opacity).unwrap().as_double(), Some(if active { 1. } else { 0. }));
    }
}

#[test]
fn rich_field_counter_counts_utf16_and_obeys_visibility_limits() {
    let prelude = telegram_prelude();
    let row = |limit: i32, counter: bool| {
        let source = format!(
            r#"state text = ""
VStack {{ RichInputRow(text: $text, id: "note", limit: {limit}, counter: {counter}, emoji: false) }}"#
        );
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        Page::of(&compiled.document)
    };
    let shown = |page: &mut Page, text: &str| {
        page.set("text", "");
        page.set("text", text);
        page.find("note.counter").map(|at| {
            let left = page.property(at, PropKey::Text).unwrap();
            let ink = page.property(at, PropKey::Foreground).unwrap();
            (left, ink)
        })
    };
    let mut page = row(13, true);
    for text in ["abcdefgh", "abcdefghijklm", "abcde\nf", "abcde\nfghijkl"] {
        assert_eq!(shown(&mut page, text), None, "{text}");
    }
    for (text, left, ink) in [
        ("abcde\nfg", "5", "secondary"),
        ("abcde\nfghijklm", "-1", "red"),
        ("abcdefghijklmnop", "-3", "red"),
        ("abcdefe\u{301}\n🙂", "2", "secondary"),
        ("abcdef\u{e9}\n🙂", "3", "secondary"),
        ("👨‍👩‍👧‍👦🙂é\n", "-2", "red"),
    ] {
        assert_eq!(shown(&mut page, text), Some((left.into(), ink.into())), "{text}");
    }
    assert_eq!(shown(&mut row(120, true), &"word ".repeat(20)), Some(("20".into(), "secondary".into())));
    for mut hidden in [row(5, true), row(0, true), row(13, false)] {
        assert_eq!(shown(&mut hidden, "abcdefghijklmnop"), None);
    }
}

#[test]
fn rich_field_counter_keeps_the_input_width_and_passes_clicks_through() {
    use loom_runtime::controls::Point;

    let prelude = telegram_prelude();
    for (emoji, over, wrapped) in [(false, 4., 4.), (true, 0., 28.)] {
        let source = format!(
            r#"state text = ""
VStack {{ RichInputRow(text: $text, id: "note", limit: 13, counter: true, emoji: {emoji}) }}"#
        );
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let mut view = View::open(&compiled.document, &[], Opening { size: [400., 300.], ..CHAT }, &[], Default::default());
        let field = view.session().instances().iter().position(|i| i.kind == NodeKind::TextField as u8).unwrap();
        let identity = view.session().instances()[field].identity;
        let empty = view.page.inspected_frame(field as u32).unwrap();
        for (text, inset) in [("abcdefghijklmnop", over), ("abcde\nfghijklm", wrapped)] {
            view.change("text", "");
            view.change("text", text);
            assert_eq!(view.session().instances()[field].identity, identity);
            let input = view.page.inspected_frame(field as u32).unwrap();
            let at =
                (0..view.session().instances().len()).find(|&at| view.property(at, PropKey::Id) == Some("note.counter".into())).unwrap();
            let label = view.page.inspected_frame(at as u32).unwrap();
            assert!((label.x + label.width - input.x - input.width - inset).abs() <= 0.5, "{label:?} {input:?} {inset}");
            assert!((label.y + label.height - input.y - input.height).abs() <= 0.5);
            assert_eq!(view.property(at, PropKey::AccessibilityRole), Some("none".into()));
            if inset == 28. {
                let point = Point { x: label.x + label.width / 2., y: label.y + label.height / 2. };
                assert!(!view.page.takes_click(point, false).unwrap());
                assert!(view.page.control_hit(point).unwrap().is_none());
            }
            assert_eq!(input.width, empty.width);
        }
    }
}

#[test]
fn rich_field_emoji_button_does_not_add_height_to_short_content() {
    let source = r#"VStack(spacing: 0) {
    CountedRichField(value: "abc", id: "note", limit: 10, emoji: true) { Rect().frame(height: 16).fillWidth() }
    Rect().frame(height: 16).id("next")
}"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [400., 300.], ..CHAT }, &[], Default::default());
    view.layout();
    let mut y = |id: &str| {
        let at = (0..view.session().instances().len()).find(|&at| view.property(at, PropKey::Id) == Some(id.into())).unwrap();
        view.page.inspected_frame(at as u32).unwrap().y
    };
    assert!((y("next") - y("note.emoji") - 19.).abs() <= 0.5);
}

#[test]
fn pointer_modifiers_survive_binary_decoding() {
    use PropKey::*;

    let cases: &[(&str, &[PropKey])] = &[
        (
            r#"Button { Image("a").hoverImage("b").pressImage("c").hoverTint(.accent).pressTint(.red) }.cursor("pointingHand")"#,
            &[HoverImage, PressImage, HoverTint, PressTint, Cursor],
        ),
        (
            r#"Button { Text("A") }.hoverColor(.track).pressOpacity(1).onLongPress { emit("long") }"#,
            &[HoverColor, PressOpacity, OnLongPress],
        ),
        (
            r#"Rect().dropKinds("text").onDropHover { emit("h", hovering, kinds, files, text) }.onDrop { emit("d", kinds, files, text, pasteboard) }"#,
            &[DropKinds, OnDropHover, OnDrop],
        ),
        (r#"Rect().onHover { emit("h", hovering) }"#, &[OnHover]),
    ];
    for &(source, keys) in cases {
        let page = Page::trusted(source);
        let properties = &page.session.document().tree.properties;
        for &key in keys {
            assert!(properties.iter().any(|p| p.key == key as u16), "{source}: {key:?}");
        }
    }
}

#[test]
fn row_controls_keep_switch_defaults_and_accessibility_roles() {
    let prelude = telegram_prelude();
    let page = |source| {
        let (compiled, _) = language::built(source, Some(&prelude), &[]).unwrap();
        Page::of(&compiled.document)
    };
    let plain = page("VStack { Toggle(value: false) }");
    let toggle = plain.kinds(NodeKind::Toggle)[0];
    assert_eq!(plain.property(toggle, PropKey::OffTint), None);
    assert_eq!(plain.property(toggle, PropKey::DisabledTint), None);

    let switches = page(
        r#"state on = false
VStack {
    Toggle(value: on).id("plain")
    Toggle(value: on).controlled().id("held")
    Toggle(value: on).controlled(false).id("off")
    RowSwitch(on: on, controlled: true).id("row")
    RowSwitch(on: on).id("rowPlain")
    SwitchRow(title: "t", on: on, id: "sr", controlled: true)
}"#,
    );
    let toggles = switches.kinds(NodeKind::Toggle);
    assert_eq!(toggles.len(), 6);
    for (at, held) in toggles.into_iter().zip([false, true, false, true, false, true]) {
        assert_eq!(switches.property(at, PropKey::Controlled).unwrap_or(false.into()), held.into());
    }

    let choices = page("VStack { Radio(selected: true); Checkbox(selected: false) }");
    let roles: Vec<_> = choices
        .session
        .instances()
        .iter()
        .enumerate()
        .filter(|(_, instance)| instance.parent == Some(0))
        .map(|(at, _)| choices.property(at, PropKey::AccessibilityRole).unwrap().text())
        .collect();
    assert_eq!(roles, ["radioButton", "checkBox"]);
}

#[test]
fn row_controls_selector_arrow_respects_opt_out() {
    let prelude = telegram_prelude();
    for (args, expected) in [("", true), (", arrow: false", false)] {
        let source = format!(r#"Screen {{ Card {{ SelectorRow(title: "T", value: "V", id: "a"{args}) }} }}"#);
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let page = Page::of(&compiled.document);
        let arrow = page.kinds(NodeKind::Image).into_iter().any(|at| page.property(at, PropKey::Image) == Some("next".into()));
        assert_eq!(arrow, expected);
    }
}

#[test]
fn row_controls_segments_stack_below_434_points() {
    let source = r#"state sel = 1
VStack(spacing: 0) { SegmentRow(title: "Bot chats", subtitle: "Opening private chats with bots", titles: ["Allow", "Ask", "Never"], selected: sel, id: "bots") }"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    for (width, choice) in [(640., 0), (420., 1), (434., 0), (433., 1)] {
        let mut view = View::open(&compiled.document, &[], Opening { size: [width, 300.], ..CHAT }, &[], Default::default());
        view.layout();
        let row = view.named("bots");
        assert_eq!(view.tree().chosen(row), view.tree().children(row)[choice], "width {width}");
    }
}

#[test]
fn row_controls_plain_date_picker_keeps_its_title_on_one_line() {
    let source = r#"VStack(spacing: 0, alignment: .leading) { DatePicker(title: "Wednesday, September 30, 2026", width: 120, glass: false).id("day") Spacer() }"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let view = View::open(&compiled.document, &[], Opening { size: [300., 100.], ..CHAT }, &[], Default::default());
    assert!(matches!(view.value_of("day", PropKey::Backdrop), None | Some(Value::Null)));
    let day = view.named("day");
    assert_eq!(view.frame(day)[2..], [120., 30.]);
    let instances = view.session().instances();
    let text = (0..instances.len())
        .find(|&at| {
            instances[at].kind == NodeKind::Text as u8
                && std::iter::successors(instances[at].parent, |&i| instances[i as usize].parent).any(|i| view.element(i as usize) == day)
        })
        .unwrap();
    assert!(view.frame(view.element(text))[2] <= 112.);
    assert_eq!(view.property(text, PropKey::LineLimit), Some(1.into()));
}

#[test]
fn page_layout_settings_column_and_plain_screen_keep_distinct_widths() {
    use loom_runtime::layout::tree::Kind;
    let prelude = telegram_prelude();
    let column = r#"ScrollView {
    VStack(spacing: 0, alignment: .leading) {
        Rect().fillWidth().frame(height: 24).id("above")
        SettingsColumn {
            Card { LinkRow(title: "Setting", id: "inside") }
        }
        Rect().fillWidth().frame(height: 24).id("below")
    }.fillWidth()
}.background(.background).fillHeight()"#;
    let (compiled, _) = language::built(column, Some(&prelude), &[]).unwrap();
    let view = View::open(&compiled.document, &[], Opening { size: [936., 300.], ..CHAT }, &[], Default::default());
    let frames = view.visible(view.first(Kind::Scroll));
    assert_eq!(frames["above"], [0., 0., 936., 24.]);
    assert_eq!(frames["inside"], [168., 24., 600., 40.]);
    assert_eq!(frames["below"], [0., 65., 936., 24.]);

    let plain = r#"state taps = 0
Screen {
    Header(text: "Settings heading").id("heading")
    Card {
        LinkRow(title: "Power Saving Mode", id: "power", value: "Disabled").onTap { taps += 1 }
    }
    Footer(text: "An explanation for this section.").id("footer")
    for row in range(20) {
        Card { LinkRow(title: "Setting \(row)", id: "setting_\(row)") }
    }
}"#;
    let (compiled, _) = language::built(plain, Some(&prelude), &[]).unwrap();
    let view = View::open(&compiled.document, &[], Opening { size: [937., 300.], ..CHAT }, &[], Default::default());
    let scroll = view.first(Kind::Scroll);
    let frames = view.visible(scroll);
    assert_eq!(frames["power"][0], 20.);
    assert_eq!(frames["power"][2], 897.);
    assert_eq!(frames["heading"][0], 0.);
    assert_eq!(frames["footer"][0], 0.);
    assert_eq!(view.frame(scroll), [0., 0., 937., 300.]);
}

#[test]
fn page_layout_scrolling_content_fills_only_the_remaining_height() {
    use loom_runtime::layout::tree::Kind;
    let source = r#"ScrollView { VStack { Text("a") }; VStack { Text("b") }.fillHeight(); VStack { Text("c") } }"#;
    let view = View::new(source, &[], Opening { size: [200., 300.], ..CHAT });
    let scroll = view.first(Kind::Scroll);
    let children = view.children(scroll);
    assert_eq!(children.len(), 3);
    let [first, fill, last] = [0, 1, 2].map(|i| view.tree().n(children[i]).frame);
    assert_eq!(fill.y, first.y + first.height);
    assert_eq!(fill.height, 300. - first.height);
    assert_eq!(last.y, 300.);
    assert_eq!(view.tree().scroll(scroll).unwrap().content.height, 300. + last.height);
}

#[test]
fn page_layout_empty_state_preserves_search_when_rows_arrive() {
    use loom_runtime::layout::tree::Kind;
    let source = r#"state empty = true
FillScreen {
    SectionGap()
    Card { Row(id: "search") { RowTitle(text: "Search") } }
    if empty { EmptyState(text: "Nothing found", header: "No results") } else { Card { for i in range(40) { Row(id: i) { RowTitle(text: "Row \(i)") } } } }
}"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [400., 600.], ..CHAT }, &[], Default::default());
    let text = |view: &View, title: &str| {
        (0..view.session().instances().len())
            .find(|&at| {
                view.session().instances()[at].kind == NodeKind::Text as u8 && view.property(at, PropKey::Text) == Some(title.into())
            })
            .unwrap()
    };
    let filling = |view: &View| {
        let scroll = view.first(Kind::Scroll);
        (0..view.session().instances().len())
            .map(|at| view.element(at))
            .find(|&e| e != scroll && view.tree().style(e).max_height == f64::INFINITY)
    };
    let scroll = view.first(Kind::Scroll);
    let fill = view.children(scroll).into_iter().find(|&e| view.tree().style(e).max_height == f64::INFINITY).unwrap();
    assert_eq!(filling(&view), Some(fill));
    let frame = view.tree().n(fill).frame;
    assert_eq!(frame.y, 61.);
    assert_eq!(frame.y + frame.height, 600.);
    assert_eq!(view.tree().scroll(scroll).unwrap().content.height, 620.);
    let search = view.session().instances()[text(&view, "Search")].node;
    let body = view.element(text(&view, "Nothing found"));
    let header = view.element(text(&view, "No results"));
    assert!(view.children(fill).contains(&body));
    assert!(
        std::iter::successors(Some(header), |&e| Some(view.tree().n(e).parent).filter(|&parent| parent != loom_runtime::layout::tree::NIL))
            .any(|e| e == fill)
    );
    let layout = view.page.snapshot().unwrap().layout;
    let [body, header] = [body, header].map(|e| layout.instance(e).unwrap());
    let body = view.page.inspected_frame(body).unwrap();
    let header = view.page.inspected_frame(header).unwrap();
    assert_eq!(body.y - frame.y, ((frame.height - body.height) / 2.).floor());
    assert_eq!(header.y + header.height, body.y);

    view.change("empty", false);
    assert_eq!(view.session().instances()[text(&view, "Search")].node, search);
    assert!(view.tree().scroll(view.first(Kind::Scroll)).unwrap().content.height > 1000.);
    assert_eq!(filling(&view), None);
}

#[test]
fn page_layout_stack_rounding_and_overlay_bounds() {
    use loom_runtime::layout::tree::Kind;
    let source = r#"VStack(alignment: .leading, spacing: 0) {
    ZStack { Rect().frame(width: 101, height: 31).id("r") }.pixelCenter("round").frame(width: 240, height: 160)
    ZStack { Rect().frame(width: 101, height: 31).id("f") }.pixelCenter().frame(width: 240, height: 160)
}"#;
    let view = View::new(source, &[], Opening { size: [400., 300.], ..CHAT });
    assert_eq!(view.frame(view.named("r"))[..2], [70., 65.]);
    assert_eq!(view.frame(view.named("f"))[..2], [69., 64.]);

    let overlay = r#"VStack(alignment: .leading) { ZStack(alignment: .topLeading) { VStack(spacing: 0) { Text("English") }.padding(leading: 20, top: 12, bottom: 12, trailing: 20) Overlay(highlight: "surface").onTap { emit("tap") } } }"#;
    let (compiled, _) = language::built(overlay, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [240., 120.], ..CHAT }, &[], Default::default());
    let button = view.first(Kind::Button);
    let stack = view.tree().n(button).parent;
    let layout = &view.page.snapshot().unwrap().layout;
    let [button, stack] = [button, stack].map(|e| layout.instance(e).unwrap());
    let stack = view.page.inspected_frame(stack).unwrap();
    assert!(stack.height > 24.);
    assert_eq!(view.page.inspected_frame(button).unwrap(), stack);
}

#[test]
fn page_layout_precise_slider_rows_reserve_header_and_edit_space() {
    let prelude = telegram_prelude();
    for (args, height) in
        [("", 40.), (r#", markers: ["1", "9"]"#, 60.), (r#", showValue: "5""#, 60.), (r#", showValue: "5", editable: true"#, 68.)]
    {
        let source = format!(r#"Screen {{ Card {{ PreciseSliderRow(value: 0.5, id: "p"{args}) }} }}"#);
        let (compiled, _) = language::built(&source, Some(&prelude), &[]).unwrap();
        let mut view = View::open(&compiled.document, &[], Opening { size: [401., 300.], ..CHAT }, &[], Default::default());
        let instances = view.session().instances();
        let slider = instances.iter().position(|i| i.kind == NodeKind::Slider as u8).unwrap();
        let row = std::iter::successors(instances[slider].parent, |&i| instances[i as usize].parent)
            .find(|&i| instances[i as usize].kind == NodeKind::Zstack as u8)
            .unwrap();
        let frame = view.page.inspected_frame(row).unwrap();
        let slider = view.page.inspected_frame(slider as u32).unwrap();
        assert_eq!(frame.height, height, "{args}");
        assert_eq!(slider.y + slider.height - frame.y, height - 10., "{args}");
    }
}

#[test]
fn page_layout_selector_hit_matches_inset_scroll_frame() {
    use loom_runtime::controls::Point;
    let source =
        r#"Screen { SectionGap(); Card { LinkRow(title: "A", id: "a"); RowSeparator(); SelectorRow(title: "B", value: "V", id: "b") } }"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [400., 300.], ..CHAT }, &[], Default::default());
    view.page.set_host_insets(Some([50., 10.])).unwrap();
    view.layout();
    let row = (0..view.session().instances().len()).find(|&at| view.property(at, PropKey::TapOnPress) == Some(true.into())).unwrap() as u32;
    let frame = view.page.inspected_frame(row).unwrap();
    assert_eq!([frame.x, frame.y, frame.height], [20., 111., 40.]);
    let point = Point { x: frame.x + frame.width / 2., y: frame.y + frame.height / 2. };
    assert!(view.page.hits_at(point).unwrap().iter().any(|hit| hit.instance == row));
}

#[test]
fn component_properties_audio_is_opt_in_and_haptics_stays_silent() {
    let quiet = |doc: &loom_compiler::Document| {
        assert!(doc.functions.iter().all(|name| !name.starts_with("audio.")));
        for node in &doc.nodes {
            assert!(node.prop(PropKey::Sound).is_none());
            assert!(node.prop(PropKey::Audio).is_none());
        }
    };
    quiet(&language::compile(r#"Text("hi")"#));
    for (source, key) in [(r#"Text("hi").sound("builtin:blip")"#, PropKey::Sound), ("VStack {}.audio(volume: 0.5)", PropKey::Audio)] {
        let doc = language::compile(source);
        assert!(doc.nodes.iter().any(|node| node.prop(key).is_some()));
    }
    let action = language::compile("import audio\non key(code) { audio.play(\"builtin:coin\") }\nText(\"x\")");
    assert!(action.functions.iter().any(|name| &**name == "audio.play"));

    let haptics = include_str!("../../../packages/LoomTelegram/Tests/Fixtures/haptics.loom");
    let (compiled, _) = language::built(haptics, Some(&telegram_prelude()), &[]).unwrap();
    for function in ["haptic.tap", "haptic.pattern"] {
        assert!(compiled.document.functions.iter().any(|name| &**name == function));
    }
    quiet(&compiled.document);
}

#[test]
fn component_properties_glass_has_material_radius_and_tint() {
    let source = r#"VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 20, tintAlpha: 0.4).id("g") }"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let view = View::open(&compiled.document, &[], Opening { size: [300., 200.], ..CHAT }, &[], Default::default());
    let value = view.value_of("g", PropKey::Backdrop).unwrap();
    let backdrop = value.as_record().unwrap();
    assert_eq!(backdrop.get("material").unwrap().text(), "glass");
    assert_eq!(backdrop.get("radius").unwrap().as_double(), Some(20.));
    assert!((backdrop.get("tintAlpha").unwrap().as_double().unwrap() - 0.4).abs() <= 0.0001);
}

#[test]
fn menu_layout_aligns_iconless_titles_with_image_titles() {
    let source = r#"state items = [
    ["title": "With Image", "image": "icon.menuSelected"],
    ["title": "Plain Item"]
]
Menu(items: items)"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(&compiled.document, &[], Opening { size: [240., 100.], ..CHAT }, &[], Default::default());
    let [image, plain] = ["With Image", "Plain Item"].map(|title| {
        let at = (0..view.session().instances().len())
            .find(|&at| {
                view.session().instances()[at].kind == NodeKind::Text as u8 && view.property(at, PropKey::Text) == Some(title.into())
            })
            .unwrap();
        view.page.inspected_frame(at as u32).unwrap().x
    });
    assert!((image - plain).abs() <= 0.5);
}

#[test]
fn menu_layout_keeps_the_name_mark_centered_two_points_after_the_title() {
    use language::{list, record};
    let source = include_str!("../../../packages/InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom");
    let markdown = include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/markdown.loom");
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[("telegram:markdown", markdown)]).unwrap();
    let mark = record([("source", "peerStatus:42".into()), ("width", 36.0.into()), ("height", 16.0.into()), ("label", "Scam".into())]);
    let item = record([("title", "Maya".into()), ("nameMark", mark)]);
    let mut view =
        View::open(&compiled.document, &[("items", list([item]))], Opening { size: [200., 52.], ..CHAT }, &[], Default::default());
    view.layout();
    view.layout();
    let instances = view.session().instances();
    let row = (0..instances.len()).find(|&at| view.property(at, PropKey::Id) == Some("menu.0".into())).unwrap();
    let children = (0..instances.len())
        .filter(|&at| std::iter::successors(instances[at].parent, |&i| instances[i as usize].parent).any(|i| i as usize == row));
    let title = children.clone().rfind(|&at| instances[at].kind == NodeKind::Text as u8).unwrap();
    let mark = children.rev().find(|&at| view.property(at, PropKey::Image) == Some("peerStatus:42".into())).unwrap();
    let [title, mark, row] = [title, mark, row].map(|at| view.page.inspected_frame(at as u32).unwrap());
    assert!((mark.x - title.x - title.width - 2.).abs() <= 0.5);
    assert_eq!([mark.width, mark.height], [36., 16.]);
    assert!((mark.y + mark.height / 2. - row.y - row.height / 2.).abs() <= 0.5);
}

#[test]
fn menu_layout_desktop_rows_stay_static_and_share_font_and_alignment() {
    use PropKey::{Font, FontDesign, FontFeatures, FontSize, FontWeight, LineHeight, LineHeightPoints, Monospaced};
    use language::{list, record};
    let source = include_str!("../../../packages/InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom");
    let markdown = include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/markdown.loom");
    let skin = include_str!("../../../skins/tdesktop/components/MenuRowFrame.loom");
    let prelude = format!("{}\n{skin}", telegram_prelude());
    let (compiled, _) = language::built(source, Some(&prelude), &[("telegram:markdown", markdown)]).unwrap();
    let items = [("Copy", "menu_copy"), ("Voice", "menu_voice"), ("Bold", "menu_bold")];
    let state = [
        ("items", list(items.map(|(title, icon)| record([("title", title.into()), ("lottie", icon.into())])))),
        ("menuIcons", record([("templates", list(["menu_bold"]))])),
    ];
    let mut view = View::open(&compiled.document, &state, Opening { size: [240., 120.], ..CHAT }, &[], Default::default());
    use menu::descendants;
    let media = |view: &View, row| {
        descendants(view, row)
            .into_iter()
            .filter(|&at| view.session().instances()[at].kind == NodeKind::Media as u8)
            .map(|at| view.property(at, PropKey::Image).unwrap().text())
            .collect::<Vec<_>>()
    };
    assert!(media(&view, 0).is_empty());
    for row in 0..3 {
        view.change("hovered", row);
        assert_eq!(view.value("playing"), record([]));
        let [first, current] = [0, row].map(|index| {
            descendants(&view, index).into_iter().find(|&at| view.session().instances()[at].kind == NodeKind::Text as u8).unwrap()
        });
        for key in [Font, FontSize, FontWeight, FontDesign, FontFeatures, Monospaced, LineHeight, LineHeightPoints] {
            assert_eq!(view.property(current, key), view.property(first, key), "{key:?}");
        }
        let x = view.page.inspected_frame(first as u32).unwrap().x;
        assert_eq!(view.page.inspected_frame(current as u32).unwrap().x, x);
    }
    assert_eq!(media(&view, 1), ["frames:menu.menu_voice:once:end=first:tint:rate=60:play=0"]);
    let templates = descendants(&view, 2).into_iter().filter(|&at| view.property(at, PropKey::Image) == Some("menu_bold".into()));
    assert_eq!(templates.count(), 1);
}

#[path = "telegram_components/two_step.rs"]
mod two_step;

use loom_compiler::libraries::FunctionKind;
use loom_runtime::host::{Binding, Kind};
use loom_tools::driver::{loading::Loaded, options::Options};

fn screen(package: &str, name: &str) -> Loaded {
    Options::parse(&[
        format!("../../packages/{package}/Sources/{package}/Loom/{name}.loom"),
        "--prelude".into(),
        "../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom".into(),
    ])
    .unwrap()
    .load()
    .unwrap()
}

fn bindings(screen: &Loaded, names: &[&'static str]) -> Vec<Binding<'static>> {
    let registry = &screen.setup.env.libraries;
    names
        .iter()
        .map(|&name| {
            let f = registry
                .function(name)
                .or_else(|| registry.function_of_kind(name, FunctionKind::Async))
                .unwrap_or_else(|| panic!("missing {name}"));
            let kind = match f.kind {
                FunctionKind::Pure => Kind::Pure,
                FunctionKind::Action => Kind::Action,
                FunctionKind::Source => Kind::Source,
                FunctionKind::Async => Kind::Async,
            };
            language::binding(name, kind, Trust::App, [*f.arity().start() as u8, *f.arity().end() as u8])
        })
        .collect()
}

#[path = "telegram_components/video_avatar.rs"]
mod video_avatar;

use loom_runtime::{host::Effect, model::SlotId, session::Event};

fn subscription(p: &Page, name: &str) -> (SlotId, u64, Vec<Value>) {
    let doc = p.session.document();
    p.session
        .effects()
        .iter()
        .find_map(|effect| {
            let Effect::Subscribe { slot, generation, function, args, .. } = effect else { return None };
            (doc.constants.string(doc.functions[*function as usize]) == Some(name))
                .then(|| (*slot, *generation, args.iter().map(|&v| language::read(p.session.values(), v)).collect()))
        })
        .unwrap_or_else(|| panic!("missing source {name}"))
}

#[path = "telegram_components/passcode.rs"]
mod passcode;

fn type_text(p: &mut Page, id: &str, text: &str) {
    let field = p.session.instances()[p.find(id).unwrap()];
    let props = field.properties.slice(p.session.properties()).unwrap();
    let slot = props.iter().find_map(|prop| prop.binding).unwrap();
    let change = props.iter().any(|prop| prop.key == PropKey::OnChange as u16 && prop.action.is_some());
    p.session.step(&[Event::Set(slot, loom_runtime::session::Input::Text(text))]).unwrap();
    if change {
        p.act(id, PropKey::OnChange, &[text.into()]);
    }
}

use loom_runtime::{
    environment::Environment,
    host::PureHost,
    session::Input,
    values::{Result, Values},
};

struct SingleLineText;

impl PureHost for SingleLineText {
    fn text_size(&self, text: &str, _: f64, _: i64) -> Option<([f64; 2], i64)> {
        Some(([8. * text.chars().count() as f64, 17.], 1))
    }
    fn reply(&self, _: &str, _: Values<'_>, _: &[loom_runtime::model::Value]) -> Result<Option<Input<'_>>> {
        Ok(None)
    }
}
#[path = "telegram_components/auth_phone.rs"]
mod auth_phone;
#[path = "telegram_components/table_search.rs"]
mod table_search;

fn prelude() -> String {
    include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom")
        .replace("{{barFadeColors}}", "[]")
        .replace("{{barFadeStops}}", "[]")
}

#[path = "telegram_components/gift_card.rs"]
mod gift_card;

fn component_environment(name: &str) -> loom_tools::check::Environment {
    use loom_compiler::{language::Fields, libraries::Library};
    let mut env = loom_tools::check::Environment::default();
    env.prelude = Some(loom_compiler::Prelude::parse(&prelude()).unwrap());
    let catalog = include_bytes!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json");
    let libraries = loom_tools::json::read(catalog, 2_000_000, 48, true).unwrap();
    let library = libraries.as_list().unwrap().iter().find(|v| v.string("name") == Some(name)).unwrap();
    env.libraries.declare(Library::from_json(&loom_tools::protocol::encode(library)).unwrap());
    env
}

#[path = "telegram_components/modal_page.rs"]
mod modal_page;

#[path = "telegram_components/auth_signup.rs"]
mod auth_signup;

#[path = "telegram_components/database_upgrade.rs"]
mod database_upgrade;

#[path = "telegram_components/frozen_account.rs"]
mod frozen_account;

fn ui_environment() -> loom_tools::check::Environment {
    component_environment("ui")
}

fn tap_all(p: &mut Page) {
    let property = PropKey::OnTap as u16;
    let events: Vec<_> = p
        .session
        .instances()
        .iter()
        .enumerate()
        .filter_map(|(i, node)| {
            let props = node.properties.slice(p.session.properties()).unwrap();
            props
                .iter()
                .any(|v| v.key == property && v.action.is_some())
                .then_some(Event::Activate { instance: i as u32, property })
        })
        .collect();
    p.session.step(&events).unwrap();
}

#[path = "telegram_components/wallet_collectible.rs"]
mod wallet_collectible;

#[path = "telegram_components/add_ton.rs"]
mod add_ton;

#[path = "telegram_components/wallet_details.rs"]
mod wallet_details;

#[path = "telegram_components/peers.rs"]
mod peers;

fn component_view(family: &str, source: &str, state: &[(&str, Value)], size: [f64; 2], right_to_left: bool) -> View {
    let mut components = prelude();
    if !family.is_empty() {
        let path = format!("../../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/{family}.loom");
        components.push('\n');
        components.push_str(&std::fs::read_to_string(path).unwrap());
    }
    let prelude = loom_compiler::Prelude::parse(&components).unwrap();
    let libraries = loom_compiler::libraries::Libraries::standard();
    let options = loom_compiler::Options {
        trust: loom_compiler::Trust::Untrusted,
        prelude: Some(&prelude),
        ..language::options(&libraries)
    };
    let doc = loom_compiler::compile(source, &options).unwrap().document;
    View::open(&doc, state, Opening { size, right_to_left, ..CHAT }, &[], Default::default())
}

#[path = "telegram_components/shared_part.rs"]
mod shared_part;

#[path = "telegram_components/address_direction.rs"]
mod address_direction;

#[path = "telegram_components/auth_loading.rs"]
mod auth_loading;

#[path = "telegram_components/story_curve.rs"]
mod story_curve;

#[path = "telegram_components/channel_admin.rs"]
mod channel_admin;

#[path = "telegram_components/passkeys.rs"]
mod passkeys;

#[path = "telegram_components/website.rs"]
mod website;

#[path = "telegram_components/auth_word.rs"]
mod auth_word;

#[path = "telegram_components/wallet_amount.rs"]
mod wallet_amount;

#[path = "telegram_components/auth_email.rs"]
mod auth_email;

#[path = "telegram_components/suspicious_revoke.rs"]
mod suspicious_revoke;

#[path = "telegram_components/theme_strip.rs"]
mod theme_strip;

#[path = "telegram_components/text_filter.rs"]
mod text_filter;

#[path = "telegram_components/toggle.rs"]
mod toggle;

#[path = "telegram_components/sidebar.rs"]
mod sidebar;

#[path = "telegram_components/page_compiler.rs"]
mod page_compiler;

#[path = "telegram_components/compiler_inputs.rs"]
mod compiler_inputs;

#[path = "telegram_components/date_picker.rs"]
mod date_picker;

#[path = "telegram_components/topic_plate.rs"]
mod topic_plate;

#[path = "telegram_components/share_badges.rs"]
mod share_badges;

#[path = "telegram_components/example_keys.rs"]
mod example_keys;
#[path = "telegram_components/audio.rs"]
mod audio;

#[path = "telegram_components/menu.rs"]
mod menu;
#[path = "telegram_components/reveal.rs"]
mod reveal;

#[path = "telegram_components/page_controls.rs"]
mod page_controls;
#[path = "telegram_components/plugin_samples.rs"]
mod plugin_samples;
#[path = "telegram_components/storage_usage.rs"]
mod storage_usage;

#[path = "telegram_components/notification_sound.rs"]
mod notification_sound;

#[test]
fn boost_cooldown_uses_the_server_clock_on_fast_and_slow_computers() {
    use language::{input, list, record};
    use std::time::{SystemTime, UNIX_EPOCH};

    let screen = screen("FeatureScreensUI", "boost.reassign");
    let calls = bindings(&screen, &["boosts.mine", "peers.peer", "account.config", "time.now"]);
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64;
    for difference in [-7200, 0, 7200] {
        for remaining in [3600, -3600] {
            let until = now + difference + remaining;
            let slot = record([
                ("slot", 1.into()),
                ("peerId", "7".into()),
                ("title", "Channel".into()),
                ("avatar", "".into()),
                ("cooldownUntil", until.into()),
                ("expires", (until + 30 * 86400).into()),
            ]);
            let data = record([
                ("ready", true.into()),
                ("title", "Target".into()),
                ("avatar", "".into()),
                ("boostsPerGift", 3.into()),
                ("timeDifference", difference.into()),
                ("slots", list([slot])),
            ]);
            let env = loom_tools::runner::menus::environment(&[]).unwrap();
            let mut page = Page::open(&screen.document, Trust::App, &[("data", data)], &calls, env);
            let (slot, generation, _) = subscription(&page, "time.now");
            page.session.step(&[Event::Source { slot, generation, value: input(&now.into()) }]).unwrap();
            let texts = page.texts();
            let counts = ["BoostReassign.Status.AvailableIn", "BoostReassign.Status.ExpiresOn"]
                .map(|key| texts.iter().filter(|text| text.contains(key)).count());
            assert_eq!(counts, if remaining > 0 { [1, 0] } else { [0, 1] }, "{difference} {remaining}");
        }
    }
}
#[path = "telegram_components/story_editor.rs"]
mod story_editor;
#[path = "telegram_components/page_layout.rs"]
mod page_layout;
#[path = "telegram_components/gallery.rs"]
mod gallery;

#[path = "telegram_components/model_viewer.rs"]
mod model_viewer;

#[path = "telegram_components/chat_list.rs"]
mod chat_list;

#[test]
fn boost_reassign_cooldown_uses_server_time() {
    use language::{list, record};
    use std::time::{SystemTime, UNIX_EPOCH};

    let screen = screen("FeatureScreensUI", "boost.reassign");
    let calls = bindings(&screen, &["boosts.mine", "peers.peer", "account.config"]);
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64;
    for difference in [-7200, 0, 7200] {
        for (remaining, expected) in [(3600, [1, 0]), (-3600, [0, 1])] {
            let until = now + difference + remaining;
            let slot = record([
                ("slot", 1.into()),
                ("peerId", "7".into()),
                ("title", "Channel".into()),
                ("avatar", "".into()),
                ("cooldownUntil", until.into()),
                ("expires", (until + 30 * 86400).into()),
            ]);
            let data = record([
                ("ready", true.into()),
                ("title", "Target".into()),
                ("avatar", "".into()),
                ("boostsPerGift", 3.into()),
                ("timeDifference", difference.into()),
                ("slots", list([slot])),
            ]);
            let environment = loom_tools::runner::menus::environment(&[]).unwrap();
            let mut page = Page::open(&screen.document, Trust::App, &[("data", data)], &calls, environment);
            page.session.suspend_sources();
            page.session.forget_clocks();
            page.session.set_clock(0., Some(now as f64)).unwrap();
            page.session.activate_sources().unwrap();
            let texts = page.texts();
            let counts = ["BoostReassign.Status.AvailableIn", "BoostReassign.Status.ExpiresOn"]
                .map(|key| texts.iter().filter(|text| text.contains(key)).count());
            assert_eq!(counts, expected, "offset {difference}, remaining {remaining}: {texts:?}");
        }
    }
}

#[path = "../../../packages/Loom/rust/render/tests/desktop_input/mod.rs"]
#[allow(dead_code)]
mod desktop_input;
#[path = "telegram_components/segments.rs"]
mod segments;
