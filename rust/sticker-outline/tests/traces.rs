//! The expected points were checked against the Swift source by `compare.py`.

use telegram_sticker_outline::{Point, trace};

fn picture(rows: &[&str]) -> Vec<u8> {
    rows.iter().flat_map(|row| row.bytes()).flat_map(|byte| [0, 0, 0, if byte == b'#' { 255 } else { 0 }]).collect()
}

fn points(pairs: &[(f64, f64)]) -> Option<Vec<Point>> {
    Some(pairs.iter().map(|&(x, y)| Point { x, y }).collect())
}

fn wallet_outline(side: usize, alpha: impl Fn(usize, usize) -> u8) -> Option<Vec<Point>> {
    let mut bytes = vec![0];
    for y in 0..side {
        for x in 0..side {
            bytes.extend([0, 0, 0, alpha(x, y)]);
        }
    }
    trace(&bytes[1..], side)
}

#[test]
fn wallet_top_left_origin_and_translucent_edges() {
    let path = wallet_outline(8, |x, y| if (2..6).contains(&x) && y < 2 { 80 } else { 12 });
    assert_eq!(path, points(&[(0.75, 0.0), (0.75, 0.25), (0.25, 0.25), (0.25, 0.0)]));
}

#[test]
fn wallet_outer_bounds_win_over_holes_and_separate_islands() {
    let path = wallet_outline(16, |x, y| {
        let island = x < 7 && y < 7;
        let ring = x >= 8 && (x == 8 || x == 15 || y == 0 || y == 15);
        if island || ring { 255 } else { 0 }
    });
    assert_eq!(path, points(&[(1.0, 0.0), (1.0, 1.0), (0.5, 1.0), (0.5, 0.0)]));
}

#[test]
fn wallet_diagonal_contact_does_not_join_components() {
    let path = wallet_outline(8, |x, y| if (x < 3 && y < 3) || (x >= 3 && y >= 3) { 255 } else { 0 });
    assert_eq!(path, points(&[(1.0, 0.375), (1.0, 1.0), (0.375, 1.0), (0.375, 0.375)]));
}

#[test]
fn wallet_keeps_concavity_and_simplifies_diagonal_steps() {
    let path = wallet_outline(256, |x, y| if x <= y && (x < 64 || y >= 192) { 255 } else { 0 }).unwrap();
    assert!(path.contains(&Point { x: 0.25, y: 0.75 }));
    assert!(path.len() < 16);
    assert!(path.iter().all(|p| (0.0..=1.0).contains(&p.x) && (0.0..=1.0).contains(&p.y)));
}

#[test]
fn wallet_malformed_and_empty_masks() {
    assert_eq!(trace(&[], isize::MAX as usize), None);
    assert_eq!(trace(&[0; 15], 2), None);
    assert_eq!(wallet_outline(8, |_, _| 0), None);
    assert_eq!(wallet_outline(1, |_, _| 255).unwrap().len(), 4);
}

#[test]
fn a_square_gives_its_corners() {
    let square = picture(&["....", ".##.", ".##.", "...."]);
    let corners = [(0.75, 0.25), (0.75, 0.75), (0.25, 0.75), (0.25, 0.25)];
    assert_eq!(trace(&square, 4), points(&corners));
}

#[test]
fn the_larger_shape_wins_and_a_hole_is_left_out() {
    let ring = picture(&["#....", "..###", "..#.#", "..###", "....."]);
    let corners = [(1.0, 0.2), (1.0, 0.8), (0.4, 0.8), (0.4, 0.2)];
    assert_eq!(trace(&ring, 5), points(&corners));
}

#[test]
fn refuses_what_swift_refuses() {
    assert_eq!(trace(&[], 0), None);
    assert_eq!(trace(&[], usize::MAX), None);
    assert_eq!(trace(&[0; 15], 2), None);
    assert_eq!(trace(&[0; 16], 2), None);
}

#[test]
fn the_largest_pictures_are_traced() {
    for side in [1, 255, 256] {
        let checkers: Vec<u8> =
            (0..side * side).flat_map(|at| [0, 0, 0, 255 * ((at % side + at / side) % 2) as u8]).collect();
        trace(&checkers, side);
        assert!(trace(&vec![255; side * side * 4], side).is_some());
    }
}

#[test]
fn diagonal_squares_at_the_alpha_threshold_keep_the_first_outline() {
    let alpha = [127, 64, 63, 63, 64, 64, 63, 63, 63, 63, 64, 64, 63, 63, 64, 64];
    let rgba: Vec<u8> = alpha.into_iter().flat_map(|a| [255, 0, 0, a]).collect();
    let corners = [(0.5, 0.0), (0.5, 0.5), (0.0, 0.5), (0.0, 0.0)];
    assert_eq!(trace(&rgba, 4), points(&corners));
}

#[test]
fn the_only_pixel_can_start_on_either_side_of_a_block_or_in_the_tail() {
    for (x, y) in [(14, 1), (15, 1), (15, 15)] {
        let mut rgba = vec![0; 16 * 16 * 4];
        rgba[4 * (y * 16 + x) + 3] = 255;
        let (left, top) = (x as f64 / 16.0, y as f64 / 16.0);
        let (right, bottom) = (left + 1.0 / 16.0, top + 1.0 / 16.0);
        assert_eq!(trace(&rgba, 16), points(&[(right, top), (right, bottom), (left, bottom), (left, top)]));
    }
}
