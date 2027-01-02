use super::*;
use language::{list, record};
use loom_runtime::layout::tree::Kind;

#[test]
fn slideshow_dots_and_tap_frames() {
    let mut v = component_view(
        "chat",
        r##"let slide = ["w": 200, "h": 100, "x": 0, "y": 0, "r": 0, "c": "#000000", "i": "slide", "row": 1, "first": 0, "position": 1, "pc": false,
    "pages": [["id": "a", "image": "a"], ["id": "b", "image": "b"], ["id": "c", "image": "c"]]]
ZStack(alignment: .topLeading) { RtRtSlide(e: slide) }"##,
        &[],
        [400.; 2],
        false,
    );
    let mut dots = Vec::new();
    let mut taps = Vec::new();
    for i in 0..v.session().instances().len() {
        let node = v.session().instances()[i];
        let props = node.properties.slice(v.session().properties()).unwrap();
        let tap = props.iter().any(|p| p.key == PropKey::OnTap as u16 && p.action.is_some());
        let dot = node.kind == NodeKind::Circle as u8;
        if tap || dot {
            let f = v.page.inspected_frame(i as u32).unwrap();
            let frame = [f.x, f.y, f.width, f.height];
            if tap {
                taps.push(frame);
            }
            if dot {
                dots.push(frame);
            }
        }
    }
    assert_eq!(dots, [85., 97., 109.].map(|x| [x, 85., 6., 6.]));
    assert_eq!(taps, [82., 94., 106.].map(|x| [x, 82., 12., 12.]));
}

#[test]
fn sender_picture_fades_once() {
    let avatar = record([
        ("p", 7.into()),
        ("n", "avatar".into()),
        ("x", 4.into()),
        ("y", 6.into()),
        ("w", 36.into()),
        ("h", 36.into()),
        ("bw", 0.into()),
        ("bc", "#000000".into()),
    ]);
    let mut v = component_view(
        "chat",
        r#"state shown = []
ZStack(alignment: .topLeading) { BubbleChrome(c: ["k": 1, "av": shown, "lines": [], "boxes": [], "parts": []], upd: "move") }"#,
        &[("shown", list([avatar]))],
        [400.; 2],
        false,
    );
    let i = v.page.snapshot().unwrap().layout.instance(v.first(Kind::Image)).unwrap();
    let f = v.page.inspected_frame(i).unwrap();
    assert_eq!([f.x, f.y, f.width, f.height], [4., 6., 36., 36.]);
    let nodes = v.session().instances();
    let fading = std::iter::successors(Some(i), |&n| nodes[n as usize].parent)
        .filter(|&n| {
            !Kind::from_code(nodes[n as usize].kind).unwrap().transparent()
                && v.property(n as usize, PropKey::Transition) == Some("fade|fade".into())
        })
        .count();
    assert_eq!(fading, 1);
}

#[test]
fn plugin_icon_and_gap() {
    let mut v = component_view(
        "plugin",
        r#"VStack(spacing: 0, alignment: .leading) { PluginTile(icon: "plugin", kind: "install"); Rect().frame(width: 10, height: 10).id("below") }"#,
        &[],
        [400.; 2],
        false,
    );
    let picture = v.first(Kind::Image);
    assert_eq!(v.frame(picture)[2..], [56., 56.]);
    assert_eq!(v.tree().style(picture).padding.bottom, 0.);
    let [picture, below] = [picture, v.named("below")].map(|e| v.page.snapshot().unwrap().layout.instance(e).unwrap());
    assert_eq!(v.page.inspected_frame(below).unwrap().y - v.page.inspected_frame(picture).unwrap().y, 64.);
}

#[test]
fn confirmation_caption_stays_on_one_line() {
    let v = component_view(
        "alert",
        r#"state shimmer = true
ConfirmSlider(progress: 0, ink: "accent", caption: "Slide to confirm", shimmer: shimmer)"#,
        &[],
        [400.; 2],
        false,
    );
    assert_eq!(v.tree().n(v.named("label")).kind, Kind::Text);
    assert_eq!(v.value_of("label", PropKey::LineLimit), Some(1.into()));
}
