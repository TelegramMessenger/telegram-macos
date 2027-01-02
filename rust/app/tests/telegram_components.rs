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
    let prelude = include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom")
        .replace("{{barFadeColors}}", "[]")
        .replace("{{barFadeStops}}", "[]");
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
    let prelude = include_str!("../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom")
        .replace("{{barFadeColors}}", "[]")
        .replace("{{barFadeStops}}", "[]");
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
