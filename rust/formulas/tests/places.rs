use std::ops::Range;

use telegram_formulas::*;

type At = [f64; 2];

#[derive(Debug, PartialEq)]
enum Mark {
    Text(String, f64, At, At),
    Sign(Vec<(u16, f64)>, f64, f64, At),
    Line(At, At, f64, bool),
}

fn rounded(value: f64) -> f64 {
    (value * 10_000.0).round() / 10_000.0 + 0.0
}

fn at(point: Point) -> At {
    [rounded(point.x), rounded(point.y)]
}

fn font() -> Font {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath/Sources/SwiftMath/Resources");
    Font::read(&std::fs::read(format!("{folder}/latinmodern-math.otf")).unwrap()).unwrap()
}

fn within(range: &Range<u32>) -> Range<usize> {
    range.start as usize..range.end as usize
}

fn drawn(latex: &str) -> (Vec<Mark>, At) {
    let layout = render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let drawing = layout.drawing.unwrap_or_else(|| panic!("{latex}"));
    let mut places = drawing.text_places.iter();
    let mark = |shape: &Shape| match shape {
        Shape::Text { text, size, .. } => {
            let place = places.next().unwrap();
            Mark::Text(layout.text[within(text)].into(), *size, at(place.in_list), at(place.list))
        }
        Shape::Sign { pieces, size, stretch, at: point } => {
            let pieces = layout.pieces[within(pieces)].iter().map(|piece| (piece.glyph, rounded(piece.up.into())));
            Mark::Sign(pieces.collect(), *size, *stretch, at(*point))
        }
        Shape::Line { from, to, thickness, has_round_ends } => {
            Mark::Line(at(*from), at(*to), rounded(*thickness), *has_round_ends)
        }
    };
    (drawing.shapes.iter().map(mark).collect(), drawing.canvas)
}

fn text(text: &str, size: f64, place: At) -> Mark {
    Mark::Text(text.into(), size, [0.0; 2], place)
}

fn sign(glyph: u16, place: At) -> Mark {
    Mark::Sign(vec![(glyph, 0.0)], 20.0, 1.0, place)
}

fn line(from: At, to: At) -> Mark {
    Mark::Line(from, to, 0.8, false)
}

type Sign = (Vec<(u16, f64)>, f64, At);

fn signs(latex: &str) -> Vec<Sign> {
    let sign = |mark| match mark {
        Mark::Sign(pieces, _, stretch, place) => Some((pieces, stretch, place)),
        _ => None,
    };
    drawn(latex).0.into_iter().filter_map(sign).collect()
}

#[test]
fn a_box_insets_the_fraction_and_paints_its_border_last() {
    let marks = vec![
        text("1", 20.0, [0.0, 20.96]),
        text("2", 20.0, [21.8, 34.5]),
        text("34", 20.0, [16.8, 7.24]),
        line([16.8, 25.96], [36.8, 25.96]),
        line([10.4, 0.4], [43.2, 0.4]),
        line([43.2, 0.4], [43.2, 54.22]),
        line([43.2, 54.22], [10.4, 54.22]),
        line([10.4, 54.22], [10.4, 0.4]),
    ];
    assert_eq!(drawn(r"1\boxed{\frac{2}{34}}"), (marks, [44.0, 55.0]));
}

#[test]
fn a_stack_without_a_rule_has_no_bar() {
    let marks = vec![text("1", 20.0, [0.0, 27.26]), text("2", 20.0, [0.0, 0.0])];
    assert_eq!(drawn(r"1 \atop 2"), (marks, [10.0, 41.0]));
}

#[test]
fn scripts_use_the_smaller_size_at_the_right_edge() {
    let marks = vec![text("1", 20.0, [0.0, 5.572]), text("2", 14.0, [10.0, 12.832]), text("3", 14.0, [10.0, 0.308])];
    assert_eq!(drawn("1^2_3"), (marks, [17.0, 23.0]));
}

#[test]
fn an_integral_offsets_only_the_upper_script_and_leaves_space_before_the_next_letter() {
    let marks = vec![
        sign(2297, [0.0, 20.328]),
        text("1", 14.0, [19.98, 44.048]),
        text("0", 14.0, [8.16, 0.308]),
        Mark::Text("\u{1D465}".into(), 20.0, [28.1, 0.0], [0.0, 20.328]),
    ];
    assert_eq!(drawn(r"\int_0^1x"), (marks, [40.0, 54.0]));
}

#[test]
fn nested_scripts_in_both_limits_scale_down_to_six_points() {
    let size = |mark| match mark {
        Mark::Text(_, size, ..) => Some(size),
        _ => None,
    };
    let sizes: Vec<_> = drawn(r"\sum^{1^{2^3}}_{4_5}").0.into_iter().filter_map(size).collect();
    assert_eq!(sizes, [14.0, 7.0, 6.0, 14.0, 7.0]);
}

#[test]
fn limits_are_centered_and_painted_before_the_operator() {
    let marks = vec![text("1", 14.0, [10.94, 44.664]), text("2", 14.0, [10.94, 0.0]), sign(2308, [0.0, 21.664])];
    assert_eq!(drawn(r"\sum^1_2"), (marks, [29.0, 54.0]));
}

#[test]
fn an_underline_is_below_its_content() {
    let marks = vec![text("1", 20.0, [0.0, 4.0]), line([0.0, 1.6], [10.0, 1.6])];
    assert_eq!(drawn(r"\underline{1}"), (marks, [10.0, 18.0]));
}

#[test]
fn a_vector_stays_short_while_arrows_stretch_in_their_own_direction() {
    for (command, glyph) in [("overleftarrow", 1189), ("overrightarrow", 1192), ("overleftrightarrow", 1219)] {
        let signs = signs(&format!("\\{command}{{123456}}"));
        let glyphs: Vec<_> = signs.iter().map(|sign| (sign.0[0].0, sign.1 > 1.0)).collect();
        assert_eq!(glyphs, [(glyph, false), (glyph + 1, true), (glyph + 2, false)], "{command}");
        assert!(signs[0].2[0] <= 0.0, "{command}");
    }
    let vector = signs(r"\vec{123456}");
    assert_eq!((vector.len(), vector[0].0[0].0), (1, 1147));
    assert!(vector[0].1 <= 1.0 && vector[0].2[0] > 0.0);
}

#[test]
fn only_wide_hats_and_tildes_stretch_over_long_bases() {
    for (command, glyph, advance, x) in [("hat", 1620, 1.896, 11.04), ("tilde", 1622, 1.915, 10.85)] {
        let latex = ["", "wide"].map(|wide| format!("\\{wide}{command}{{123456}}"));
        let [regular, wide] = latex.each_ref().map(|latex| signs(latex).pop().unwrap());
        let width = drawn(&latex[1]).1[0];
        assert_eq!((regular.0, regular.1, regular.2[0]), (vec![(glyph, 0.0)], 1.0, x), "{command}");
        assert_eq!((&wide.0, wide.2[0]), (&vec![(glyph, 0.0)], 0.0), "{command}");
        assert!((wide.1 * advance * 20.0 - width).abs() <= 0.0001, "{command} {}", wide.1);
    }
}

#[test]
fn a_brace_taller_than_every_sign_is_assembled_from_its_parts() {
    let braces: [(&[u16], &[f64], f64); 3] = [
        (&[1793], &[0.0], 25.66),
        (&[1795, 1796, 1797, 1796, 1798], &[0.0, 12.6, 25.16, 52.76, 65.32], 2.5),
        (
            &[1795, 1796, 1796, 1796, 1797, 1796, 1796, 1796, 1798],
            &[0.0, 13.06, 18.6, 24.14, 37.16, 65.22, 70.76, 76.3, 89.32],
            2.5,
        ),
    ];
    for (rows, (glyphs, places, up)) in (3..).zip(braces) {
        let column = vec!["1"; rows].join(r"\\");
        let pieces = glyphs.iter().copied().zip(places.iter().copied()).collect();
        let mut marks = vec![Mark::Sign(pieces, 20.0, 1.0, [0.0, up])];
        marks.extend((0..rows).rev().map(|row| text("1", 20.0, [20.2622, 24.0 * row as f64])));
        let found = drawn(&format!(r"\left\{{\begin{{matrix}}{column}\end{{matrix}}\right.")).0;
        assert_eq!(found, marks, "{rows}");
    }
}

#[test]
fn sized_delimiters_have_their_own_glyphs() {
    let latex = r"\big(\Bigl[\biggm|\Biggr)";
    assert!(read_for_authoring(latex).is_some());
    let glyphs: Vec<_> = signs(latex).into_iter().map(|sign| sign.0).collect();
    assert_eq!(glyphs, [1645, 1695, 1968, 1756].map(|glyph| vec![(glyph, 0.0)]));
}

#[test]
fn italic_overhang_extends_the_drawing_but_not_the_advance() {
    let width = render("f", &font(), 20.0, Mode::Display, &[]).unwrap().drawing.unwrap().width;
    assert_eq!(rounded(width), 11.04);
    let (marks, _) = drawn("f+1");
    let Mark::Text(plus, _, [x, _], _) = &marks[1] else { panic!("{marks:?}") };
    assert_eq!((plus.as_str(), *x), ("+", rounded(9.8 + 40.0 / 9.0)));
}

#[test]
fn centered_limits_keep_the_accent_aligned_with_the_operator() {
    let signs = signs(r"\hat{\sum_i}");
    let [.., operator, hat] = signs.as_slice() else { panic!("{signs:?}") };
    assert_eq!(rounded(hat.2[0] - operator.2[0]), -2.64);
}

#[test]
fn fraction_bar_spans_the_wider_part_on_the_axis() {
    let marks = vec![
        text("1", 20.0, [0.0, 14.16]),
        text("2", 20.0, [15.0, 27.7]),
        text("34", 20.0, [10.0, 0.44]),
        line([10.0, 19.16], [30.0, 19.16]),
    ];
    assert_eq!(drawn(r"1\frac{2}{34}"), (marks, [30.0, 42.0]));
}

#[test]
fn text_keeps_its_place_in_its_list_apart_from_the_lists_origin() {
    let gap = 40.0 / 9.0;
    let marks = vec![
        text("1", 20.0, [0.0, 27.7]),
        Mark::Text("+".into(), 20.0, [rounded(10.0 + gap), 0.0], [0.0, 27.7]),
        Mark::Text("2".into(), 20.0, [rounded(25.56 + 2.0 * gap), 0.0], [0.0, 27.7]),
        text("3", 20.0, [rounded(12.78 + gap), 0.44]),
        line([0.0, 19.16], [rounded(35.56 + 2.0 * gap), 19.16]),
    ];
    assert_eq!(drawn(r"\frac{1+2}{3}"), (marks, [45.0, 42.0]));
}

#[test]
fn radical_bar_starts_at_the_sign_and_has_a_round_cap() {
    let marks = vec![
        text("1", 20.0, [16.66, 1.46]),
        text("3", 10.0, [6.12, 12.188]),
        sign(2311, [0.0, 19.2]),
        Mark::Line([16.66, 19.6], [26.66, 19.6], 0.8, true),
    ];
    assert_eq!(drawn(r"\sqrt[3]{1}"), (marks, [27.0, 21.0]));
}

#[test]
fn stretched_accent_follows_its_content() {
    let marks = vec![
        text("1", 20.0, [0.0, 0.44]),
        text("234", 20.0, [10.0, 0.44]),
        sign(1192, [10.0, 16.58]),
        Mark::Sign(vec![(1193, 0.0)], 20.0, 1.7226, [19.195, 16.58]),
        sign(1194, [29.86, 16.58]),
    ];
    let (mut found, canvas) = drawn(r"1\overrightarrow{234}");
    if let Mark::Sign(_, _, stretch, _) = &mut found[3] {
        *stretch = rounded(*stretch);
    }
    assert_eq!((found, canvas), (marks, [40.0, 27.0]));
}

#[test]
fn tall_delimiter_is_assembled_from_its_parts() {
    let column = rounded(17.5 + 20.0 / 9.0);
    let whole = vec![
        sign(1777, [0.0, 25.88]),
        text("1", 20.0, [column, 48.44]),
        text("2", 20.0, [column, 24.44]),
        text("3", 20.0, [column, 0.44]),
    ];
    assert_eq!(drawn(r"\left(\begin{matrix}1\\2\\3\end{matrix}\right."), (whole, [30.0, 62.0]));
    let pieces = vec![(1781, 0.0), (1782, 29.024), (1782, 33.128), (1782, 37.232), (1782, 41.336), (1783, 50.42)];
    let assembled = vec![
        Mark::Sign(pieces, 20.0, 1.0, [0.0, 2.5]),
        text("1", 20.0, [column, 72.0]),
        text("2", 20.0, [column, 48.0]),
        text("3", 20.0, [column, 24.0]),
        text("4", 20.0, [column, 0.0]),
    ];
    assert_eq!(drawn(r"\left(\begin{matrix}1\\2\\3\\4\end{matrix}\right."), (assembled, [30.0, 86.0]));
}
