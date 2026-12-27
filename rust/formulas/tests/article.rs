#![forbid(unsafe_code)]

use telegram_formulas::{ArticleFormula, article_formulas};

#[test]
fn latex_segments_in_rich_text_editor_message_conversion() {
    for line in include_str!("article.txt").lines() {
        let (source, marks) = line.split_once(';').unwrap();
        let bytes: Vec<u8> = source.split_whitespace().map(|n| n.parse().unwrap()).collect();
        let text = std::str::from_utf8(&bytes).unwrap();
        let expected: Vec<_> = marks
            .split_whitespace()
            .map(|n| n.parse::<usize>().unwrap())
            .collect::<Vec<_>>()
            .chunks(4)
            .map(|p| ArticleFormula { run: 0, range: p[0]..p[1], latex: p[2]..p[3] })
            .collect();
        assert_eq!(article_formulas(&[text]), expected, "{text:?}");
    }
}

#[test]
fn runs_do_not_share_delimiters_and_inline_limit_counts_characters() {
    let full = format!("$={}$", "é".repeat(199));
    let long = format!("$={}$", "é".repeat(200));
    let matches = article_formulas(&["$x", "y$", &full, &long, "📚 $z$"]);
    assert_eq!(
        matches,
        [ArticleFormula { run: 2, range: 0..401, latex: 1..400 }, ArticleFormula { run: 4, range: 5..8, latex: 6..7 },]
    );
}

#[test]
fn missing_closers_do_not_hide_later_formulas() {
    let mut text = r"\(\[".repeat(50000);
    text.push_str("$x$");
    assert_eq!(article_formulas(&[&text]), [ArticleFormula { run: 0, range: 200000..200003, latex: 200001..200002 }]);
}

#[test]
fn markers_inside_graphemes_do_not_start_a_formula() {
    let inputs = ["\u{600}$x$", "\u{600}\\(x\\)", "$\u{301}x$", "文$x$", "🙂\\(a\\)"];
    assert_eq!(
        article_formulas(&inputs),
        [ArticleFormula { run: 3, range: 3..6, latex: 4..5 }, ArticleFormula { run: 4, range: 4..9, latex: 6..7 },]
    );
}
