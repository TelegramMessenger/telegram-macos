use super::*;
use language::{list, record};

#[test]
fn folder_swipe_edges_scale_with_list_width() {
    let s = screen("ChatListUI", "chatlist.shell");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    for (width, edge) in [(180., 36.), (300., 60.), (500., 100.)] {
        for (x, centered) in [(edge - 0.01, false), (edge + 0.01, true), (width - edge - 0.01, true), (width - edge + 0.01, false)] {
            page.handle("folderSwipeCenter", &[x.into(), 0.0.into(), width.into()]);
            assert_eq!(page.value("decision"), centered.into(), "width {width}, x {x}");
        }
    }
}

#[test]
fn outward_center_swipe_keeps_row_actions_closed_through_momentum() {
    let s = screen("ChatListUI", "chatlist.shell");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    for (phase, momentum, dx, dy, centered, consumed) in [
        ("began", "", 0., 0., true, false),
        ("active", "", -30., 3., false, true),
        ("active", "", -6., 40., false, true),
        ("ended", "", 0., 0., false, true),
        ("", "ended", 0., 0., false, true),
        ("began", "", -30., 0., false, false),
    ] {
        page.handle("folderSwipeScroll", &[phase.into(), momentum.into(), dx.into(), dy.into(), centered.into()]);
        assert_eq!(page.value("decision"), consumed.into(), "{phase} {momentum} {dx}");
    }
}

#[test]
fn vertical_scroll_and_edge_reveal_pass_through() {
    let s = screen("ChatListUI", "chatlist.shell");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    for (phase, dx, dy, centered) in [
        ("began", 2., 6., true),
        ("active", 80., 2., false),
        ("ended", 0., 0., false),
        ("began", 20., 0., false),
        ("active", 40., 0., false),
    ] {
        page.handle("folderSwipeScroll", &[phase.into(), "".into(), dx.into(), dy.into(), centered.into()]);
        assert_eq!(page.value("decision"), false.into(), "{phase} {dx}");
    }
}

#[test]
fn landing_shrinks_and_turns_the_avatar_unless_motion_is_reduced() {
    let s = screen("ChatListUI", "chatlist.folder-drag-motion");
    let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
    let frame = list([600., 400., 66., 66.]);
    let from = record([("frame", frame.clone()), ("alpha", 1.0.into()), ("transform", list([1., 0., 0., 1.]))]);
    let to = list([10., 40., 12., 12.]);
    let mut motion = |progress: f64, reduced: bool| {
        page.handle("motion", &[from.clone(), to.clone(), progress.into(), "landing".into(), reduced.into(), false.into()]);
        page.value("result").as_record().unwrap().clone()
    };
    let middle = motion(0.5, false);
    let width = middle.get("frame").unwrap().as_list().unwrap()[2].as_double().unwrap();
    assert!(12. < width && width < 66.);
    assert_ne!(middle.get("transform").unwrap().as_list().unwrap()[1].as_double().unwrap(), 0.);
    assert_eq!(motion(1., false).get("alpha").unwrap().as_double(), Some(0.));
    assert_eq!(motion(0.5, true).get("frame"), Some(&frame));
}

#[test]
fn split_folders_default_to_leading_and_fall_back_to_regular_width() {
    let s = screen("ChatListUI", "main.split");
    let invalid = record([
        ("layout", "unknown".into()),
        ("foldersSide", "unknown".into()),
        ("foldersWidth", 104.into()),
        ("foldersCollapsedWidth", (-4).into()),
        ("foldersUnderWindowButtons", "false".into()),
    ]);
    for (metadata, width) in [(Value::Record(s.document.meta.clone()), 90), (invalid, 104)] {
        let mut page = Page::open(&s.document, Trust::App, &[], &[], Default::default());
        page.handle("resolveMainSplit", &[metadata]);
        assert_eq!(
            page.emitted(),
            [(
                "mainSplitLayout".into(),
                vec![record([
                    ("layout", "leading".into()),
                    ("foldersSide", "leading".into()),
                    ("foldersWidth", width.into()),
                    ("foldersCollapsedWidth", width.into()),
                    ("foldersUnderWindowButtons", true.into()),
                    ("navigationTabHeight", Value::Null),
                    ("sidebarWidth", Value::Null),
                ])]
            )]
        );
    }
}
