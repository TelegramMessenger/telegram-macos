use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let layout = render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let drawing = layout.drawing.unwrap_or_else(|| panic!("{latex}"));
    let shape = |shape: &Shape| match shape {
        Shape::Text { text, size, at, .. } => {
            format!("{} {size} {at:?};", &layout.text[text.start as usize..text.end as usize])
        }
        other => format!("{other:?};"),
    };
    let shapes: String = drawing.shapes.iter().map(shape).collect();
    format!("{} {} {} {shapes}", drawing.width, drawing.ascent, drawing.descent)
}

fn array(columns: &str) -> String {
    format!(r"\begin{{array}}{{{columns}}}1&2&3\\4&5&6\end{{array}}")
}

#[test]
fn repeated_groups_and_colons_read_like_plain_letters() {
    for (spec, plain) in [
        ("*{3}{c}", "ccc"),
        ("|*{2}{c|}l", "|c|c|l"),
        ("*{2}{r}*{1}{l}", "rrl"),
        ("c:c:c", "c|c|c"),
    ] {
        assert_eq!(drawn(&array(spec)), drawn(&array(plain)), "{spec}");
    }
}

#[test]
fn separator_and_format_groups_are_skipped_around_the_letters() {
    for (spec, plain) in [
        ("@{}cc@{}", "cc"),
        ("@{\\hspace{1em}}l@{:}r", "lr"),
        (">{\\bfseries}c<{!}cc", "ccc"),
        ("!{\\vrule width 1pt}c!{}c", "cc"),
        ("r@{.}l", "rl"),
        ("l@{\\,}r>{\\centering\\arraybackslash}c", "lrc"),
    ] {
        assert_eq!(drawn(&array(spec)), drawn(&array(plain)), "{spec}");
    }
}

#[test]
fn unreadable_column_groups_still_fail() {
    for spec in ["c@", "p", "p{1cm}", "p{2cm", "*{3}c", "*{x}{c}", "*{999}{c}", "cX", "c@{a"] {
        assert!(render(&array(spec), &font(), 20.0, Mode::Display, &[]).is_err(), "{spec}");
    }
}

#[test]
fn nested_repeats_over_the_column_limit_fail_at_once() {
    let huge = "*{64}{*{64}{*{64}{*{64}{*{64}{c}}}}}";
    assert!(render(&array(huge), &font(), 20.0, Mode::Display, &[]).is_err());
    assert!(render(&array("*{64}{*{5}{c}}"), &font(), 20.0, Mode::Display, &[]).is_err());
    assert!(render(&array("*{64}{*{4}{c}}"), &font(), 20.0, Mode::Display, &[]).is_ok());
}

#[test]
fn deeply_nested_repeats_fail_without_overflowing_the_stack() {
    let deep = |levels: usize| format!("{}c{}", "*{1}{".repeat(levels), "}".repeat(levels));
    assert!(render(&array(&deep(8)), &font(), 20.0, Mode::Display, &[]).is_ok());
    for levels in [9, 2000] {
        assert!(render(&array(&deep(levels)), &font(), 20.0, Mode::Display, &[]).is_err(), "{levels}");
    }
}

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}
