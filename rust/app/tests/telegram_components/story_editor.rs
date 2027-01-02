use super::*;
use language::{list, record};
use loom_compiler::Record;
use std::f64::consts::{FRAC_PI_2, PI};

const FACTS: &[&str] = &[
    "hasSource",
    "busy",
    "closing",
    "confirming",
    "saving",
    "sharing",
    "choosing",
    "noteCamera",
    "insetGesture",
    "hasCanvas",
    "adjustments",
    "editingSoundtrack",
    "editingCollage",
    "editingCaption",
    "framing",
    "enhancing",
    "editor",
    "video",
    "audio",
    "tile",
    "transition",
];
const VIDEO: &[&str] = &["hasSource", "editor", "video"];

fn editor() -> Page {
    let s = screen("StoriesUI", "stories.creation.scroll");
    Page::open(&s.document, Trust::App, &[], &[], Default::default())
}

fn check_facts(page: &mut Page, event: &str, enabled: &[&str], extra: &[(&str, Value)], expected: Value, changes: Option<&[&str]>) {
    let toggles = if changes.is_some() { FACTS } else { &[] };
    for toggle in [None].into_iter().chain(toggles.iter().copied().map(Some)) {
        let facts = Record::from_pairs(
            FACTS
                .iter()
                .map(|&key| (key.into(), (enabled.contains(&key) ^ (toggle == Some(key))).into()))
                .chain(extra.iter().map(|(key, value)| ((*key).into(), value.clone()))),
        );
        page.handle(event, &[Value::Record(facts)]);
        let result = page.value("policyResult");
        if toggle.is_some_and(|key| changes.unwrap_or_default().contains(&key)) {
            assert_ne!(result, expected, "{event} {toggle:?}");
        } else {
            assert_eq!(result, expected, "{event} {toggle:?}");
        }
    }
}

#[test]
fn space_plays_media_or_a_collage_tile_only_when_available() {
    let mut page = editor();
    check_facts(
        &mut page,
        "playbackKey",
        VIDEO,
        &[],
        "media".into(),
        Some(&[
            "closing",
            "busy",
            "choosing",
            "sharing",
            "confirming",
            "saving",
            "hasCanvas",
            "transition",
            "framing",
            "insetGesture",
            "tile",
            "editor",
            "adjustments",
            "video",
            "noteCamera",
        ]),
    );
    check_facts(
        &mut page,
        "playbackKey",
        &["editingCollage", "tile"],
        &[],
        "tile".into(),
        Some(&[
            "closing",
            "busy",
            "choosing",
            "sharing",
            "confirming",
            "saving",
            "hasCanvas",
            "transition",
            "framing",
            "insetGesture",
            "tile",
        ]),
    );
    check_facts(&mut page, "playbackKey", &["hasSource", "editor", "audio"], &[], "media".into(), None);
    check_facts(&mut page, "playbackKey", &["hasSource", "editor"], &[], Value::Null, None);
}

#[test]
fn preview_tap_edits_selects_or_returns_focus_to_the_stage() {
    let mut page = editor();
    let tap = |inset: bool, selected: bool| [("inInset", inset.into()), ("insetSelected", selected.into())];
    check_facts(
        &mut page,
        "previewTap",
        VIDEO,
        &tap(false, false),
        "edit".into(),
        Some(&[
            "hasSource",
            "busy",
            "closing",
            "sharing",
            "adjustments",
            "editingSoundtrack",
            "hasCanvas",
            "noteCamera",
            "insetGesture",
            "editingCollage",
            "framing",
            "enhancing",
            "editingCaption",
        ]),
    );
    check_facts(&mut page, "previewTap", VIDEO, &tap(true, true), "selectInset".into(), None);
    check_facts(&mut page, "previewTap", VIDEO, &tap(false, true), "deselectInset".into(), None);
    check_facts(&mut page, "previewTap", &["hasSource", "editor", "editingCaption"], &tap(false, false), "focusStage".into(), None);
}

#[test]
fn caption_reserves_space_for_video_sound() {
    let mut page = editor();
    let width = [("width", 400.0.into())];
    check_facts(&mut page, "captionWidth", VIDEO, &width, 283.0.into(), Some(&["editor", "video", "adjustments"]));
    check_facts(&mut page, "captionWidth", &["hasSource", "editor"], &width, 324.0.into(), Some(&["video"]));
}

#[test]
fn only_an_idle_editor_can_be_swiped_away() {
    let draft = record([("imported", true.into()), ("period", 24.into())]);
    check_facts(
        &mut editor(),
        "editorDismissal",
        VIDEO,
        &[("draft", draft)],
        "dismiss".into(),
        Some(&[
            "hasSource",
            "busy",
            "closing",
            "confirming",
            "saving",
            "sharing",
            "choosing",
            "noteCamera",
            "insetGesture",
            "hasCanvas",
            "adjustments",
            "editingSoundtrack",
            "editingCollage",
            "editingCaption",
        ]),
    );
}

#[test]
fn only_the_selected_collage_tile_resizes_at_its_center() {
    let mut page = editor();
    for rows in [&[2, 2][..], &[1], &[1, 2], &[2, 1], &[3, 3], &[1, 1, 1], &[2, 2, 2]] {
        let height = 640.0 / rows.len() as f64;
        let tiles: Vec<_> = rows
            .iter()
            .enumerate()
            .flat_map(|(row, &columns)| {
                let width = 360.0 / columns as f64;
                (0..columns).map(move |column| ((column as f64 + 0.5) * width, (row as f64 + 0.5) * height, width))
            })
            .collect();
        for trim in 0..tiles.len() {
            page.handle(
                "collageGuides",
                &[record([
                    ("rows", list(rows.iter().copied())),
                    ("count", (tiles.len() as i64).into()),
                    ("trim", (trim as i64).into()),
                    ("dragTarget", Value::Null),
                    ("framing", Value::Null),
                ])],
            );
            for (index, &(x, y, width)) in tiles.iter().enumerate() {
                page.handle("resizeTile", &[record([("x", x.into()), ("y", y.into()), ("w", 360.0.into()), ("h", 640.0.into())])]);
                let hit = page.value("policyResult");
                if index != trim {
                    assert_eq!(hit, record([]), "{rows:?} {trim} {index}");
                    continue;
                }
                for (field, expected) in [("w", width), ("h", height), ("x", 0.), ("y", 0.)] {
                    let value = hit.as_record().unwrap().get(field).unwrap().as_double().unwrap();
                    assert!((value - expected).abs() <= 0.001, "{rows:?} {trim} {field}: {value}");
                }
            }
        }
    }
}

#[test]
fn inset_handles_follow_rotation_and_require_a_constrained_selection() {
    let mut page = editor();
    for (x, size, rotation, constrained, hits) in [
        (235.8, 108., 0., true, &[true, false, true][..]),
        (180., 180., FRAC_PI_2, true, &[false, true, false, true]),
        (235.8, 108., 0., false, &[false]),
    ] {
        let y = 130.8 - size / 2.;
        for (angle, &expected) in [0., FRAC_PI_2, PI, -FRAC_PI_2].into_iter().zip(hits) {
            page.handle(
                "insetSelection",
                &[record([
                    ("x", x.into()),
                    ("y", y.into()),
                    ("size", size.into()),
                    ("rotation", rotation.into()),
                    ("constrained", constrained.into()),
                ])],
            );
            let radius = size / 2. + 10.;
            page.handle(
                "hitsHandle",
                &[record([("x", (x + size / 2. + angle.cos() * radius).into()), ("y", (y + size / 2. + angle.sin() * radius).into())])],
            );
            assert_eq!(page.value("policyResult"), expected.into(), "{rotation} {angle} {constrained}");
        }
    }
}
