use telegram_drop_target::{Rect, Row, landing};

fn folder(y: f64, badge: bool) -> Row {
    let frame = Rect { x: 0.0, y, width: 80.0, height: 65.0 };
    let mut parts = vec![Rect { x: 22.0, y: y + 8.0, width: 36.0, height: 30.0 }];
    if badge {
        parts.push(Rect { x: 37.5, y: y + 4.0, width: 33.0, height: 19.0 });
    }
    parts.push(Rect { x: 14.0, y: y + 44.0, width: 52.0, height: 13.0 });
    Row { frame, parts }
}

fn scales(rows: &[Row], y: f64, hovered: usize) -> Vec<f64> {
    let bounds = Rect { x: 0.0, y: 0.0, width: 80.0, height: 700.0 };
    landing(rows, bounds, (40.0, y), false, Some(hovered)).unwrap().scales
}

fn check_title(row: &Row, scale: f64) {
    let pivot = row.parts[0].x + row.parts[0].width;
    let left = pivot + (row.parts[1].x - pivot) * scale;
    assert!(scale > 1.0);
    assert!(left >= 2.0, "title starts at {left}, scale {scale}");
}

#[test]
fn hovering_a_folder_without_a_badge_keeps_its_title_inside_the_sidebar() {
    let rows = [folder(65.0, false)];
    check_title(&rows[0], scales(&rows, 97.5, 0)[0]);
}

#[test]
fn hovering_the_next_folder_keeps_the_previous_title_visible() {
    let rows = [folder(0.0, false), folder(65.0, true), folder(130.0, true)];
    for y in [70.0, 97.5] {
        check_title(&rows[0], scales(&rows, y, 1)[0]);
    }
}

#[test]
fn crossing_into_a_badged_folder_keeps_each_rows_own_scale_limit() {
    let rows = [folder(0.0, true), folder(65.0, false), folder(130.0, true)];
    let before = scales(&rows, 125.0, 1);
    let after = scales(&rows, 135.0, 2);
    check_title(&rows[1], after[1]);
    assert!(before[2] > before[1]);
    assert_eq!(before[1..], after[1..]);
}
