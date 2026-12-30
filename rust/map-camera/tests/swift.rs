mod common;

use telegram_map_camera::{Camera, Size};

const REL: f64 = 1e-6;

fn word(text: &str) -> Option<f64> {
    match text {
        "nan" => Some(f64::NAN),
        "-" => None,
        _ => Some(f64::from_bits(u64::from_str_radix(text, 16).expect("bits"))),
    }
}

fn equal(a: f64, b: f64) -> bool {
    if a.is_nan() && b.is_nan() {
        return true;
    }
    if a.to_bits() == b.to_bits() {
        return true;
    }
    if a.is_nan() || b.is_nan() || a.is_infinite() || b.is_infinite() {
        return false;
    }
    a != 0.0 && b != 0.0 && (a - b).abs() <= REL * a.abs().max(b.abs())
}

fn is_tile_id(text: &str) -> bool {
    !text.is_empty() && text.len() <= 6 && text.bytes().all(|byte| byte.is_ascii_digit())
}

fn compare_case(case: &str, expected: &str) -> Result<(), String> {
    let answers = common::answer(case);
    let left: Vec<&str> = answers.split(' ').filter(|group| !group.is_empty()).collect();
    let right: Vec<&str> = expected.split(' ').filter(|group| !group.is_empty()).collect();
    if left.len() != right.len() {
        return Err(format!("{case}: {} answer groups, {} recorded", left.len(), right.len()));
    }
    for (group, (&a_group, &e_group)) in left.iter().zip(&right).enumerate() {
        let a_tokens: Vec<&str> = a_group.split(',').collect();
        let e_tokens: Vec<&str> = e_group.split(',').collect();
        if a_tokens.len() != e_tokens.len() {
            return Err(format!("{case}: group {group} has {} and {} tokens", a_tokens.len(), e_tokens.len()));
        }
        if a_tokens.len() == 7 && a_tokens[..3].iter().all(|token| is_tile_id(token)) && e_tokens[..3].iter().all(|token| is_tile_id(token)) {
            for (position, (&a, &e)) in a_tokens.iter().zip(&e_tokens).enumerate() {
                if position < 3 {
                    if a != e {
                        return Err(format!("{case}: tile {position} {a} and {e}"));
                    }
                } else {
                    let (Some(a), Some(e)) = (word(a), word(e)) else {
                        return Err(format!("{case}: tile frame {position}"));
                    };
                    if !equal(a, e) {
                        return Err(format!("{case}: tile frame {position} {:016x} and {:016x}", a.to_bits(), e.to_bits()));
                    }
                }
            }
        } else {
            for (position, (&a, &e)) in a_tokens.iter().zip(&e_tokens).enumerate() {
                match (word(a), word(e)) {
                    (None, None) => {}
                    (Some(a), Some(e)) => {
                        if !equal(a, e) {
                            return Err(format!("{case}: group {group} value {position} {:016x} and {:016x}", a.to_bits(), e.to_bits()));
                        }
                    }
                    _ => return Err(format!("{case}: group {group}: only one side has a value")),
                }
            }
        }
    }
    Ok(())
}

#[test]
fn answers_recorded_from_the_swift_of_the_app() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once(" => ").expect("a case and its answer");
        if let Err(detail) = compare_case(case, expected) {
            panic!("{detail}");
        }
        count += 1;
    }
    assert!(count >= 100);
}

#[test]
fn the_tolerance_keeps_infinities_and_zero_exact() {
    assert!(equal(1.0, 1.0));
    assert!(equal(1.0, 1.0 + 1e-10));
    assert!(!equal(1.0, 1.0 + 1e-4));
    assert!(!equal(1.0, f64::INFINITY));
    assert!(!equal(f64::INFINITY, -f64::INFINITY));
    assert!(equal(f64::INFINITY, f64::INFINITY));
    assert!(equal(-f64::INFINITY, -f64::INFINITY));
    assert!(!equal(-0.0, 0.0));
    assert!(equal(0.0, 0.0));
    assert!(equal(-0.0, -0.0));
    assert!(!equal(f64::NAN, 1.0));
    assert!(equal(f64::NAN, f64::NAN));
}

#[test]
fn numbers_that_name_no_tiles_give_none() {
    let size = Size { width: f64::INFINITY, height: 100.0 };
    assert!(Camera::default().tiles(size).is_empty());
    let size = Size { width: 100.0, height: 100.0 };
    for camera in [Camera { x: f64::NAN, y: 0.5, zoom: 3.0 }, Camera { x: 1e300, y: 0.5, zoom: 3.0 }] {
        assert!(camera.tiles(size).is_empty());
    }
    assert!(Camera::default().tiles(Size { width: 1e12, height: 1e12 }).is_empty());
    for width in [1e9, 1e12] {
        assert!(Camera::default().tiles(Size { width, height: 1.0 }).is_empty());
    }
}

#[test]
fn equal_distances_keep_row_order_across_the_date_line() {
    let camera = Camera { x: 0.0, y: 0.5, zoom: 3.0 };
    for side in [512.0, 1024.0, 1536.0] {
        let tiles = camera.tiles(Size { width: side, height: side });
        assert_eq!(tiles.len(), (side / 256.0).powi(2) as usize);
        let nearest = tiles[..4].iter().map(|t| (t.x, t.y)).collect::<Vec<_>>();
        assert_eq!(nearest, [(7, 3), (0, 3), (7, 4), (0, 4)]);
        assert_eq!(tiles[0].origin.x, side / 2.0 - 256.0);
        assert_eq!(tiles[1].origin.x, side / 2.0);
    }
}

#[test]
fn clipped_rows_keep_the_tile_limit() {
    let size = Size { width: 256_000_256.0, height: f64::MIN_POSITIVE };
    assert!(Camera { x: 0.0, y: -1.0, zoom: 0.0 }.tiles(size).is_empty());
}
