mod corpus;
mod tree;

use telegram_formulas::*;

const ANSWERS: &[u8] = include_bytes!("reading.hashes");
const SAMPLES: &str = include_str!("reading.txt");

#[test]
fn every_formula_is_read_as_recorded() {
    let cases = corpus::recorded();
    assert_eq!(cases.len() * 4, ANSWERS.len());
    let different: Vec<_> = cases
        .iter()
        .zip(ANSWERS.as_chunks::<4>().0)
        .filter(|(case, answer)| (corpus::fingerprint(&tree::reading(case)) as u32).to_le_bytes() != **answer)
        .map(|(case, _)| case.chars().take(200).collect::<String>())
        .collect();
    assert!(different.is_empty(), "{} different, first: {:#?}", different.len(), &different[..different.len().min(5)]);
}

#[test]
fn samples_are_read_as_recorded() {
    let mut lines = SAMPLES.lines();
    let mut count = 0;
    while let (Some(latex), Some(answer)) = (lines.next(), lines.next()) {
        assert_eq!(String::from_utf8(tree::reading(latex)).unwrap(), answer, "{latex}");
        count += 1;
    }
    assert!(count > 100);
}

fn error(latex: &str) -> Option<ErrorCode> {
    read(latex).err().map(|error| error.code)
}

#[test]
fn depth_is_limited() {
    let nested = |depth: usize| format!("{}x{}", "{".repeat(depth), "}".repeat(depth));
    let depth = MAXIMUM_DEPTH as usize;
    assert_eq!(error(&nested(depth - 1)), None);
    assert_eq!(error(&nested(depth)), Some(ErrorCode::NestingTooDeep));
    assert_eq!(error(&nested(1_000_000)), Some(ErrorCode::NestingTooDeep));
}

#[test]
fn tables_are_limited() {
    let cells = MAXIMUM_CELLS as usize;
    assert_eq!(error(&"&".repeat(cells)), None);
    assert_eq!(error(&"&".repeat(cells + 1)), Some(ErrorCode::TableTooLarge));
    let rows = |count| format!("\\begin{{matrix}}{}\\end{{matrix}}", "\\\\".repeat(count));
    assert_eq!(error(&rows(cells - 1)), None);
    assert_eq!(error(&rows(cells)), Some(ErrorCode::TableTooLarge));
}

#[test]
fn length_is_limited() {
    assert_eq!(error(&" ".repeat(MAXIMUM_BYTES)), None);
    assert_eq!(error(&" ".repeat(MAXIMUM_BYTES + 1)), Some(ErrorCode::TooLong));
}

#[test]
fn tree_can_be_walked() {
    let formula = read("\\frac{1}{x}^2").unwrap();
    let fraction = formula.atoms(formula.root()).next().unwrap();
    let Content::Fraction { numerator, denominator, has_rule: true, .. } = fraction.content else {
        panic!("{:?}", fraction.content);
    };
    let text = |list| {
        let atom = formula.atoms(list).next().unwrap();
        let Content::Text(span) = atom.content else { panic!("{:?}", atom.content) };
        (atom.kind, formula.text(span))
    };
    assert_eq!(text(numerator), (Kind::Number, "1"));
    assert_eq!(text(denominator), (Kind::Variable, "x"));
    assert_eq!(text(fraction.superscript.unwrap()), (Kind::Number, "2"));
    assert_eq!(fraction.subscript, None);
}

#[test]
fn a_line_break_is_refused_while_authoring() {
    assert!(read("2\\\\3").is_ok());
    assert!(read_for_authoring("2\\\\3").is_none());
    assert!(read_for_authoring("\\substack{2\\\\3}").is_some());
}
