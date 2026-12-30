#![forbid(unsafe_code)]

use telegram_news_avatars::{Avatar, Pinned, Placement, Row, rebuild};

fn row(channel: i64, height: f64, [gallery_top, gallery_height, gallery_offset]: [f64; 3]) -> Row {
    Row {
        height,
        channel: Some(channel),
        gallery_top,
        gallery_height,
        gallery_offset,
    }
}

fn place(rows: &[(i64, f64)], viewport_top: f64, inset: f64) -> Placement {
    let rows: Vec<_> = rows
        .iter()
        .map(|&(channel, height)| row(channel, height, [0.0; 3]))
        .collect();
    rebuild(&rows, viewport_top, inset, 700.0)
}

const RUN: [(i64, f64); 3] = [(1, 200.0), (1, 300.0), (1, 100.0)];
const HIDDEN: Option<Avatar> = Some(Avatar::Hidden);

#[test]
fn the_first_post_draws_the_avatar_until_the_viewport_reaches_it() {
    let placement = place(&RUN, 0.0, 50.0);
    assert_eq!(placement.rows, [Some(Avatar::Own(0.0)), HIDDEN, HIDDEN]);
    assert!(placement.pinned.is_empty());
}

#[test]
fn the_avatar_sticks_under_the_inset_while_the_run_scrolls() {
    let pinned = place(&RUN, 1.0, 50.0);
    assert_eq!(pinned.rows, [HIDDEN; 3]);
    let avatar = Pinned {
        first: 0,
        owner: 0,
        x: 0.0,
        y: 62.0,
    };
    assert_eq!(pinned.pinned, [avatar]);
    assert_eq!(place(&RUN, 539.0, 50.0).pinned.len(), 1);
}

#[test]
fn the_last_post_carries_the_avatar_out_of_the_run() {
    let ended = place(&RUN, 540.0, 50.0);
    assert_eq!(ended.rows, [HIDDEN, HIDDEN, Some(Avatar::End(0.0))]);
    assert!(ended.pinned.is_empty());
}

#[test]
fn the_pinned_avatar_names_the_row_under_it() {
    let pinned = place(&RUN[..2], 250.0, 0.0).pinned;
    let avatar = Pinned {
        first: 0,
        owner: 1,
        x: 0.0,
        y: 12.0,
    };
    assert_eq!(pinned, [avatar]);
}

#[test]
fn each_run_has_its_own_avatar() {
    let placement = place(&[(1, 200.0), (2, 200.0)], 150.0, 0.0);
    assert!(matches!(placement.rows[0], Some(Avatar::End(_))));
    assert!(matches!(placement.rows[1], Some(Avatar::Own(_))));
}

#[test]
fn a_scrolled_gallery_under_the_avatar_shifts_it_left_up_to_sixty_points() {
    let place = |offset, viewport_top| {
        let rows = [row(1, 400.0, [150.0, 270.0, offset])];
        rebuild(&rows, viewport_top, 0.0, 700.0)
    };
    let shifted = Pinned {
        first: 0,
        owner: 0,
        x: -30.0,
        y: 12.0,
    };
    assert_eq!(place(30.0, 140.0).pinned, [shifted]);
    assert_eq!(place(200.0, 140.0).pinned[0].x, -60.0);
    assert_eq!(place(200.0, 0.0).rows, [Some(Avatar::Own(0.0))]);
}
