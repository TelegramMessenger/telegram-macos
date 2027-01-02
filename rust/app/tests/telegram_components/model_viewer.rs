use super::*;
use language::{list, record};
use loom_runtime::{
    environment::{Answer, Environment, Fact},
    session::Input,
};
use std::f64::consts::PI;

fn scene(page: &Page) -> loom_compiler::Record {
    let nodes = page.kinds(NodeKind::Scene3D);
    assert_eq!(nodes.len(), 1);
    let Some(Value::Record(scene)) = page.property(nodes[0], PropKey::Scene3d) else { panic!("missing scene") };
    scene
}

fn eye(page: &Page) -> [f64; 3] {
    let scene = scene(page);
    let camera = scene.get("camera").unwrap().as_record().unwrap();
    let position = camera.get("position").unwrap().as_list().unwrap();
    std::array::from_fn(|axis| position[axis].as_double().unwrap())
}

fn advance(page: &mut Page, seconds: f64) {
    for _ in 0..(seconds / 0.05).round() as usize {
        if scene(page).get("ticks").unwrap().is_truthy() {
            page.handle("tick", &[0.05.into()]);
        }
    }
}

#[test]
fn turntable_revolves_in_fourteen_seconds_and_resets_in_a_quarter_second() {
    let s = Options::parse(&[
        "../../packages/GalleryUI/Sources/GalleryModels/Loom/model.viewer.loom".into(),
        "--prelude".into(),
        "../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom".into(),
    ])
    .unwrap()
    .load()
    .unwrap();
    let model = record([("name", "square".into()), ("clear", false.into()), ("physical", false.into()), ("span", 1.0.into())]);
    let side = record([
        ("yaw", f64::from(std::f32::consts::FRAC_PI_2).into()),
        ("pitch", 0.0.into()),
        ("zoom", 1.0.into()),
        ("target", list([0, 0, 0])),
    ]);
    let state =
        [("model", model), ("status", "loaded".into()), ("orbit", side), ("box", record([("width", 64.into()), ("height", 64.into())]))];
    let decimal = Fact {
        opcode: loom_compiler::Builtin::FormatUnits as u8,
        arguments: &[Input::Int(15), Input::Int(1)],
        answer: Answer::Value(Input::Text("1.5")),
    };
    let env = Environment::new(&[], &[decimal]).unwrap();
    let mut page = Page::open(&s.document, Trust::App, &state, &bindings(&s, &["app.theme"]), env);
    advance(&mut page, 1.);
    assert_eq!(page.value("angle").as_double(), Some(0.));
    assert_eq!(scene(&page).get("ticks"), Some(&false.into()));
    page.set("rotate", true);
    for seconds in [3.5, 14.] {
        advance(&mut page, seconds);
        assert_eq!(scene(&page).get("ticks"), Some(&true.into()));
        assert!((page.value("angle").as_double().unwrap() - 90.).abs() <= 3.);
    }
    page.set("rotate", false);
    let start = eye(&page);
    assert!(start[0] > 3.);
    page.handle("reset", &[]);
    assert_eq!(page.value("angle").as_double(), Some(0.));
    assert_eq!(eye(&page), start);
    advance(&mut page, 0.15);
    let between = eye(&page);
    assert!(between[0] < start[0] - 0.1);
    assert!(between[2] > 0.1);
    advance(&mut page, 0.3);
    let end = eye(&page);
    assert!((end[0] - start[0] * 0.38_f64.cos() * (PI / 5.).sin()).abs() <= 0.001);
    assert!((end[2] - start[0] * 0.38_f64.cos() * (PI / 5.).cos()).abs() <= 0.001);
    assert_eq!(page.value("angle").as_double(), Some(0.));
    assert_eq!(scene(&page).get("ticks"), Some(&false.into()));
}
