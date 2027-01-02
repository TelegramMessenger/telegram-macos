use super::*;
use loom_runtime::model::Frame;

const MEDIA: &str = r##"state revealed = false
state wide = false
VStack(alignment: .leading, spacing: 0) {
    ZStack {
        Rect().fill("#3a6ea5").frame(width: 241, height: 160)
        ZStack {
            HStack(spacing: 0) { Rect().frame(width: wide ? 120 : 101, height: 30) }.cornerRadius(15).background("#000000").id("pill")
        }.pixelCenter("round").particles(style: "spoiler", revealed: revealed).fillWidth().fillHeight().id("dust")
    }.frame(width: 241, height: 160).clip()
}.padding(20)"##;

fn frame(view: &mut View, id: &str) -> Frame {
    view.page.inspected_frame(view.page.named_instance(id).unwrap()).unwrap()
}

#[test]
fn media_dust_follows_the_resized_pill_in_one_session() {
    let mut view = View::new(
        MEDIA,
        &[],
        Opening {
            size: [400., 300.],
            ..CHAT
        },
    );
    let session = view.page.snapshot().unwrap().session_id;
    let dust = frame(&mut view, "dust");
    assert_eq!((dust.width, dust.height), (241., 160.));
    let relative = |f: Frame| [f.x - dust.x, f.y - dust.y, f.width, f.height];
    assert_eq!(relative(frame(&mut view, "pill")), [70., 65., 101., 30.]);
    view.change("wide", true);
    let wider = frame(&mut view, "pill");
    assert_eq!(relative(wider), [61., 65., 120., 30.]);
    view.change("revealed", true);
    assert_eq!(frame(&mut view, "pill"), wider);
    view.change("revealed", false);
    assert_eq!(frame(&mut view, "dust"), dust);
    assert_eq!(view.page.snapshot().unwrap().session_id, session);
}

#[test]
fn initially_revealed_untrusted_media_keeps_its_pill_when_hidden() {
    let opening = Opening {
        size: [400., 300.],
        trust: Trust::Untrusted,
        ..CHAT
    };
    let mut view = View::new(MEDIA, &[("revealed", true.into())], opening);
    let pill = frame(&mut view, "pill");
    view.change("revealed", false);
    assert_eq!(frame(&mut view, "pill"), pill);
}

#[test]
fn moved_layerless_stack_carries_its_child() {
    let source = r#"state top = false
VStack(spacing: 0) { if top { Rect().frame(width: 10, height: 30) }; HStack { Rect().frame(width: 20, height: 20).background(.red).id("r") } }"#;
    let mut view = View::new(
        source,
        &[],
        Opening {
            size: [240., 120.],
            ..CHAT
        },
    );
    let child = view.identity(view.named("r"));
    let y = frame(&mut view, "r").y;
    view.change("top", true);
    let at = view.page.snapshot().unwrap().layout.mounted_instance(child).unwrap();
    let moved = view.page.control_frame(at).unwrap();
    assert!((moved.y - y - 15.).abs() <= 0.01);
    assert_eq!(moved, frame(&mut view, "r"));
}

#[test]
fn raised_card_follows_the_top_spacer() {
    let source = r#"state top = 0
ZStack(alignment: .topLeading) { Media("video").fillWidth().fillHeight(); VStack(spacing: 0) { Spacer().frame(height: top); VStack { Rect().frame(width: 50, height: 30).background(.accent).id("chip") }.background(.card).id("card") }.aboveNatives() }"#;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let mut view = View::open(
        &compiled.document,
        &[],
        Opening {
            size: [300., 200.],
            ..CHAT
        },
        &[],
        Default::default(),
    );
    view.change("top", 70);
    assert_eq!(frame(&mut view, "chip").y, 70.);
}

#[test]
fn above_natives_defaults_and_updates() {
    let source = r#"state on = false
VStack { Text("a").id("a").aboveNatives(); Text("b").id("b").aboveNatives(on); Text("c").id("c") }"#;
    let mut view = View::new(source, &[], CHAT);
    assert_eq!(view.value_of("a", PropKey::AboveNatives), Some(true.into()));
    assert_eq!(view.value_of("b", PropKey::AboveNatives), Some(false.into()));
    assert_eq!(view.value_of("c", PropKey::AboveNatives), None);
    view.change("on", true);
    assert_eq!(view.value_of("b", PropKey::AboveNatives), Some(true.into()));
}

#[test]
fn glass_group_spacing() {
    for (modifier, expected) in [("()", 0.), ("(spacing: 6)", 6.), ("(3)", 3.)] {
        let source = format!(r#"VStack {{ VStack {{ Text("x") }}.glassGroup{modifier}.id("v") }}"#);
        let (compiled, _) = language::built(&source, Some(&telegram_prelude()), &[]).unwrap();
        let view = View::open(
            &compiled.document,
            &[],
            Opening {
                size: [400., 300.],
                ..CHAT
            },
            &[],
            Default::default(),
        );
        assert_eq!(view.value_of("v", PropKey::GlassGroup).unwrap().as_double(), Some(expected));
    }
}

#[test]
fn price_pill_compiles() {
    let (compiled, _) = language::built("PricePill(amount: 50)", Some(&telegram_prelude()), &[]).unwrap();
    assert!(!compiled.document.nodes.is_empty());
}

#[test]
fn color_strip_actions_and_hex_field() {
    use loom_runtime::controls::{
        Point,
        batch::{Input, TimedInput},
    };
    let source = r##"state colors = ["#2481cc", "#ff8800"]
state selected = 0
state hex = ""
state seen = []
on select(id, i) { seen = seen + ["select " + str(i)] }
on add(id) { seen = seen + ["add"] }
on remove(id) { seen = seen + ["remove"] }
on hex(id, text) { seen = seen + ["hex " + text] }
VStack(spacing: 0, alignment: .leading) { ColorStrip(colors: colors, selected: selected, hex: $hex, add: true, transparent: false, id: "strip").frame(width: 350) }"##;
    let (compiled, _) = language::built(source, Some(&telegram_prelude()), &[]).unwrap();
    let open = || {
        View::open(
            &compiled.document,
            &[],
            Opening {
                size: [350., 38.],
                ..CHAT
            },
            &[],
            Default::default(),
        )
    };
    for (x, expected) in [(60., "select 1"), (325., "add"), (280., "remove")] {
        let mut view = open();
        let point = Point { x, y: 19. };
        for event in [
            Input::ClickPress { point, clicks: 1 },
            Input::Release {
                point,
                window_local: None,
                cancelled: false,
            },
        ] {
            let input = TimedInput {
                time: view.surface.now,
                event,
            };
            view.page
                .step_inputs(&[], &[input], view.surface, &mut view.letters, |_, _, _| Default::default())
                .unwrap();
        }
        assert_eq!(view.value("seen"), language::list([expected]));
    }
    let view = open();
    assert_eq!(view.value_of("strip.hex", PropKey::Limit), Some(7.into()));
    assert_eq!(view.value_of("strip.hex", PropKey::Allow), Some("[#0-9a-fA-F]".into()));
}
