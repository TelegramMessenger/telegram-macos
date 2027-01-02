use super::*;
use language::record;
use loom_compiler::language::Fields;
use loom_runtime::{host::Effect, session::Event};

fn video(duration: f64) -> Page {
    let screen = screen("ImageCanvasUI", "avatar.video");
    let meta = &screen.document.meta;
    assert_eq!(meta.get("returnKey"), Some(&"submit".into()));
    assert_eq!(meta.get("closable"), Some(&false.into()));
    assert_eq!(meta.get("backdrop"), Some(&"blur".into()));
    let calls = bindings(&screen, &["ui.request", "ui.done", "ui.confirm"]);
    let mut p = Page::open(&screen.document, Trust::App, &[], &calls, Default::default());
    p.set("videoDuration", duration);
    p.session.activate_sources().unwrap();
    for handler in ["appear", "reappear", "previewReady", "previewDone", "previewFly", "submit", "exportApproved"] {
        assert!(p.session.has_handler(handler), "{handler}");
    }
    p.handle("appear", &[]);
    p
}

fn requests(p: &mut Page) -> Vec<Vec<Value>> {
    let calls = p.calls();
    calls
        .iter()
        .map(|call| {
            assert_eq!(call.name, "ui.request");
            p.reply(call, Value::Null);
            call.arguments[0].as_list().unwrap().to_vec()
        })
        .collect()
}

fn pointer(p: &mut Page, id: &str, phase: &str, x: f64, y: f64, clicks: i64) -> Vec<Vec<Value>> {
    let element = p.session.instances()[p.find(id).unwrap()];
    for key in [PropKey::OnPress, PropKey::OnDrag] {
        assert!(
            element
                .properties
                .slice(p.session.properties())
                .unwrap()
                .iter()
                .any(|prop| prop.key == key as u16 && prop.action.is_some())
        );
    }
    if phase == "detach" {
        p.handle("disappear", &[]);
    } else {
        p.handle(
            &format!("{id}Pointer"),
            &[record([("phase", phase.into()), ("x", x.into()), ("y", y.into()), ("clicks", clicks.into())])],
        );
    }
    requests(p)
}

fn timeline(p: &mut Page, phase: &str, x: f64) -> Vec<Vec<Value>> {
    pointer(p, "timeline", phase, x, 10., 0)
}

fn close(value: &Value, expected: f64) {
    assert!((value.as_double().unwrap() - expected).abs() <= 0.00001, "{value:?} != {expected}");
}

fn playback(calls: &[Vec<Value>], start: f64, end: f64, position: f64, playing: bool) {
    let args = calls.iter().rev().find(|args| args[0] == "playback".into()).unwrap();
    assert_eq!(args.len(), 5);
    close(&args[1], start);
    close(&args[2], end);
    close(&args[3], position);
    assert_eq!(args[4], playing.into());
}

#[test]
fn initial_crop_clip_length_playback_and_progressive_filmstrip() {
    let mut p = video(20.);
    assert_eq!(p.value("rangeEnd"), 0.5.into());
    let calls = requests(&mut p);
    assert_eq!(calls.iter().map(|a| a[0].text()).collect::<Vec<_>>(), ["thumbnails", "playback"]);
    assert_eq!(calls[0][1].field("x").as_double(), Some(148.));
    assert_eq!(calls[0][1].field("side").as_double(), Some(380.));
    assert_eq!(calls[0][2].field("width").as_double(), Some(675.));
    assert_eq!(calls[0][3].as_int(), Some(9));
    playback(&calls, 0., 0.5, 0., true);
    p.set("playheadSeconds", 5.6);
    p.set("filmstrip", record([("revision", 2.into()), ("count", 9.into())]));
    assert_eq!(p.value("playheadSeconds"), 5.6.into());
    assert!((0..p.session.instances().len()).any(|i| p.property(i, PropKey::Image) == Some("videoAvatar:thumb:8:2".into())));
    assert!(p.find("set").is_some() && p.find("cancel").is_some());
}

#[test]
fn crop_drag_corner_clamp_and_double_click_reset() {
    let mut p = video(10.);
    let mut calls = requests(&mut p);
    let mut crop = |p: &mut Page, phase, x, y, clicks| calls.extend(pointer(p, "crop", phase, x, y, clicks));
    crop(&mut p, "down", 150., 4., 0);
    crop(&mut p, "drag", 450., 250., 0);
    crop(&mut p, "up", 450., 250., 0);
    assert_eq!(p.value("crop").field("side").as_double(), Some(150.));
    assert_eq!(p.value("crop").field("x").as_double(), Some(378.));
    assert_eq!(p.value("crop").field("y").as_double(), Some(230.));
    crop(&mut p, "down", 425., 285., 0);
    crop(&mut p, "drag", 465., 230., 0);
    crop(&mut p, "up", 465., 230., 0);
    assert_eq!(p.value("crop").field("x").as_double(), Some(418.));
    assert_eq!(p.value("crop").field("y").as_double(), Some(175.));
    assert_eq!(calls.iter().rev().find(|a| a[0] == "thumbnails".into()).unwrap()[1].field("x").as_double(), Some(418.));
    for (phase, clicks) in [("down", 0), ("up", 1), ("double", 2)] {
        calls.extend(pointer(&mut p, "crop", phase, 460., 200., clicks));
    }
    assert_eq!(p.value("crop").field("x").as_double(), Some(148.));
    assert_eq!(p.value("crop").field("side").as_double(), Some(380.));
    assert_eq!(calls.iter().filter(|a| a[0] == "thumbnails".into()).count(), 4);
}

#[test]
fn trim_bounds_sliding_and_playback_resumption() {
    let mut p = video(20.);
    requests(&mut p);
    timeline(&mut p, "down", 189.);
    timeline(&mut p, "drag", 225.);
    assert_eq!(p.value("rangeEnd"), 0.5.into());
    timeline(&mut p, "drag", 171.3);
    close(&p.value("rangeEnd"), 0.45);
    playback(&timeline(&mut p, "up", 171.3), 0., 0.45, 0., true);
    timeline(&mut p, "down", 5.);
    timeline(&mut p, "drag", 150.14);
    close(&p.value("rangeStart"), 0.4);
    playback(&timeline(&mut p, "drag", 40.4), 0.1, 0.45, 0.1, false);
    close(&p.value("rangeStart"), 0.1);
    playback(&timeline(&mut p, "up", 40.4), 0.1, 0.45, 0.1, true);
    timeline(&mut p, "down", 85.);
    timeline(&mut p, "drag", 200.);
    let start = p.value("rangeStart").as_double().unwrap();
    let end = p.value("rangeEnd").as_double().unwrap();
    close(&(end - start).into(), 0.35);
    assert_eq!(p.value("paused"), true.into());
    playback(&timeline(&mut p, "up", 200.), start, end, start, true);
}

#[test]
fn hold_preview_timers_seek_and_invalidation() {
    let mut p = video(10.);
    requests(&mut p);
    timeline(&mut p, "down", 185.);
    playback(&timeline(&mut p, "hold", 185.), 0., 1., 0.5, false);
    playback(&timeline(&mut p, "drag", 96.5), 0., 1., 0.25, false);
    let calls = timeline(&mut p, "up", 96.5);
    let preview = calls.iter().rev().find(|a| a[0] == "preview".into()).unwrap();
    assert_eq!(p.value("still"), 0.25.into());
    assert_eq!(p.value("preview"), "loading".into());
    assert_eq!(preview.last(), Some(&true.into()));
    assert_eq!(preview[5].as_double(), Some(0.));
    assert_eq!(preview[6].as_double(), Some(1.));
    use loom_runtime::session::Input;
    p.session.step_at(0., vec![Event::Handler("previewReady", &[Input::Int(1), Input::Bool(true)])], true, false, false).unwrap();
    assert_eq!(p.value("preview"), "flash".into());
    assert!(p.find("cover").is_some());
    let timers: Vec<_> = p
        .session
        .effects()
        .iter()
        .filter_map(|e| match e {
            Effect::Timer { id, schedule: Some((_, delay)) } => Some((*id, *delay)),
            _ => None,
        })
        .collect();
    assert_eq!(timers.iter().map(|t| t.1).collect::<Vec<_>>(), [0.8, 1.1]);
    p.session.step(&[Event::Timer(timers[0].0)]).unwrap();
    assert_eq!(p.value("preview"), "flying".into());
    p.session.step(&[Event::Timer(timers[1].0)]).unwrap();
    assert_eq!(p.value("preview"), "settled".into());
    playback(&requests(&mut p), 0., 1., 0.25, true);
    p.tap("cover");
    playback(&requests(&mut p), 0., 1., 0.25, true);
    timeline(&mut p, "down", 5.);
    let calls = timeline(&mut p, "drag", 111.2);
    assert_eq!(p.value("still"), Value::Null);
    assert_eq!(calls.iter().rev().find(|a| a[0] == "preview".into()).unwrap()[2], Value::Null);
    p.handle("previewReady", &[1.into(), true.into()]);
    assert!(p.find("cover").is_none());
    playback(&timeline(&mut p, "up", 111.2), 0.3, 1., 0.3, true);
    timeline(&mut p, "down", 185.);
    timeline(&mut p, "up", 185.);
    assert_eq!(p.value("still"), 0.5.into());
    p.set("playheadSeconds", 5.);
    p.handle("previewDone", &[3.into(), false.into()]);
    assert_eq!(p.value("preview"), "none".into());
    playback(&requests(&mut p), 0.3, 1., 0.5, true);
}

#[test]
fn clicking_cover_during_flash_suppresses_automatic_resume() {
    let mut p = video(10.);
    requests(&mut p);
    assert_eq!(p.property(p.find("timeline").unwrap(), PropKey::AccessibilityLabel), Some("VoiceOver.Media.TrimmedRange".into()));
    timeline(&mut p, "activate", 0.);
    p.handle("previewReady", &[1.into(), true.into()]);
    pointer(&mut p, "crop", "down", 300., 200., 0);
    playback(&pointer(&mut p, "crop", "up", 300., 200., 0), 0., 1., 0.5, false);
    p.handle("previewFly", &[1.into()]);
    assert!(p.calls().is_empty() && p.performed().is_empty());
    p.handle("previewDone", &[1.into(), true.into()]);
    assert!(p.calls().is_empty() && p.performed().is_empty());
    assert_eq!(p.value("paused"), true.into());
    assert_eq!(p.value("preview"), "settled".into());
    timeline(&mut p, "down", 185.);
    playback(&timeline(&mut p, "up", 185.), 0., 1., 0., true);
}

#[test]
fn crop_refreshes_cover_and_reappearance_restores_playback() {
    let mut p = video(10.);
    requests(&mut p);
    timeline(&mut p, "down", 185.);
    timeline(&mut p, "up", 185.);
    p.handle("previewReady", &[1.into(), true.into()]);
    p.handle("previewDone", &[1.into(), true.into()]);
    requests(&mut p);
    pointer(&mut p, "crop", "down", 150., 4., 0);
    let calls = pointer(&mut p, "crop", "drag", 200., 10., 0);
    let preview = calls.iter().rev().find(|a| a[0] == "preview".into()).unwrap();
    assert_eq!(preview[2].as_double(), Some(0.5));
    assert_eq!(preview.last(), Some(&false.into()));
    p.handle("previewReady", &[2.into(), false.into()]);
    assert_eq!(p.value("preview"), "settled".into());
    assert_eq!(pointer(&mut p, "crop", "detach", 0., 10., 0).last().unwrap()[0], "stop".into());
    p.handle("reappear", &[]);
    let calls = requests(&mut p);
    assert_eq!(calls.iter().map(|a| a[0].text()).collect::<Vec<_>>(), ["thumbnails", "preview", "playback"]);
    playback(&calls, 0., 1., 0., true);
}

fn stopped(p: &mut Page, result: Value) {
    let order: Vec<_> = p
        .session
        .effects()
        .iter()
        .filter_map(|effect| match effect {
            Effect::Action { .. } => Some("action"),
            Effect::Await { .. } => Some("request"),
            _ => None,
        })
        .collect();
    assert_eq!(order, ["request", "action"]);
    assert_eq!(p.performed(), [("ui.done".into(), vec![result])]);
    assert_eq!(requests(p), [vec![Value::from("stop")]]);
}

#[test]
fn export_arguments_retry_and_single_approved_result() {
    let mut p = video(20.);
    requests(&mut p);
    timeline(&mut p, "down", 96.5);
    timeline(&mut p, "up", 96.5);
    p.tap("set");
    assert!(p.performed().is_empty());
    let calls = requests(&mut p);
    let export = calls.last().unwrap();
    assert_eq!(export[0], "export".into());
    assert_eq!(export[1].as_int(), Some(1));
    assert_eq!(export[2].field("side").as_double(), Some(380.));
    assert_eq!(export[3].field("height").as_double(), Some(380.));
    assert_eq!(export[4].as_double(), Some(0.));
    assert_eq!(export[5].as_double(), Some(0.5));
    assert_eq!(export[6].as_double(), Some(0.25));
    p.handle("submit", &[]);
    assert!(p.performed().is_empty());
    let calls = requests(&mut p);
    assert_eq!(calls.last().unwrap()[0], "export".into());
    assert_eq!(calls.last().unwrap()[1].as_int(), Some(2));
    p.handle("exportApproved", &[1.into()]);
    assert!(p.performed().is_empty());
    p.handle("exportApproved", &[2.into()]);
    stopped(&mut p, 2.into());
    p.handle("exportApproved", &[2.into()]);
    assert!(p.performed().is_empty() && p.calls().is_empty());
    p.handle("submit", &[]);
    assert!(p.performed().is_empty() && p.calls().is_empty());
    assert_eq!(p.value("closed"), true.into());
}

#[test]
fn cancel_closes_without_export_or_outside_dismissal() {
    let mut p = video(10.);
    assert!(!p.session.has_handler("escape"));
    assert!(requests(&mut p).iter().all(|a| a[0] != "export".into()));
    p.tap("cancel");
    stopped(&mut p, Value::Null);
    p.handle("exportApproved", &[0.into()]);
    assert!(p.performed().is_empty());
}
