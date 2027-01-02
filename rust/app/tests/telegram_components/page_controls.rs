use super::*;
use language::{list, record};
use loom_runtime::controls::{Point, actions::Tap, batch::{Input, TimedInput}, wheel::Phase};
use loom_runtime::controls::{characters::AsciiCharacters, input_keys::System, typing::{Rows, Typed}};
use loom_runtime::layout::tree::Kind;

#[test]
fn idle_voice_blob_keeps_three_bands_and_their_scales_and_opacities() {
    let source = r##"state level = 0
state on = false
VStack { VoiceBlob(level: level, max: 0.3, animated: on).frame(width: 48, height: 48).color("#ff0000").id("blob") }"##;
    let mut view = component_view("", source, &[], [200., 200.], false);
    let id = view.identity(view.named("blob"));
    let snapshot = view.page.refresh_environment(Default::default(), view.surface, &mut view.letters).unwrap();
    let drawing = snapshot.display.drawing().unwrap();
    let bands = drawing.voice_playback(id).unwrap().bands;
    assert_eq!(bands.len(), 3);
    assert!(bands[2].circle);
    assert_eq!(bands[1].scale[0], 0.7);
    assert_eq!(bands[0].scale[1], 0.9);
    assert_eq!(bands[2].fill[3], 1.);
    assert!((f64::from(bands[1].fill[3]) - 0.3).abs() <= 0.001);
    assert!((f64::from(bands[0].fill[3]) - 0.15).abs() <= 0.001);
    assert!(!bands[0].path);
    assert_eq!(bands[0].cycle, None);
}

#[test]
fn stats_chart_resolves_currency_series_and_daily_options() {
    let source = r#"state charts = []
Screen {
    for chart in charts key chart.id {
        SectionGap()
        Header(text: chart.id)
        StatsChart(chart: chart).id(chart.id)
    }
    SectionGap()
}"#;
    let series = record([
        ("id", "y0".into()),
        ("name", "Revenue".into()),
        ("color", "#3497ED".into()),
        ("values", list((0..120).map(f64::from))),
    ]);
    let chart = record([
        ("id", "revenue".into()),
        ("state", "chart".into()),
        ("source", "revenue#1".into()),
        ("kind", "currency".into()),
        ("x", list((0..120).map(|day| 1_700_000_000. + f64::from(day) * 86_400.))),
        ("currency", "TON".into()),
        ("rate", 5.25.into()),
        ("zoomable", false.into()),
        ("zoomed", false.into()),
        ("series", list([series])),
    ]);
    let view = component_view("", source, &[("charts", list([chart]))], [600., 1200.], false);
    assert!(view.session().instances().iter().all(|item| item.kind != NodeKind::Media as u8));
    assert_eq!(view.value_of("revenue#1", PropKey::ChartType), Some("stackedBars".into()));
    let value = view.value_of("revenue#1", PropKey::ChartOptions).unwrap();
    let options = value.as_record().unwrap().get("_base").unwrap().as_record().unwrap();
    assert_eq!(options.get("currency"), Some(&"TON".into()));
    assert_eq!(options.get("rate").unwrap().as_double(), Some(5.25));
    assert_eq!(options.get("xFormat"), Some(&"day".into()));
    assert_eq!(options.get("dualAxis"), Some(&false.into()));
    assert_eq!(options.get("zoomToPie"), Some(&false.into()));
    assert_eq!(options.get("minRange").unwrap().as_double(), Some(0.05));
}

const SETTINGS: &str = r#"state taps = 0
SettingsScreen {
    Header(text: "Settings heading").id("heading")
    Card {
        LinkRow(title: "Power Saving Mode", id: "power", value: "Disabled").onTap { taps += 1 }
    }
    Footer(text: "An explanation for this section.").id("footer")
    for row in range(20) {
        Card { LinkRow(title: "Setting \(row)", id: "setting_\(row)") }
    }
}"#;

#[test]
fn settings_wide_gutters_ignore_clicks_and_the_viewport_still_scrolls() {
    let mut view = component_view("", SETTINGS, &[], [937., 300.], false);
    for (scale, taps) in [(1., 0), (2., 2)] {
        view.surface.grid.backing = scale;
        view.layout();
        let power = view.page.named_instance("power").unwrap();
        let row = view.page.inspected_frame(power).unwrap();
        let left = row.x;
        let right = left + row.width;
        let pixel = 1. / scale;
        for (x, expected) in [
            (left - pixel, taps),
            (right + pixel, taps),
            (left + pixel, taps + 1),
            (right - pixel, taps + 2),
        ] {
            let point = Point { x, y: row.y + row.height / 2. };
            for event in [
                Input::ClickPress { point, clicks: 1 },
                Input::Release { point, window_local: None, cancelled: false },
            ] {
                send(&mut view, event);
            }
            assert_eq!(view.value("taps"), expected.into(), "x={x} at {scale}x");
        }
    }
    let setting = view.page.named_instance("setting_3").unwrap();
    let before = view.page.inspected_frame(setting).unwrap();
    view.scroll_to(60.);
    let after = view.page.inspected_frame(setting).unwrap();
    let scroll = view.first(Kind::Scroll);
    assert_eq!(view.offset(scroll)[1], 60.);
    assert_eq!([after.x, after.y], [before.x, before.y - 60.]);
    assert_eq!(view.frame(scroll), [0., 0., 937., 300.]);
}

#[test]
fn settings_rows_and_labels_stay_pixel_centered_during_resize() {
    let mut view = component_view("", SETTINGS, &[], [360., 300.], false);
    for scale in [1., 2.] {
        view.surface.grid.backing = scale;
        for width in [360., 639., 640., 641., 650., 937., 360.] {
            view.size[0] = width;
            view.layout();
            let expected = 600_f64.min(width - 40.);
            let left = ((width - expected) * scale / 2.).floor() / scale;
            let scroll = view.first(Kind::Scroll);
            let frames = view.visible(scroll);
            for id in ["power", "setting_0"] {
                assert_eq!([frames[id][0], frames[id][2]], [left, expected], "{id} at {width} x{scale}");
            }
            for id in ["heading", "footer"] {
                let inset = view.tree().style(view.named(id)).padding.leading;
                assert_eq!(frames[id][0] + inset, left + 14.);
            }
            assert_eq!(view.frame(scroll), [0., 0., width, 300.]);
            let at = view.page.snapshot().unwrap().layout.instance(scroll).unwrap();
            assert_eq!(view.property(at as usize, PropKey::Background), Some("background".into()));
        }
    }
}

#[path = "../../../../packages/Loom/rust/bridge/tests/document_decoding_migrated/documents.rs"]
#[allow(dead_code)]
mod documents;

#[test]
fn tap_on_press_survives_the_binary_round_trip() {
    let doc = language::compile(r#"Text("x").tapOnPress().onTap { emit("a") }"#);
    assert!(doc.nodes.iter().any(|node| node.prop(PropKey::TapOnPress).is_some()));
    let page = Page::of(&doc);
    let decoded = documents::read(page.session.document());
    documents::assert_same(&decoded, &doc, "tapOnPress");
    assert_eq!(decoded.encoded().unwrap(), doc.encoded().unwrap());
    assert!((0..page.session.instances().len()).any(|at| page.property(at, PropKey::TapOnPress) == Some(true.into())));
}

fn search_input(view: &mut View, input: Typed<'_>) {
    let result = view.page.type_into(input, &AsciiCharacters, &Rows::default(), System::Mac, view.surface, &mut view.letters).unwrap();
    assert!(result.handled);
}

fn focused_search(source: &str) -> View {
    let mut view = component_view("", source, &[], [400., 200.], false);
    view.page.set_native_loops();
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    let field = view.identity(view.named("q"));
    let place = view.page.search_field_place(field).unwrap().unwrap();
    search_input(&mut view, Typed::Focus(Some(place), None));
    assert_eq!(view.page.focused_identity(), Some(field));
    view
}

#[test]
fn search_binding_and_change_trim_the_same_query_and_cancel_clears_it() {
    let source = r#"state q = ""
state seen = ""
SearchField("Find", text: $q).id("q").onChange { seen = newValue }"#;
    let mut view = focused_search(source);
    search_input(&mut view, Typed::Text(" hello "));
    assert_eq!(view.value("q"), "hello".into());
    assert_eq!(view.value("seen"), "hello".into());
    search_input(&mut view, Typed::Key { code: 53, letter: None, flags: 0 });
    assert_eq!(view.value("q"), "".into());
}

#[test]
fn search_editor_follows_slot_updates_and_stays_focused_when_cleared() {
    let source = r#"state q = ""
SearchField("Find", text: $q).id("q")"#;
    for typed in [false, true] {
        let mut view = focused_search(source);
        let field = view.identity(view.named("q"));
        if typed {
            search_input(&mut view, Typed::Text("abc"));
        } else {
            view.set("q", "abc");
        }
        view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        view.page.follow_field_text(&AsciiCharacters).unwrap();
        assert_eq!(view.page.field_edit().unwrap().text(), "abc");
        view.set("q", "");
        view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
        view.page.follow_field_text(&AsciiCharacters).unwrap();
        assert_eq!(view.page.field_edit().unwrap().text(), "");
        assert_eq!(view.page.focused_identity(), Some(field));
    }
}

#[test]
fn keyed_search_keeps_its_editor_when_the_preceding_row_disappears() {
    let source = r#"state q = ""
state first = true
VStack(spacing: 0) { if first { Text("top") }; SearchField("Find", text: $q).id("q").key("search") }"#;
    let mut view = focused_search(source);
    let field = view.identity(view.named("q"));
    search_input(&mut view, Typed::Text("keep"));
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    let undo = view.page.field_edit().unwrap().undo_depth();
    assert!(undo > 0);
    view.set("first", false);
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    assert_eq!(view.identity(view.named("q")), field);
    assert_eq!(view.page.focused_identity(), Some(field));
    let editor = view.page.field_edit().unwrap();
    assert_eq!(editor.text(), "keep");
    assert_eq!(editor.undo_depth(), undo);
}

#[test]
fn step_slider_rows_round_trip_lay_out_select_and_update() {
    let source = r#"state size = 1
Screen {
    Card { StepSliderRow(value: size, steps: ["Never", "1 day", "1 week"], id: "timeout") }
    Card { StepSliderRow(value: 2, steps: [["label": "11"], ["label": "12"], ["label": "13"]], id: "font", markers: [11, 15]) }
}"#;
    let doc = language::built(source, Some(&prelude()), &[]).unwrap().0.document;
    let mut p = Page::of(&doc);
    documents::assert_same(&documents::read(p.session.document()), &doc, "StepSliderRow");
    let sliders = p.kinds(NodeKind::StepSlider);
    assert_eq!(sliders.len(), 2);
    assert_eq!(p.property(sliders[0], PropKey::Value), Some(1.into()));
    assert_eq!(p.property(sliders[0], PropKey::Steps), Some(list(["Never", "1 day", "1 week"])));
    let labels = ["11", "12", "13"].map(|label| record([("label", label.into())]));
    assert_eq!(p.property(sliders[1], PropKey::Steps), Some(list(labels)));
    assert_eq!(p.property(sliders[1], PropKey::Markers), Some(list([11, 15])));
    let view = View::open(&doc, &[], Opening { size: [400., 600.], ..CHAT }, &[], Default::default());
    let first = view.element(sliders[0]);
    let padding = view.tree().style(first).padding;
    assert_eq!([padding.top, padding.leading, padding.bottom, padding.trailing], [12., 14., 12., 14.]);
    assert_eq!(view.frame(first)[2..], [360., 70.]);
    assert_eq!(view.frame(view.element(sliders[1]))[3], 40.);
    p.session.step(&[Event::ActivateWith {
        instance: sliders[0] as u32,
        property: PropKey::OnChange as u16,
        arguments: &[language::input(&2.into())],
    }]).unwrap();
    assert_eq!(p.emitted(), [("select".into(), vec!["timeout".into(), 2.into()])]);
    p.set("size", 0);
    assert_eq!(p.property(sliders[0], PropKey::Value), Some(0.into()));
}

#[test]
fn sticker_header_and_inline_media_keep_sources_and_rigid_sizes() {
    let source = r#"state text = "Hours"
Screen {
    StickerHeader(source: "frames:app.business_hours:once", text: text)
    HStack(spacing: 0) { Media("emoji:5368324170671202286").frame(width: 20, height: 20); Text("a").fillWidth() }.fillWidth()
}"#;
    let doc = language::built(source, Some(&prelude()), &[]).unwrap().0.document;
    let view = View::open(&doc, &[], Opening { size: [400., 600.], ..CHAT }, &[], Default::default());
    documents::assert_same(&documents::read(view.session().document()), &doc, "StickerHeader");
    let media = view.all(Kind::Media);
    assert_eq!(media.len(), 2);
    for (&element, source) in media.iter().zip(["frames:app.business_hours:once", "emoji:5368324170671202286"]) {
        let instance = view.page.snapshot().unwrap().layout.instance(element).unwrap();
        assert_eq!(view.property(instance as usize, PropKey::Image), Some(source.into()));
    }
    assert_eq!(view.frame(media[0]), [140., 10., 120., 120.]);
    assert_eq!(view.frame(media[1])[2..], [20., 20.]);
}

#[test]
fn media_kind_immediately_follows_step_slider() {
    assert_eq!(NodeKind::Media as u8, NodeKind::StepSlider as u8 + 1);
}

#[test]
fn glass_date_picker_acts_on_mouse_down() {
    use loom_compiler::language::Fields;
    use loom_runtime::controls::{Point, batch::{Input, TimedInput}};

    let source = r#"state taps = 0
VStack(spacing: 0, alignment: .leading) { DatePicker(title: "Today", width: 135, label: "Date").onTap { taps += 1 }.id("day") Spacer() }"#;
    let mut view = component_view("", source, &[], [300., 100.], false);
    let [x, y, width, height] = view.frame(view.named("day"));
    assert_eq!([width, height], [135., 30.]);
    assert_eq!(view.value_of("day", PropKey::Backdrop).unwrap().string("material"), Some("glass"));
    assert_eq!(view.value_of("day", PropKey::TapOnPress), Some(true.into()));
    assert!(view.page.takes_click(Point { x: x + width / 2., y: y + height / 2. }, false).unwrap());
    let down = TimedInput {
        time: view.surface.now,
        event: Input::ClickPress { point: Point { x: 60., y: 15. }, clicks: 1 },
    };
    view.page.step_inputs(&[], &[down], view.surface, &mut view.letters, |_, _, _| Default::default()).unwrap();
    assert_eq!(view.value("taps"), 1.into());
}

fn control_point(view: &mut View, kind: Kind, fraction: f64) -> Point {
    let element = view.first(kind);
    let instance = view.page.snapshot().unwrap().layout.instance(element).unwrap();
    let frame = view.page.inspected_frame(instance).unwrap();
    Point { x: frame.x + frame.width * fraction, y: frame.y + frame.height / 2. }
}

fn send(view: &mut View, event: Input<'_>) -> Vec<(String, Vec<Value>)> {
    use loom_runtime::host::Effect;
    let input = TimedInput { time: view.surface.now, event };
    view.page.step_inputs(&[], &[input], view.surface, &mut view.letters, |_, _, _| Tap::default()).unwrap();
    let session = view.session();
    let values = session.values();
    session.effects().iter().filter_map(|effect| match effect {
        Effect::Emit { name, args, .. } => Some((
            values.string(*name).unwrap().to_owned(),
            args.iter().map(|&v| language::read(values, v)).collect(),
        )),
        _ => None,
    }).collect()
}

#[test]
fn precise_slider_waits_for_motion_then_clamps_and_commits_at_release() {
    let source = r#"state got = []
VStack { Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth().id("target").onChange { got.append(newValue) } }.padding(h: 20)"#;
    let mut view = component_view("", source, &[], [401., 300.], false);
    let point = control_point(&mut view, Kind::Slider, 0.1);
    send(&mut view, Input::ClickPress { point, clicks: 1 });
    assert!(view.value("got").as_list().unwrap().is_empty());
    for fraction in [0.3, 1.4] {
        let point = control_point(&mut view, Kind::Slider, fraction);
        send(&mut view, Input::MovePress { point, threshold: 3. });
    }
    let point = control_point(&mut view, Kind::Slider, 0.6);
    send(&mut view, Input::Release { point, window_local: None, cancelled: false });
    let got = view.value("got");
    let values = got.as_list().unwrap();
    assert_eq!(values.len(), 3);
    assert!((values[0].as_double().unwrap() - 0.3).abs() <= 0.003);
    assert_eq!(values[1].as_double(), Some(1.));
    assert!((values[2].as_double().unwrap() - 0.6).abs() <= 0.003);
}

#[test]
fn bound_slider_moves_on_press() {
    let source = r#"state v = 0.0
VStack { Slider(value: $v).frame(height: 22).fillWidth() }"#;
    let mut view = component_view("", source, &[], [401., 300.], false);
    let point = control_point(&mut view, Kind::Slider, 0.25);
    for event in [
        Input::ClickPress { point, clicks: 1 },
        Input::Release { point, window_local: None, cancelled: false },
    ] {
        send(&mut view, event);
        assert!((view.value("v").as_double().unwrap() - 0.25).abs() <= 0.01);
    }
}

#[test]
fn precise_slider_row_emits_price_updates_and_edit() {
    let source = r#"Screen { Card { PreciseSliderRow(value: 0.25, id: "price", markers: ["1", "100"], showValue: "25 Stars", valueDetail: "~$0.3", editable: true) } }"#;
    let mut view = component_view("", source, &[], [401., 300.], false);
    for (kind, name) in [(Kind::Slider, "update"), (Kind::Button, "edit")] {
        let point = control_point(&mut view, kind, 0.5);
        let mut events = send(&mut view, Input::ClickPress { point, clicks: 1 });
        events.extend(send(&mut view, Input::Release { point, window_local: None, cancelled: false }));
        assert_eq!(events.len(), 1);
        let (action, args) = &events[0];
        assert_eq!(action, name);
        assert_eq!(args[0], "price".into());
        if kind == Kind::Slider {
            assert!((args.last().unwrap().as_double().unwrap() - 0.5).abs() <= 0.003);
        }
    }
}

#[test]
fn vertical_slider_reports_each_wheel_step() {
    let source = r#"state v = 0.5
ZStack(alignment: .topLeading) { Slider(v, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).id("target").onChange { emit("volume", newValue) } }.frame(width: 60, height: 140)"#;
    let mut view = component_view("", source, &[], [60., 140.], false);
    let point = control_point(&mut view, Kind::Slider, 0.5);
    for (dy, expected, tolerance) in [(6., 0.6, 0.0001), (200., 1., 0.)] {
        let events = send(&mut view, Input::Wheel {
            point, dx: 0., dy, phase: Phase::None, momentum: Phase::None, precise: true, modifiers: 0, inverted: false,
        });
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].0, "volume");
        let value = events[0].1[0].as_double().unwrap();
        assert!((value - expected).abs() <= tolerance);
    }
}

#[test]
fn horizontal_slider_leaves_the_wheel_to_the_scroll() {
    let source = r#"state v = 0.5
ZStack(alignment: .topLeading) { Slider(value: $v).frame(width: 30, height: 22) }.frame(width: 60, height: 140)"#;
    let mut view = component_view("", source, &[], [60., 140.], false);
    let point = control_point(&mut view, Kind::Slider, 0.5);
    send(&mut view, Input::Wheel {
        point, dx: 0., dy: 200., phase: Phase::None, momentum: Phase::None, precise: true, modifiers: 0, inverted: false,
    });
    assert_eq!(view.value("v"), 0.5.into());
    let slider = view.page.snapshot().unwrap().layout.instance(view.first(Kind::Slider)).unwrap();
    assert!(!view.property(slider as usize, PropKey::Vertical).unwrap_or(false.into()).is_truthy());
}

fn row_center(view: &mut View, id: &str) -> Point {
    let row = view.page.inspected_frame(view.page.named_instance(id).unwrap()).unwrap();
    Point { x: row.x + row.width / 2., y: row.y + row.height / 2. }
}

#[test]
fn selector_fires_once_on_press_and_anchors_to_the_active_row() {
    let source = r#"Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from") } }"#;
    let mut view = component_view("", source, &[], [400., 300.], false);
    assert_eq!(view.value_of("from", PropKey::TapOnPress), Some(true.into()));
    let point = row_center(&mut view, "from");
    let events = send(&mut view, Input::ClickPress { point, clicks: 1 });
    assert_eq!(events, [("select".into(), vec!["from".into()])]);
    let active = view.page.activated().unwrap();
    let instance = view.page.snapshot().unwrap().layout.mounted_instance(active).unwrap();
    let anchor = view.page.control_frame(instance).unwrap();
    assert_eq!(anchor, view.page.inspected_frame(view.page.named_instance("from").unwrap()).unwrap());
    assert!(send(&mut view, Input::Release { point, window_local: None, cancelled: false }).is_empty());
}

#[test]
fn selector_context_menu_only_opens_for_enabled_rows() {
    let source = r#"Screen { Card {
        SelectorRow(title: "From", value: "Everyone", id: "from")
        RowSeparator()
        SelectorRow(title: "Off", value: "V", id: "off", enabled: false)
    } }"#;
    let mut view = component_view("", source, &[], [400., 300.], false);
    let rows = (0..view.session().instances().len())
        .filter(|&i| view.property(i, PropKey::TapOnPress) == Some(true.into()))
        .count();
    assert_eq!(rows, 2);
    for id in ["from", "off"] {
        let point = row_center(&mut view, id);
        let events = send(&mut view, Input::ContextMenu { point, segments: None });
        if id == "from" {
            assert_eq!(events, [("menu".into(), vec!["from".into()])]);
        } else {
            assert!(events.is_empty());
        }
    }
}

#[test]
fn disabled_selector_emits_disabled() {
    let source = r#"Screen { Card { SelectorRow(title: "From", value: "Everyone", id: "from", enabled: false) } }"#;
    let mut view = component_view("", source, &[], [400., 300.], false);
    assert_eq!(view.value_of("from", PropKey::TapOnPress), Some(true.into()));
    let point = row_center(&mut view, "from");
    let mut events = send(&mut view, Input::ClickPress { point, clicks: 1 });
    events.extend(send(&mut view, Input::Release { point, window_local: None, cancelled: false }));
    assert_eq!(events, [("disabled".into(), vec!["from".into()])]);
}

#[test]
fn ordinary_link_row_waits_for_release() {
    let source = r#"Screen { Card { LinkRow(title: "Sound", id: "sound", value: "Note") } }"#;
    let mut view = component_view("", source, &[], [400., 300.], false);
    assert!(!view.value_of("sound", PropKey::TapOnPress).unwrap_or(false.into()).is_truthy());
    let point = row_center(&mut view, "sound");
    assert!(send(&mut view, Input::ClickPress { point, clicks: 1 }).is_empty());
    let events = send(&mut view, Input::Release { point, window_local: None, cancelled: false });
    assert_eq!(events, [("open".into(), vec!["sound".into()])]);
}

#[test]
fn table_row_checks_live_activation_policy_at_release() {
    let source = r#"meta tableRowPointerActivation = true
state opensOnPress = false
Screen { Card { LinkRow(title: "Contact", id: "contact").tapOnPress(opensOnPress) } }"#;
    let mut view = component_view("", source, &[], [400., 300.], false);
    let point = row_center(&mut view, "contact");
    let open = [("open".to_owned(), vec!["contact".into()])];
    for (next, expected) in [(true, &[][..]), (false, &open[..])] {
        assert_eq!(send(&mut view, Input::ClickPress { point, clicks: 1 }), expected);
        view.change("opensOnPress", next);
        assert_eq!(send(&mut view, Input::Release { point, window_local: None, cancelled: false }), expected);
    }
}

#[test]
fn table_row_ignores_the_second_click_for_either_activation_policy() {
    for press in [false, true] {
        let source = format!(r#"meta tableRowPointerActivation = true
Screen {{ Card {{ LinkRow(title: "Contact", id: "contact").tapOnPress({press}) }} }}"#);
        let mut view = component_view("", &source, &[], [400., 300.], false);
        let point = row_center(&mut view, "contact");
        for clicks in [1, 2] {
            let mut events = send(&mut view, Input::ClickPress { point, clicks });
            events.extend(send(&mut view, Input::DoubleTap { point, clicks }));
            events.extend(send(&mut view, Input::Release { point, window_local: None, cancelled: false }));
            if clicks == 1 {
                assert_eq!(events, [("open".into(), vec!["contact".into()])]);
            } else {
                assert!(events.is_empty());
            }
        }
    }
}

#[test]
fn slideshow_changes_page_only_after_a_horizontal_swipe_past_fifty_points() {
    let source = r#"state page = 1
on next(id, p) { page = (p + 1) % 3 }
on prev(id, p) { page = (p + 2) % 3 }
VStack(alignment: .leading) { Slideshow(page: page, count: 3, width: 100, height: 60, id: "s") {
    if page == 0 { Rect().background(.accent).frame(width: 100, height: 60) }
    else if page == 1 { Rect().background(.red).frame(width: 100, height: 60).id("b") }
    else { Rect().background(.green).frame(width: 100, height: 60).id("c") }
} Spacer() }.frame(width: 100, height: 100)"#;
    let mut view = component_view("", source, &[], [100., 100.], false);
    let point = Point { x: 50., y: 30. };
    for (distance, expected) in [(-80., 2), (80., 1), (40., 1)] {
        for phase in [Phase::Began, Phase::Changed, Phase::Changed, Phase::Changed, Phase::Changed, Phase::Ended] {
            let dx = if phase == Phase::Changed { distance / 4. } else { 0. };
            send(&mut view, Input::Wheel {
                point, dx, dy: 0., phase, momentum: Phase::None, precise: true, modifiers: 0, inverted: false,
            });
        }
        assert_eq!(view.value("page"), expected.into());
    }
}

#[test]
fn stroke_keyframes_keep_individual_curves_and_the_dash_phase_alias() {
    use loom_motion::{Preset, Timing};
    use loom_runtime::display::frame_plan::with_plan;
    use loom_runtime::session::Input::{Bool, Double, Int, List, Record, Text};

    let fields = [
        ("strokeStart", List(&[Int(0), Int(1)])),
        ("strokeStartCurve", Text("easeIn")),
        ("strokeEnd", List(&[Int(0), Int(1)])),
        ("strokeEndCurve", Text("easeOut")),
        ("dashPhase", List(&[Int(0), Int(8)])),
        ("duration", Double(1.25)),
        ("repeat", Bool(true)),
    ];
    with_plan(Record(&fields), |_, plan| {
        assert_eq!(plan.numbers, [
            ("strokeStart", vec![0., 1.]),
            ("strokeEnd", vec![0., 1.]),
            ("lineDashPhase", vec![0., 8.]),
        ]);
        assert_eq!(plan.timing, [
            ("strokeStart", Timing::Preset(Preset::EaseIn)),
            ("strokeEnd", Timing::Preset(Preset::EaseOut)),
        ]);
        assert_eq!(plan.options.duration, 1.25);
        assert_eq!(plan.options.repeat_count, f32::INFINITY);
    }).unwrap();
}
