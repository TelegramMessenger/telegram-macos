#[path = "../corpus/mod.rs"]
mod corpus;
mod drawing;
mod shapes;

use telegram_formulas::*;

const ANSWERS: &[u8] = include_bytes!("../layout.hashes");
const SAMPLES: &str = include_str!("../layout.txt");

fn laid_out(latex: &str, size: f64) -> Layout {
    render(latex, &drawing::font(), size, Mode::Display, &[]).unwrap()
}

fn foreign_texts(latex: &str) -> Vec<String> {
    let layout = laid_out(latex, 20.0);
    layout
        .foreign
        .iter()
        .map(|foreign| layout.text[foreign.text.start as usize..foreign.text.end as usize].into())
        .collect()
}

#[test]
fn every_formula_is_laid_out_as_recorded() {
    let font = drawing::font();
    let cases = shapes::laid_out();
    assert_eq!(cases.len() * 4, ANSWERS.len());
    let different: Vec<_> = cases
        .iter()
        .zip(ANSWERS.as_chunks::<4>().0)
        .filter(|(case, answer)| (corpus::fingerprint(&drawing::layout(&font, case)) as u32).to_le_bytes() != **answer)
        .map(|(case, _)| case.chars().take(200).collect::<String>())
        .collect();
    assert!(different.is_empty(), "{} different, first: {:#?}", different.len(), &different[..different.len().min(5)]);
}

#[test]
fn samples_are_laid_out_as_recorded() {
    let font = drawing::font();
    let mut lines = SAMPLES.lines();
    let mut count = 0;
    while let (Some(latex), Some(answer)) = (lines.next(), lines.next()) {
        assert_eq!(String::from_utf8(drawing::layout(&font, latex)).unwrap(), answer, "{latex}");
        count += 1;
    }
    assert!(count > 20);
}

#[test]
fn a_pasted_pi_is_drawn_like_the_latex_command() {
    let actual = laid_out("A=πr^2", 20.0);
    let expected = laid_out(r"A=\pi r^2", 20.0);
    assert_eq!(actual.letters, expected.letters);
    assert_eq!(actual.drawing.unwrap().width, expected.drawing.unwrap().width);
}

#[test]
fn a_pasted_capital_omega_keeps_its_formula_glyph() {
    let actual = laid_out("Ω=2x", 20.0);
    let expected = laid_out(r"\Omega=2x", 20.0);
    assert_eq!(actual.letters, expected.letters);
    assert_eq!(actual.drawing.unwrap().width, expected.drawing.unwrap().width);
}

#[test]
fn pasted_maths_signs_are_drawn_as_their_commands() {
    for (pasted, typed) in [
        ("x−1", "x-1"),
        ("a×b≤c≠d", r"a\times b\leq c\neq d"),
        ("x→∞, y±1", r"x\rightarrow\infty, y\pm1"),
        ("∑_{i} ∫_0 √2", r"\sum_{i} \int_0 \surd2"),
        ("∂f/∂x", r"\partial f/\partial x"),
        ("a·b", r"a\cdot b"),
    ] {
        let actual = laid_out(pasted, 20.0).drawing.unwrap();
        let expected = laid_out(typed, 20.0).drawing.unwrap();
        assert_eq!(actual.shapes.len(), expected.shapes.len(), "{pasted}");
        assert_eq!(actual.width, expected.width, "{pasted}");
    }
    for (pasted, without) in [("x²+y³", "x+y"), ("H₂O", "HO"), ("½a", "a")] {
        let width = |latex| laid_out(latex, 20.0).drawing.unwrap().width;
        assert!(width(pasted) > width(without), "{pasted}");
    }
}

#[test]
fn a_fraction_is_two_texts_and_a_line() {
    let layout = laid_out("\\frac{1}{x}", 20.0);
    let drawing = layout.drawing.unwrap();
    let texts = drawing.shapes[..2].iter().map(|shape| match shape {
        Shape::Text { text, at, .. } => (&layout.text[text.start as usize..text.end as usize], at.y),
        shape => panic!("{shape:?}"),
    });
    let [(above, top), (below, bottom)] = [0, 1].map(|index| texts.clone().nth(index).unwrap());
    assert_eq!((above, below), ("1", "\u{1D465}"));
    let [Shape::Line { from, to, has_round_ends: false, .. }] = drawing.shapes[2..] else { panic!("{drawing:?}") };
    assert!(top > from.y && from.y > bottom);
    assert_eq!((from.x, from.y, to.x), (0.0, to.y, drawing.width));
    assert_eq!(drawing.canvas, [drawing.width.ceil(), (drawing.ascent + drawing.descent).ceil()]);
}

#[test]
fn sizes_of_foreign_letters_come_from_outside() {
    let font = drawing::font();
    let formula = "\\text{\u{436}}+e\u{301}+a";
    let first = render(formula, &font, 20.0, Mode::Display, &[]).unwrap();
    let texts: Vec<_> = first
        .foreign
        .iter()
        .map(|foreign| &first.text[foreign.text.start as usize..foreign.text.end as usize])
        .collect();
    assert_eq!(texts, ["\u{436}"]);
    assert_eq!(foreign_texts("\\text{if x}"), [""; 0]);
    assert_eq!(
        foreign_texts("\\text{\u{5E9}\u{5DC}\u{5D5}\u{5DD} 25 abc}+\\text{a}"),
        ["\u{5E9}\u{5DC}\u{5D5}\u{5DD} 25 abc"]
    );
    let bounds = Bounds { x: 0.0, y: -30.0, width: 50.0, height: 70.0 };
    let sizes = [TextSize { advance: 100.0, bounds }];
    let second = render(formula, &font, 20.0, Mode::Display, &sizes).unwrap();
    let (first, second) = (first.drawing.unwrap(), second.drawing.unwrap());
    assert_eq!((second.ascent, second.descent), (40.0, 30.0));
    assert!(second.width > first.width + 80.0);
}

#[test]
fn sizes_are_limited() {
    for size in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        assert_eq!(laid_out("x", size).drawing, None);
    }
    let width = |count: usize| laid_out(&"m".repeat(count), 20.0).drawing.map(|drawing| drawing.canvas[0]);
    let letter = width(100).unwrap() / 100.0;
    let count = (MAXIMUM_SIDE / letter) as usize;
    assert!(width(count - 10).unwrap() <= MAXIMUM_SIDE);
    assert_eq!(width(count + 10), None);
    let table =
        |rows: usize| format!("\\begin{{matrix}}{}\\end{{matrix}}", format!("{}\\\\", "m".repeat(300)).repeat(rows));
    let drawing = laid_out(&table(10), 20.0).drawing.unwrap();
    let rows = (MAXIMUM_AREA / drawing.canvas[0] / drawing.canvas[1] * 10.0) as usize;
    assert!(laid_out(&table(rows - 5), 20.0).drawing.is_some());
    assert!(laid_out(&table(rows + 5), 20.0).drawing.is_none());
}

#[test]
fn atoms_are_limited() {
    let refused = laid_out(&"\\!".repeat(MAXIMUM_ATOMS + 1), 20.0);
    assert!(refused.drawing.is_none());
    assert!(laid_out(&"\\!\\,".repeat(MAXIMUM_ATOMS / 2), 20.0).drawing.is_some());
}

#[test]
fn deep_formulas_need_little_stack() {
    const NESTED: [(&str, &str); 8] = [
        ("\\sqrt{", "}"),
        ("\\frac{1}{", "}"),
        ("\\hat{", "}^2"),
        ("x^{", "}"),
        ("\\left(", "\\right)"),
        ("\\begin{matrix}", "\\end{matrix}"),
        ("\\overset{1}{", "}"),
        ("\\boxed{", "}"),
    ];
    let work = || {
        for (open, close) in NESTED {
            let nested = |depth: usize| format!("{}x{}", open.repeat(depth), close.repeat(depth));
            let deepest = (1..=MAXIMUM_DEPTH as usize).rev().map(nested).find(|latex| read(latex).is_ok()).unwrap();
            assert!(deepest.len() > 30 * open.len());
            laid_out(&deepest, 20.0);
        }
    };
    let stack = if cfg!(debug_assertions) { 1 << 20 } else { 256 << 10 };
    std::thread::Builder::new().stack_size(stack).spawn(work).unwrap().join().unwrap();
}

#[test]
fn control_boxes_reach_over_the_curves_of_a_sign() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath/Sources/SwiftMath/Resources");
    let font =
        Font::read_with_control_boxes(&std::fs::read(format!("{folder}/latinmodern-math.otf")).unwrap()).unwrap();
    let measured = |latex, font: &Font, size| {
        let drawing = render(latex, font, size, Mode::Display, &[]).unwrap().drawing.unwrap();
        [drawing.width, drawing.ascent, drawing.descent]
    };
    assert_eq!(measured("a>b", &font, 1000.0)[1..], [694.0, 56.0]);
    assert_eq!(measured("a>b", &drawing::font(), 1000.0)[1], 694.0);
    assert!((measured("a>b", &drawing::font(), 1000.0)[2] - 47.065).abs() < 0.001);
    let width = |font| measured(r"a\bigl[1]{2}", font, 13.44)[0];
    assert!((width(&font) - 28.85568).abs() < 1e-9 && (width(&drawing::font()) - 28.0224).abs() < 1e-9);
}

#[test]
fn texts_keep_the_ranges_of_their_letters() {
    let ranges = |latex| {
        let layout = laid_out(latex, 20.0);
        let text = |shape: &Shape| match shape {
            Shape::Text { text, letters, .. } => {
                Some((layout.text[text.start as usize..text.end as usize].to_owned(), letters.clone()))
            }
            _ => None,
        };
        layout.drawing.as_ref().unwrap().shapes.iter().filter_map(text).collect::<Vec<_>>()
    };
    let expected = |texts: &[(&str, std::ops::Range<u32>)]| {
        texts.iter().map(|(text, letters)| (text.to_string(), letters.clone())).collect::<Vec<_>>()
    };
    let [x, y] = ["\u{1D465}", "\u{1D466}"];
    assert_eq!(ranges("1+xy"), expected(&[("1", 0..1), ("+", 1..2), (&format!("{x}{y}"), 2..4)]));
    let degree = ranges("\\sqrt[12+3]{x}");
    let start = degree.iter().find(|(text, _)| text == "12").unwrap().1.start;
    let degree: Vec<_> = degree
        .into_iter()
        .filter(|(text, _)| text != x)
        .map(|(text, letters)| (text, letters.start - start..letters.end - start))
        .collect();
    assert_eq!(degree, expected(&[("12", 0..2), ("+", 2..3), ("3", 3..4)]));
    let letters = ["(", "a", "b", ")", ",", x];
    let single: Vec<_> = letters.into_iter().zip(0..).map(|(text, at)| (text, at..at + 1)).collect();
    assert_eq!(ranges("(\\text{ab}),x"), expected(&single));
}

#[test]
fn wide_accents_use_visible_variants_and_stretch_over_long_bases() {
    for (latex, expected, advance) in [
        (r"\widehat{i}", 1560, 644.0),
        (r"\widehat{ABC}", 1620, 1896.0),
        (r"\widetilde{123456}", 1622, 1915.0),
    ] {
        let layout = laid_out(latex, 20.0);
        let drawing = layout.drawing.unwrap();
        assert_eq!(layout.pieces.len(), 1);
        assert_eq!(layout.pieces[0].glyph, expected, "{latex}");
        assert!(drawing.shapes.iter().any(|shape| matches!(shape, Shape::Sign { stretch, .. }
            if (stretch * advance / 50.0 - drawing.width).abs() < 0.00001)));
    }
}
