#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(compare::answer(case), expected, "{case}");
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn the_wrap_test_and_the_next_origin_round_separately() {
    use telegram_editor_geometry::{Alignment, ButtonRow, Fit, Style};

    let row = ButtonRow { height: 32.0, spacing: 0.1, limit: 4, padding: 7.0, minimum_padding: 6.0 };
    let packed = row.pack(
        4,
        Alignment::Left,
        73.8,
        false,
        |_| Style { is_link: false, badge_reserve: 0.0 },
        |i, _, _| Fit { attachment: i, width: [12.4, 61.2, 0.0, 12.4][i], truncated: false },
    );
    assert_eq!(packed.frames[2].x, 73.80000000000001);
    assert_eq!(packed.frames[2].y, 0.0);
    assert_eq!(packed.frames[3].x, 0.0);
    assert_eq!(packed.frames[3].y, 32.1);
}

#[test]
fn measuring_again_and_reversing_a_row_keep_the_attachment_order() {
    use telegram_editor_geometry::{Alignment, ButtonRow, Fit, Style};

    let row = ButtonRow { height: 32.0, spacing: 6.0, limit: 3, padding: 7.0, minimum_padding: 6.0 };
    let mut measured = Vec::new();
    let packed = row.pack(
        4,
        Alignment::Right,
        200.0,
        true,
        |i| Style { is_link: i == 1, badge_reserve: 0.0 },
        |i, _, inset| {
            measured.push((i, inset));
            Fit { attachment: i, width: [20.0, 30.0, 50.0, 20.0][i], truncated: i < 2 }
        },
    );
    assert_eq!(measured, [(0, 7.0), (0, 6.0), (1, 0.0), (2, 7.0), (3, 7.0)]);
    assert_eq!(packed.attachments, [0, 1, 2, 3]);
    assert_eq!(packed.frames.iter().map(|f| f.x).collect::<Vec<_>>(), [92.0, 56.0, 0.0, 0.0]);
    assert_eq!(packed.frames[3].y, 38.0);
    assert_eq!(packed.total_height, 70.0);
}

#[test]
fn the_next_row_can_win_at_a_shared_edge() {
    use telegram_editor_geometry::{Frame, nearest_index};

    let frame = |y| Frame { x: 2.0, y, width: 20.0, height: 12.0 };
    assert_eq!(nearest_index(5.0, 12.0, &[frame(0.0), frame(12.0)]), Some(1));
    assert_eq!(nearest_index(5.0, 15.0, &[frame(0.0), frame(18.0)]), Some(0));
    assert_eq!(nearest_index(5.0, 9.0, &[frame(0.0), frame(8.0)]), Some(0));
    assert_eq!(nearest_index(5.0, 0.0, &[]), None);
}
