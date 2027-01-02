use super::*;
use language::{list, record};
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

#[test]
fn settings_rows_and_labels_stay_pixel_centered_during_resize() {
    let source = r#"state taps = 0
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
    let mut view = component_view("", source, &[], [360., 300.], false);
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
