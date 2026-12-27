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
