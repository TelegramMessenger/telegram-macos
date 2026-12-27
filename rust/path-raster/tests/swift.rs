mod cases;

use cases::{Case, Digest, KINDS, angles};
use path_raster::Contours;

fn compare(kind: &str, answers: &str, recorded: usize, skips: impl Fn(u64) -> bool) {
    let (_, answer) = KINDS.iter().find(|(name, _)| *name == kind).expect("a kind of cases");
    assert_eq!(answers.split_whitespace().count(), recorded, "{kind}: recorded answers");
    let cases = answers.split_whitespace().zip(0..).filter(|(_, seed)| !skips(*seed));
    let results: Vec<(u64, bool)> = cases.map(|(expected, seed)| (seed, answer(seed) == expected)).collect();
    let wrong: Vec<u64> = results.iter().filter(|(_, is_same)| !is_same).map(|(seed, _)| *seed).collect();
    assert!(results.len() >= 160, "{kind}: only {} cases", results.len());
    assert!(wrong.is_empty(), "{kind}: {} of {} cases differ from Swift: {wrong:?}", wrong.len(), results.len());
}

#[test]
fn shapes_and_strokes_are_the_same_as_in_swift() {
    let (recorded, answers) = include_str!("answers/shapes.txt").split_once('\n').expect("the angles, then the cases");
    let has_same_sine = recorded.trim() == angles();
    if !has_same_sine {
        println!("the sine of this system differs from the recorded one, cases with arcs are left to the next test");
    }
    compare("shapes", answers, 3000, |seed| !has_same_sine && Case::new(seed).has_arcs);
}

#[test]
fn crowds_narrow_pictures_and_clipped_shapes_are_the_same_as_in_swift() {
    compare("crowds", include_str!("answers/crowds.txt"), 1000, |_| false);
}

#[test]
fn whole_answers_with_arcs_are_the_same_up_to_the_sine_of_the_system() {
    let mut cases = 0;
    for text in include_str!("answers/whole.txt").split("case ").skip(1) {
        let mut rows = text.lines();
        let case = Case::new(rows.next().and_then(|seed| seed.trim().parse().ok()).expect("a seed"));
        let contours = case.contours(&mut Digest::default());
        let coverage = case.covers(&contours, &mut Digest::default());
        let mut pieces = Contours::new();
        let mut covers = vec![0.0; case.width * case.height];
        for row in rows {
            let mut words = row.split_whitespace();
            let kind = words.next();
            let numbers: Vec<f64> = words.map(|word| word.parse().expect("a number")).collect();
            if kind == Some("piece") {
                pieces.push(numbers.as_chunks().0.iter().copied());
            } else {
                let start = numbers[0] as usize * case.width + numbers[1] as usize;
                covers[start..start + numbers.len() - 3].copy_from_slice(&numbers[3..]);
            }
        }
        assert_eq!(contours.len(), pieces.len());
        for (piece, expected) in contours.iter().zip(pieces.iter()) {
            assert_eq!(piece.len(), expected.len());
            let is_near = |a: f64, b: f64| (a - b).abs() <= 1e-9 * b.abs().max(1.0);
            assert!(piece.iter().zip(expected).all(|(a, b)| is_near(a[0], b[0]) && is_near(a[1], b[1])));
        }
        assert!(coverage.iter().zip(&covers).all(|(cover, expected)| (f64::from(*cover) - expected).abs() < 1e-5));
        cases += 1;
    }
    assert_eq!(cases, 16);
}

#[test]
fn letters_of_real_fonts_are_the_same_as_in_swift() {
    compare("letters", include_str!("answers/letters.txt"), 192, |_| false);
}

#[test]
fn damaged_letters_and_character_maps_are_the_same_as_in_swift() {
    compare("damaged", include_str!("answers/damaged.txt"), 2000, |_| false);
}

#[test]
fn compact_fonts_are_the_same_as_in_swift() {
    compare("compact", include_str!("answers/compact.txt"), 1000, |_| false);
}

#[test]
fn blend_modes_are_the_same_as_in_swift() {
    compare("blends", include_str!("answers/blends.txt"), 320, |_| false);
}

#[test]
fn missing_curve_flags_match_the_default_swift_line() {
    use path_raster::{Cap, Join, Line, Stroke};

    let stroke = Stroke::new(2.0, 10.0, Cap::Butt, Join::Bevel, 0.1);
    let mut expected = Contours::new();
    expected.push([[0.0, -1.0], [1.0, -1.0], [1.0, 1.0], [0.0, 1.0]]);
    expected.push([[1.0, 0.0], [1.0, -1.0], [2.0, 0.0]]);
    expected.push([[2.0, 0.0], [2.0, 1.0], [0.0, 1.0], [0.0, 0.0]]);
    for points in [&[[0.0, 0.0], [1.0, 0.0], [1.0, 1.0]][..], &[[0.0, 0.0], [1.0, 0.0], [1.0, 0.0], [1.0, 1.0]]] {
        for inside_curve in [&[][..], &[false], &[false; 4]] {
            let mut out = Contours::new();
            let line = Line { points, inside_curve, is_closed: false };
            assert_eq!(stroke.outline(line, 100, &mut out), 11);
            assert_eq!(out, expected);
        }
    }
}
