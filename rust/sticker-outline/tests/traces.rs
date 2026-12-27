//! The expected points were checked against the Swift source by `compare.py`.

use telegram_sticker_outline::{Point, trace};

fn picture(rows: &[&str]) -> Vec<u8> {
    rows.iter().flat_map(|row| row.bytes()).flat_map(|byte| [0, 0, 0, if byte == b'#' { 255 } else { 0 }]).collect()
}

fn points(pairs: &[(f64, f64)]) -> Option<Vec<Point>> {
    Some(pairs.iter().map(|&(x, y)| Point { x, y }).collect())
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
