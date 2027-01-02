use super::*;
use language::{list, record};
use loom_runtime::{
    environment::{Environment, LibraryFact},
    session::Input,
};

#[test]
fn quarter_turn_centers_the_gif_player() {
    let s = screen("GalleryUI", "gallery.interaction");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    page.handle("gifPlayerFrame", &[record([("w", 320.0.into()), ("h", 180.0.into())]), true.into()]);
    assert_eq!(page.value("decision"), record([("x", 70.into()), ("y", (-70).into()), ("w", 180.0.into()), ("h", 320.0.into())]));
}

#[test]
fn pager_click_uses_the_latest_pointer_and_selection() {
    let s = screen("GalleryUI", "gallery.interaction");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    for (x, selected, expected) in [(80, true, "edge"), (500, true, "clearSelection"), (500, false, "dismiss")] {
        page.handle("pagerClick", &[x.into(), 1000.into(), selected.into(), false.into(), false.into(), false.into()]);
        assert_eq!(page.value("decision"), expected.into());
    }
}

fn video() -> Page {
    let s = screen("GalleryUI", "gallery.video");
    let clock = LibraryFact {
        name: "text.measure",
        arguments: &[
            Input::List(&[Input::Record(&[("text", Input::Text("--:--"))])]),
            Input::Record(&[("size", Input::Int(11)), ("weight", Input::Text("medium"))]),
        ],
        facts: &[Input::Int(33), Input::Int(13), Input::Int(1)],
    };
    let env = Environment::default().with_library_facts(&[clock]).unwrap();
    Page::open(&s.document, Trust::App, &[], &bindings(&s, &["ui.publish", "motion.reduced", "store.watch"]), env)
}

#[test]
fn hover_idle_and_reopen_share_one_deadline() {
    let mut page = video();
    let idle = ("ui.publish".into(), vec![list(["controlsIdle"])]);
    assert_eq!(page.value("controlsHidden"), true.into());
    page.handle("controlsAttached", &[true.into()]);
    assert!(page.performed().is_empty());
    page.clock(0.9);
    assert!(page.performed().is_empty());
    page.handle("controlsPointer", &[record([("rootHidden", false.into()), ("insideVideo", true.into())])]);
    assert!(page.performed().is_empty());
    page.clock(1.8);
    assert_eq!(page.value("controlsHidden"), false.into());
    assert!(page.performed().is_empty());
    page.clock(2.0);
    assert_eq!(page.performed(), std::slice::from_ref(&idle));
    page.handle("controlsIdle", &[record([("insideControls", true.into())])]);
    assert_eq!(page.value("controlsHidden"), false.into());
    assert!(page.performed().is_empty());
    page.handle("controlsPointer", &[Value::Null]);
    assert!(page.performed().is_empty());
    page.clock(3.1);
    assert_eq!(page.performed(), [idle]);
    page.handle("controlsIdle", &[record([("insideVideo", true.into())])]);
    assert_eq!(page.value("controlsHidden"), true.into());
    assert_eq!(page.performed(), [("ui.publish".into(), vec![list(["hidePreview"])]), ("ui.publish".into(), vec![list(["hideCursor"])]),]);
    page.handle("controlsReveal", &[Value::Null]);
    page.clock(4.0);
    assert_eq!(page.value("controlsHidden"), false.into());
    page.handle("controlsSuspended", &[Value::Null]);
    page.clock(9.0);
    assert!(page.performed().is_empty());
    assert_eq!(page.value("controlsHidden"), false.into());
}

#[test]
fn reopening_during_a_fade_ignores_the_stale_timeout() {
    let s = screen("GalleryUI", "gallery.controls");
    let chrome = record([("fade", 0.2.into()), ("idle", 2.into()), ("show", 0.2.into()), ("hide", 0.4.into())]);
    for reduced in [false, true] {
        let mut page = Page::open(
            &s.document,
            Trust::App,
            &[("reduceMotion", reduced.into())],
            &bindings(&s, &["peers.peer", "motion.reduced", "time.now"]),
            Default::default(),
        );
        page.handle("controlsChanged", &[record([("chrome", chrome.clone())])]);
        assert_eq!(page.value("phase"), "hidden".into());
        page.handle("show", &[Value::Null]);
        assert_eq!(page.value("phase"), if reduced { "visible" } else { "entering" }.into());
        page.clock(1.0);
        page.handle("hide", &[Value::Null]);
        assert_eq!(page.value("phase"), if reduced { "hidden" } else { "exiting" }.into());
        page.clock(1.05);
        page.handle("show", &[Value::Null]);
        page.clock(2.55);
        assert_eq!(page.value("phase"), "visible".into());
        assert_eq!(page.value("idle"), false.into());
        page.clock(3.15);
        assert_eq!(page.value("idle"), true.into());
    }
}

#[test]
fn scrubber_tracks_playing_samples_across_buffering_and_seek() {
    let mut page = video();
    let sample = |page: &mut Page, status: &str, playing: bool, timestamp: f64, time: f64, seek: i64, duration: f64| {
        page.handle(
            "playerSample",
            &[
                record([
                    ("status", status.into()),
                    ("bufferingWhilePlaying", playing.into()),
                    ("timestamp", timestamp.into()),
                    ("duration", duration.into()),
                    ("generationTimestamp", time.into()),
                    ("baseRate", 1.0.into()),
                    ("volume", 1.0.into()),
                    ("seekId", seek.into()),
                ]),
                record([]),
            ],
        );
        assert!(page.performed().is_empty());
    };
    let offset = |page: &Page| page.value("clock").as_record()?.get("offset")?.as_double();
    for tick in 0..4 {
        sample(&mut page, "playing", false, 60. + tick as f64, 1000. + tick as f64 + 0.05 * (tick % 2) as f64, 1, 120.);
    }
    assert_eq!(offset(&page), Some(60.));
    for playing in [false, true] {
        sample(&mut page, "buffering", playing, 64., 1004., 1, 120.);
        assert_eq!(offset(&page), None);
        sample(&mut page, "playing", false, 64., 1005., 1, 120.);
        assert_eq!(offset(&page), Some(64.));
    }
    page.handle("rewindBackward", &[Value::Null]);
    assert_eq!(page.value("seekTarget").as_double(), Some(49.));
    assert_eq!(page.performed(), [("ui.publish".into(), vec![list([Value::from("seek"), 49.0.into()])])]);
    sample(&mut page, "playing", false, 65., 1006., 1, 120.);
    assert_eq!(offset(&page), None);
    sample(&mut page, "playing", false, 49., 1006., 2, 120.);
    assert_eq!(offset(&page), Some(49.));
    page.clock(2.);
    assert!(page.performed().is_empty());
    assert_eq!(offset(&page), Some(49.));
    sample(&mut page, "playing", false, 0., 1008., 3, 0.);
    assert_eq!(offset(&page), None);
}

#[test]
fn chrome_measures_default_and_custom_viewer_tokens() {
    let s = screen("GalleryUI", "gallery.chrome");
    let custom = record([("viewerControlsHeight", 165.into()), ("viewerFade", 155.into()), ("viewerBackdropAlpha", 235.into())]);
    for (tokens, height, alpha, fade) in [(record([]), 150, 0.9, 0.2), (custom, 165, 235. / 255., 0.155)] {
        let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
        page.handle("measure", &[tokens]);
        let chrome = page.value("chrome");
        let fields = chrome.as_record().unwrap();
        assert_eq!(fields.get("height"), Some(&height.into()));
        assert_eq!(fields.get("bottom"), Some(&95.into()));
        assert!((fields.get("alpha").unwrap().as_double().unwrap() - alpha).abs() <= 0.00001);
        assert_eq!(fields.get("fade").unwrap().as_double(), Some(fade));
    }
}
