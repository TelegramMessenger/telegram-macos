use super::*;
use loom_bridge::{Input, command_page, commands, loom_bridge_free, open_page, with_page};
use loom_compiler::language::Fields;

#[test]
fn page_triggers_emitters_tracks_and_voice_limits() {
    for name in ["trigger", "shots", "mixed-shots", "emitter", "track", "actions"] {
        check_sound(name, false);
    }
}

#[test]
fn positional_sound_follows_layout_physics_and_camera() {
    for name in ["positions", "listener", "body", "camera"] {
        check_sound(name, false);
    }
}

#[test]
fn gallery_pages_play_their_sounds() {
    for name in ["effects", "music", "2d", "3d", "pause"] {
        check_sound(name, true);
    }
}

fn check_sound(name: &str, gallery: bool) {
    loom_bridge::set_page_texts(
        |_, _, _, _| {
            Some(loom_bridge::PageText { size: loom_bridge::Size { width: 7., height: 16. }, broke: Some(false), baseline: 12. })
        },
        |_, _, _, _| None,
    );
    let view = loom_bridge::View {
        size: if gallery { [640., 720.] } else { [400.; 2] },
        scale: 2.,
        now: 0.,
        is_dark: false,
        is_right_to_left: false,
        is_fixture: false,
        is_capturing: false,
        is_active: true,
        is_key: true,
        reduces_transparency: false,
        reduces_motion: false,
        blurs: true,
        is_spoken: false,
        forbids_selection: false,
    };
    let libraries = loom_compiler::libraries::Libraries::standard();
    let functions: Vec<_> = libraries
        .library("audio")
        .unwrap()
        .functions
        .iter()
        .map(|f| {
            let kind = match f.kind {
                FunctionKind::Action => Kind::Action,
                FunctionKind::Pure => Kind::Pure,
                _ => panic!("unexpected audio binding {}", f.name),
            };
            loom_bridge::NamedBinding {
                name: &f.name,
                kind,
                access: Trust::Untrusted,
                min_arguments: *f.arity().start() as u8,
                max_arguments: *f.arity().end() as u8,
                replies: &[],
            }
        })
        .collect();
    let probe = r#"state heard = -1
state playing = false
on listen(name) {
    heard = audio.voices()
    playing = audio.playing(name)
}
"#;
    let fixture = if name == "mixed-shots" { "shots" } else { name };
    let file = format!("../../packages/LoomTelegram/Tests/Fixtures/audio-{fixture}.loom");
    let mut source = std::fs::read_to_string(file).unwrap();
    let doc = if gallery {
        source.insert_str(source.find("state ").unwrap(), probe);
        language::built_with(&source, Some(&telegram_prelude()), &[], &libraries).unwrap().0.document
    } else {
        assert!(source.starts_with("import audio\n"));
        source.insert_str("import audio\n".len(), probe);
        language::compiled(&source, &libraries).unwrap().document
    };
    let bytes = doc.encoded().unwrap();
    let (id, slots) = open_page(loom_bridge::Opening {
        bytes: &bytes,
        trust: Trust::App,
        state: &[],
        functions: &functions,
        environment: loom_tools::runner::menus::environment(&[]).unwrap(),
        view,
        sounds: Some(None),
        fonts: &[],
    })
    .unwrap();
    let now = std::cell::Cell::new(0.);
    let update = || {
        let view = loom_bridge::View { now: now.get(), ..view };
        view.with(|settings| command_page(id, &[Input::Text("render"), settings, Input::List(&[])])).unwrap();
    };
    let mut scene = loom_render::scene_pictures::ScenePictures::default();
    let mut advance = || {
        if matches!(name, "camera" | "3d") {
            with_page(id, |page| scene.prepare_frame(&page.snapshot().unwrap(), view.scale, true)).unwrap().unwrap();
        }
        now.set(now.get() + 1. / 60.);
        update();
    };
    let send = |handler, key| {
        let event = [Input::Int(commands::HANDLE), Input::Text(handler), Input::List(&[Input::Text(key)])];
        assert!(with_page(id, |page| page.session().has_handler(handler)).unwrap());
        command_page(id, &[Input::Text("send"), Input::Double(now.get()), Input::List(&event), Input::Bool(false)]).unwrap();
        update();
    };
    let key = |key| send("key", key);
    let value = |slot| {
        with_page(id, |page| {
            let session = page.session();
            let at = slots.iter().position(|s| s == slot).unwrap();
            language::read(session.values(), session.state()[at])
        })
        .unwrap()
    };
    let check = |count: i64, sound, playing: bool| {
        send("listen", sound);
        assert_eq!(value("heard"), count.into(), "{name}: {sound}");
        assert_eq!(value("playing"), playing.into(), "{name}: {sound}");
    };
    let element = |label| with_page(id, |page| page.named_instance(label)).unwrap();
    let property = |label, key: PropKey| {
        with_page(id, |page| {
            let at = page.named_instance(label).unwrap();
            let session = page.session();
            let node = session.instances()[at as usize];
            let props = node.properties.slice(session.properties()).unwrap();
            let prop = props.iter().rev().find(|prop| prop.key == key as u16).unwrap();
            (node.identity, language::read(session.values(), prop.value))
        })
        .unwrap()
    };
    let frame = |label| with_page(id, |page| page.inspected_frame(page.named_instance(label).unwrap()).unwrap()).unwrap();
    command_page(id, &[Input::Text("resume")]).unwrap();
    update();
    match name {
        "trigger" => {
            check(0, "builtin:blip", false);
            check(0, "builtin:hit", false);
            key("a");
            check(1, "builtin:hit", true);
            update();
            check(1, "builtin:hit", true);
            key("a");
            check(2, "builtin:hit", true);
        }
        "shots" => {
            for count in [1, 2, 2] {
                key("spawn");
                check(count, "builtin:laser", true);
            }
        }
        "mixed-shots" => {
            check(0, "builtin:laser", false);
            key("spawn");
            check(1, "builtin:laser", true);
            key("builtin:coin");
            check(2, "builtin:coin", true);
            key("spawn");
            check(3, "builtin:laser", true);
            key("spawn");
            check(3, "builtin:coin", true);
            key("builtin:hit");
            check(3, "builtin:coin", false);
            check(3, "builtin:hit", true);
        }
        "emitter" => {
            check(1, "builtin:hum", true);
            assert!(element("motor").is_some());
            key("remove");
            assert!(element("motor").is_none());
            check(0, "builtin:hum", false);
        }
        "track" => {
            let (_, mix) = property("mix", PropKey::Audio);
            assert_eq!(mix.field("musicVolume").as_double(), Some(0.7));
            assert_eq!(mix.field("crossfade").as_double(), Some(0.5));
            check(0, "builtin:blip", true);
            key("x");
            check(0, "builtin:coin", true);
            check(0, "builtin:blip", false);
        }
        "actions" => {
            key("z");
            key("p");
            check(1, "builtin:coin", true);
            key("s");
            check(2, "eng", true);
            key("q");
            assert!((value("seconds").as_double().unwrap() - 0.32).abs() <= 0.001);
            key("x");
            check(1, "eng", false);
            key("m");
            check(1, "builtin:hum", true);
            key("v");
            check(1, "builtin:hum", true);
            key("s");
            key("f");
            check(1, "eng", false);
            key("a");
            check(0, "builtin:coin", false);
            key("r");
            key("s");
            key("f");
            check(1, "eng", true);
        }
        "positions" => {
            check(2, "builtin:hum", true);
            check(2, "builtin:engine", true);
            let left = frame("left");
            let right = frame("right");
            assert!(left.x + left.width / 2. < 40.);
            assert!(right.x + right.width / 2. > 360.);
        }
        "listener" => {
            check(1, "builtin:hum", true);
            let (_, stage) = property("stage", PropKey::Audio);
            assert_eq!(stage.string("listener"), Some("hero"));
            assert_eq!(frame("hero"), frame("source"));
        }
        "body" => {
            assert!(doc.nodes.iter().flat_map(|n| &n.props).any(|p| p.key == PropKey::Physics));
            advance();
            check(1, "builtin:hum", true);
            let (ball, offset) = property("ball", PropKey::OffsetX);
            let center = with_page(id, |page| {
                let at = page.named_instance("ball").unwrap();
                let control = page.control_frame(at).unwrap();
                let layout = page.snapshot().unwrap().layout;
                let f = layout.layout.tree.n(layout.element(at as usize).unwrap()).frame;
                assert!((control.x + control.width / 2. - 370.).abs() <= 2.);
                let scene = page.snapshot().unwrap().display.drawing().unwrap();
                f.x + f.width / 2. + offset.as_double().unwrap() + scene.body_displacement(ball).unwrap()[0]
            })
            .unwrap();
            assert!((center - 370.).abs() <= 2., "{center}");
            for paused in [true, false] {
                key("p");
                advance();
                key("s");
                check(2, "test", true);
                key("f");
                check(if paused { 1 } else { 2 }, "test", !paused);
            }
        }
        "camera" => {
            advance();
            check(1, "builtin:hum", true);
            let scene = element("scene").unwrap();
            let child = with_page(id, |page| page.named_descendant("box", scene)).unwrap().unwrap();
            assert_eq!(Some(child), element("box"));
            let (_, stage) = property("scene", PropKey::Scene3d);
            let camera = stage.field("camera");
            assert_eq!(camera.field("position"), &language::list([0, 0, 10]));
            assert_eq!(camera.field("target"), &language::list([0, 0, 0]));
            let (_, mesh) = property("box", PropKey::Node3d);
            assert_eq!(mesh.field("position"), &language::list([4, 0, 0]));
            let (_, audio) = property("scene", PropKey::Audio);
            assert_eq!(audio.field("range").as_double(), Some(40.));
            assert_eq!(audio.string("spatial"), Some("hrtf"));
        }
        "effects" => {
            check(0, "builtin:coin", false);
            key("space");
            check(1, "builtin:coin", true);
        }
        "music" | "pause" => {
            let start = std::time::Instant::now();
            loop {
                send("listen", "builtin:music1");
                if value("playing") == true.into() {
                    break;
                }
                assert!(start.elapsed().as_secs() < 10, "{name}");
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
            check(i64::from(name == "pause"), "builtin:music1", true);
        }
        "2d" => {
            check(1, "builtin:engine", true);
            assert_eq!(property("pos2d.physics", PropKey::Audio).1.string("listener"), Some("ear"));
            assert!(element("ear").is_some());
        }
        "3d" => {
            advance();
            check(1, "builtin:engine", true);
            let child = with_page(id, |page| {
                let scene = page.session().instances().iter().position(|node| node.kind == NodeKind::Scene3D as u8).unwrap();
                page.named_descendant("engine", scene as u32).unwrap()
            })
            .unwrap();
            assert_eq!(Some(child), element("engine"));
            assert_eq!(property("engine", PropKey::Sound).1.field("loop"), &true.into());
        }
        _ => unreachable!(),
    }
    assert!(loom_bridge_free(id));
}
