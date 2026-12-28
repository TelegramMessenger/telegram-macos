mod corpus;
mod tree;

use telegram_formulas::*;

const ANSWERS: &[u8] = include_bytes!("reading.hashes");
const SAMPLES: &str = include_str!("reading.txt");

#[test]
fn storage_is_bounded_during_reading() {
    let long = "1".repeat(MAXIMUM_ATOMS + 1);
    assert_eq!(read(&long).unwrap_err().code, ErrorCode::TooComplex);
    assert!(read_for_authoring(&long).is_none());
    let row = format!("\\begin{{matrix}}{}\\end{{matrix}}", "&".repeat(99_999));
    assert_eq!(read(&row.repeat(3)).unwrap_err().code, ErrorCode::TooComplex);
}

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
    let wide = "&".repeat(399);
    for (rows, expected) in [(250, None), (251, Some(ErrorCode::TableTooLarge))] {
        let breaks = "\\cr".repeat(rows - 1);
        assert_eq!(error(&format!("{wide}{breaks}")), expected);
        assert_eq!(error(&format!("{breaks}{wide}1")), expected);
    }
    assert_eq!(error(r"\begin{matrix}{x\\y\\z\end{matrix}"), Some(ErrorCode::InvalidTableState));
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

fn first_atoms(formula: &Formula) -> Vec<Atom> {
    formula.atoms(formula.root()).copied().collect()
}

#[test]
fn every_ascii_character_has_its_kind() {
    const SYNTAX: &str = "\\{}^_&~";
    let kinds = [
        (Kind::Open, "(["),
        (Kind::Close, ")]!?"),
        (Kind::Punctuation, ",;"),
        (Kind::Relation, "=<>:"),
        (Kind::BinaryOperator, "+-*"),
        (Kind::Number, ".0123456789"),
        (Kind::Ordinary, "'\"/@`|"),
    ];
    for character in ('\0'..='\u{7F}').filter(|character| !SYNTAX.contains(*character)) {
        let kind = match kinds.iter().find(|(_, characters)| characters.contains(character)) {
            _ if character.is_ascii_alphabetic() => Some(Kind::Variable),
            known => known.map(|(kind, _)| *kind),
        };
        let atoms = first_atoms(&read(&character.to_string()).unwrap());
        assert!(atoms.iter().map(|atom| atom.kind).eq(kind), "{character:?} {atoms:?}");
    }
}

#[test]
fn sized_delimiters_keep_their_height_and_side() {
    let formula = read_for_authoring("\\big(\\Bigl[\\biggm|\\Biggr)").unwrap();
    let delimiters: Vec<_> = first_atoms(&formula)
        .into_iter()
        .map(|atom| match atom.content {
            Content::Inner { left, right, size, .. } => (left.character(), right.character(), size.ems()),
            content => panic!("{content:?}"),
        })
        .collect();
    let expected = [
        (Some('('), None, Some(1.0)),
        (Some('['), None, Some(1.4)),
        (Some('|'), None, Some(1.8)),
        (None, Some(')'), Some(2.2)),
    ];
    assert_eq!(delimiters, expected);
}

#[test]
fn commands_of_fractions_keep_their_style_and_side() {
    let cases = [
        ("frac", None, None),
        ("dfrac", Some(LineStyle::Display), None),
        ("tfrac", Some(LineStyle::Text), None),
        ("cfrac[r]", None, Some(Alignment::Right)),
    ];
    for (command, style, alignment) in cases {
        let formula = read_for_authoring(&format!("\\{command}{{1}}2")).unwrap();
        let Content::Fraction { numerator, denominator, continued, .. } = first_atoms(&formula)[0].content else {
            panic!("{command}");
        };
        assert_eq!(continued, alignment, "{command}");
        for (list, digit) in [(numerator, "1"), (denominator, "2")] {
            let contents: Vec<_> = formula.atoms(list).map(|atom| atom.content).collect();
            let [styles @ .., Content::Text(text)] = contents.as_slice() else { panic!("{command} {contents:?}") };
            assert_eq!(formula.text(*text), digit, "{command}");
            assert!(styles.iter().copied().eq(style.map(Content::Style)), "{command} {styles:?}");
        }
    }
}
