use telegram_formulas::*;

fn font() -> Font {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath/Sources/SwiftMath/Resources");
    Font::read_with_control_boxes(&std::fs::read(format!("{folder}/latinmodern-math.otf")).unwrap()).unwrap()
}

fn laid_out(latex: &str) -> Layout {
    render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"))
}

fn texts(latex: &str) -> Vec<(String, f64, f64)> {
    let layout = laid_out(latex);
    let text = |shape: &Shape| match shape {
        Shape::Text { text, at, .. } => {
            Some((layout.text[text.start as usize..text.end as usize].to_owned(), at.x, at.y))
        }
        _ => None,
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).filter_map(text).collect()
}

fn words(latex: &str) -> String {
    texts(latex).into_iter().map(|text| text.0).collect()
}

fn all(latex: &str) -> String {
    let Layout { drawing, letters, pieces, .. } = laid_out(latex);
    let drawing = drawing.unwrap_or_else(|| panic!("{latex}"));
    let places = format!("{:?}", drawing.text_places);
    let shapes: Vec<_> = drawing
        .shapes
        .into_iter()
        .map(|shape| match shape {
            Shape::Text { letters: range, size, at, .. } => {
                format!("{:?} {size} {at:?}", &letters[range.start as usize..range.end as usize])
            }
            Shape::Sign { pieces: range, size, stretch, at } => {
                format!("{:?} {size} {stretch} {at:?}", &pieces[range.start as usize..range.end as usize])
            }
            line => format!("{line:?}"),
        })
        .collect();
    shapes.join("\n") + &places + &words(latex)
}

fn hundredths(value: f64) -> f64 {
    (value * 100.0).round() / 100.0 + 0.0
}

fn is_near(first: f64, second: f64) -> bool {
    (first - second).abs() <= 0.001
}

fn check(latex: &str, other: &str) {
    assert_eq!(all(latex), all(other), "{latex} differs from {other}");
}

fn check_all(pairs: &[(&str, &str)]) {
    for (latex, other) in pairs {
        check(latex, other);
    }
}

fn refused(latex: &str) -> bool {
    render(latex, &font(), 20.0, Mode::Display, &[]).is_err()
}

#[test]
fn arrow_and_matrix_options_ignore_leading_whitespace() {
    check_all(&[
        (r"1\xrightarrow [2]{3}4", r"1\xrightarrow[2]{3}4"),
        (r"\begin{matrix*} [r]1\\222\end{matrix*}", r"\begin{matrix*}[r]1\\222\end{matrix*}"),
    ]);
}

#[test]
fn malformed_options_and_unclosed_groups_are_refused() {
    for latex in [r"\cfrac[l{1}{2}", r"\not", r"\left({1\right)", r"\substack{1\\2", r"1\\[4pt]2"] {
        assert!(read_for_authoring(latex).is_none(), "{latex}");
    }
}

#[test]
fn colored_parts_are_drawn() {
    check_all(&[
        (r"1+\textcolor{red}{2}+3", "1+2+3"),
        (r"\color{#ff0000}{1}=5", "1=5"),
        (r"\color{blue}1+2", "1+2"),
        (r"\colorbox{yellow}{12}=5", "12=5"),
        (r"1^{\color{red}{2}}", "1^{2}"),
        (r"\frac{\textcolor{red}{1}}{2}", r"\frac{1}{2}"),
        (r"\sqrt[\color{red}{3}]{8}", r"\sqrt[3]{8}"),
        (r"\textcolor{red}{1}^2", "1^2"),
    ]);
}

#[test]
fn a_command_name_ends_at_the_first_character_that_is_not_a_latin_letter() {
    check_all(&[
        (r"\pi*r^2", r"\pi *r^2"),
        ("\\alpha\u{436}", "\\alpha \u{436}"),
        (r"\operatorname*{ab}_1", r"\operatorname* {ab}_1"),
    ]);
    assert_ne!(all(r"\operatorname*{ab}_1"), all(r"\operatorname{ab}_1"));
}

#[test]
fn common_symbols_are_drawn() {
    check_all(&[
        (r"1\impliedby 2", r"1\Longleftarrow 2"),
        (r"\dbinom{1}{2}+\tbinom{3}{4}", r"\binom{1}{2}+\binom{3}{4}"),
        (r"1\thinspace 2", r"1\,2"),
    ]);
    assert_eq!(words(r"1\bmod 2"), "1mod2");
    for (name, character) in [
        ("lesssim", '\u{2272}'),
        ("rightleftharpoons", '\u{21CC}'),
        ("rightharpoonup", '\u{21C0}'),
        ("vDash", '\u{22A8}'),
        ("triangleq", '\u{225C}'),
        ("coloneqq", '\u{2254}'),
        ("nrightarrow", '\u{219B}'),
        ("bigcirc", '\u{25EF}'),
        ("blacksquare", '\u{25A0}'),
        ("S", '\u{A7}'),
    ] {
        assert_eq!(words(&format!("1\\{name} 2")), format!("1{character}2"), "{name}");
    }
}

#[test]
fn small_matrix_starts_each_cell_in_script_style() {
    check(
        r"\begin{smallmatrix}-\frac12\\\frac34\end{smallmatrix}",
        r"\begin{matrix}\scriptstyle-\frac12\\\scriptstyle\frac34\end{matrix}",
    );
}

#[test]
fn row_spacing_is_not_drawn() {
    check_all(&[
        (r"\begin{cases}1&2\\[4pt]3&4\end{cases}", r"\begin{cases}1&2\\3&4\end{cases}"),
        (r"\begin{aligned}1&=2\\[-0.5 ex]3&=4\end{aligned}", r"\begin{aligned}1&=2\\3&=4\end{aligned}"),
        (r"\substack{1\\[.2em]2}", r"\substack{1\\2}"),
    ]);
    assert_eq!(words(r"\begin{matrix}1\\[2]\end{matrix}"), "1[2]");
    assert_eq!(words(r"\begin{matrix}1\\[2,3]\end{matrix}"), "1[2,3]");
    assert!(read_for_authoring(r"1\\[4pt]2").is_none());
}

#[test]
fn spaces_after_a_command_are_not_its_argument() {
    check_all(&[(r"\sqrt [3]{8}", r"\sqrt[3]{8}"), (r"\text {if }1", r"\text{if }1"), (r"\sqrt ", r"\sqrt{}")]);
}

#[test]
fn text_keeps_its_spaces_and_punctuation() {
    for (latex, drawn) in [
        (r"\text{non-negative: a/b, c}", "non-negative: a/b, c"),
        ("\\text{a\nb~c}", "a b c"),
        (r"\textrm{for all }1", "for all 1"),
        (r"\textbf{1 2}", "\u{1D7CF} \u{1D7D0}"),
        ("\\textbf{\u{603B}\u{548C}}=5", "\u{603B}\u{548C}=5"),
        (r"\mathrm{a b}", "ab"),
        (r"\operatorname{arg\,max}1", "arg max1"),
    ] {
        assert_eq!(words(latex), drawn, "{latex}");
    }
    check_all(&[("1~2", r"1\ 2"), ("1-2:3", "1 - 2 : 3")]);
}

#[test]
fn a_character_with_any_number_of_marks_is_skipped_in_a_formula_and_drawn_in_text() {
    for count in [1, 5_000] {
        let character = format!("\u{20AC}{}", "\u{E01EF}".repeat(count));
        check(&format!("1{character}+2"), "1+2");
        check(&format!("\\left{character}(1\\right)"), r"\left(1\right)");
        let size = TextSize { advance: 10.0, bounds: Bounds { x: 0.0, y: -4.0, width: 10.0, height: 18.0 } };
        let text = render(&format!("\\text{{{character}}}"), &font(), 20.0, Mode::Display, &[size]).unwrap();
        let shapes = text.drawing.unwrap().shapes;
        let [Shape::Text { text: range, .. }] = shapes.as_slice() else { panic!("{count} {}", shapes.len()) };
        assert!(text.text[range.start as usize..range.end as usize] == character, "{count}");
    }
}

#[test]
fn common_names_are_drawn() {
    for (latex, drawn) in [
        (r"a\&b", "\u{1D44E}&\u{1D44F}"),
        (r"\text{R\&D}", "R&D"),
        (r"\begin{matrix}\&&2\end{matrix}", "&2"),
        (r"\therefore 1\because 2", "\u{2234}1\u{2235}2"),
        (r"\lvert 1\rvert", "|1|"),
        (r"\lVert 1\rVert", "\u{2016}1\u{2016}"),
    ] {
        assert_eq!(words(latex), drawn, "{latex}");
    }
    check_all(&[
        (r"a\:b", r"a\>b"),
        (r"1,\dots,2", r"1,\ldots,2"),
        (r"1+\dotsb+2", r"1+\cdots+2"),
        (r"\left\lVert\frac12\right\rVert", r"\left\|\frac12\right\|"),
        (r"\left\lvert\frac12\right\rvert", r"\left|\frac12\right|"),
        (r"\begin{align*}1&=2\\3&=4\end{align*}", r"\begin{aligned}1&=2\\3&=4\end{aligned}"),
        (r"\begin{align}1&=2\end{align}", r"\begin{aligned}1&=2\end{aligned}"),
        (r"\begin{gather*}1\\2\end{gather*}", r"\begin{gather}1\\2\end{gather}"),
    ]);
}

#[test]
fn only_a_single_ascii_character_is_read_as_ascii() {
    for skipped in ["+\u{301}", "\r\n", "\u{7F}"] {
        check(&format!("1{skipped}+2"), "1+2");
    }
    for kept in ["1\u{212A}+2", "1\u{37E}+2", "1\u{411}\u{301}+2"] {
        assert_eq!(words(kept), kept);
    }
    check_all(&[("1q\u{301}+2", r"1\acute{q}+2"), ("\\piq\u{301}+2", r"\pi \acute{q}+2")]);
    assert_eq!(words("\\text{\u{212A}}"), "\u{212A}");
}

#[test]
fn delimiters_around_a_formula_are_not_drawn() {
    for latex in ["$$1+2$$", r"\[1+2\]", " \n\\[1+2\\]\u{3000}"] {
        check(latex, "1+2");
    }
    for latex in [r"$1+\frac12$", r"\(1+\frac12\)", "\t$1+\\frac12$ "] {
        check(latex, r"\textstyle 1+\frac12");
    }
    check(r"{1\choose 2}", r"\binom{1}{2}");
}

#[test]
fn aligned_cells_keep_their_own_text_and_scripts() {
    let drawn = "\u{1D44E}\u{1D465}\u{1D466}\u{1D44F}\u{1D467}\u{1D461}2";
    assert_eq!(words(r"\begin{aligned}a&xy\\b&zt^2\end{aligned}"), drawn);
}

#[test]
fn redrawing_an_accent_does_not_repeat_letters_in_the_root_degree() {
    assert_eq!(words(r"\hat{\hat{\sqrt[xy]{x}}}^2"), "\u{1D465}\u{1D465}\u{1D466}2");
}

#[test]
fn not_negates_a_character_and_every_relation_with_a_negated_symbol() {
    check_all(&[
        (r"1\not=2", r"1\neq 2"),
        (r"1 \not = 2", r"1\neq 2"),
        (r"1\not<2", r"1\nless 2"),
        (r"1\not>2", r"1\ngtr 2"),
        (r"1\not\leq 2", r"1\nleq 2"),
        (r"1\not\ge 2", r"1\ngeq 2"),
        (r"1\not\mid 2", r"1\nmid 2"),
        (r"\not\exists 1", r"\nexists 1"),
        (r"1\not\in 2", r"1\notin 2"),
    ]);
    for letter in ["1", "e", "i", r"\alpha"] {
        check(&format!("\\not {letter}"), &format!("\\cancel{{{letter}}}"));
    }
}

#[test]
fn fraction_commands_keep_their_style_and_ignore_the_side() {
    for (command, style) in [("dfrac", "displaystyle"), ("tfrac", "textstyle")] {
        for outer in ["", r"\textstyle"] {
            check(
                &format!(r"{outer}\{command}{{\frac12}}{{3}}"),
                &format!(r"{outer}\frac{{\{style}\frac12}}{{\{style}3}}"),
            );
        }
    }
    assert_ne!(all(r"\dfrac{\frac12}{3}"), all(r"\tfrac{\frac12}{3}"));
    for alignment in ["", "[l]", "[c]", "[r]"] {
        check(&format!("\\cfrac{alignment}{{1}}{{23}}"), r"\frac{1}{23}");
    }
}

#[test]
fn every_style_of_a_latin_character_is_the_styled_character() {
    for (command, styled) in [
        ("mathrm", "ABCEFHILMRZabeghoz0189."),
        ("mathbf", "𝐀𝐁𝐂𝐄𝐅𝐇𝐈𝐋𝐌𝐑𝐙𝐚𝐛𝐞𝐠𝐡𝐨𝐳𝟎𝟏𝟖𝟗."),
        ("mathcal", "𝒜ℬ𝒞ℰℱℋℐℒℳℛ𝒵𝑎𝑏ℯℊℎℴ𝑧0189."),
        ("mathtt", "𝙰𝙱𝙲𝙴𝙵𝙷𝙸𝙻𝙼𝚁𝚉𝚊𝚋𝚎𝚐𝚑𝚘𝚣𝟶𝟷𝟾𝟿."),
        ("mathit", "𝐴𝐵𝐶𝐸𝐹𝐻𝐼𝐿𝑀𝑅𝑍𝑎𝑏𝑒𝑔ℎ𝑜𝑧0189."),
        ("mathsf", "𝖠𝖡𝖢𝖤𝖥𝖧𝖨𝖫𝖬𝖱𝖹𝖺𝖻𝖾𝗀𝗁𝗈𝗓𝟢𝟣𝟪𝟫."),
        ("mathfrak", "𝔄𝔅ℭ𝔈𝔉ℌℑ𝔏𝔐ℜℨ𝔞𝔟𝔢𝔤𝔥𝔬𝔷0189."),
        ("mathbb", "𝔸𝔹ℂ𝔼𝔽ℍ𝕀𝕃𝕄ℝℤ𝕒𝕓𝕖𝕘𝕙𝕠𝕫𝟘𝟙𝟠𝟡."),
        ("bm", "𝑨𝑩𝑪𝑬𝑭𝑯𝑰𝑳𝑴𝑹𝒁𝒂𝒃𝒆𝒈𝒉𝒐𝒛𝟎𝟏𝟖𝟗."),
    ] {
        assert_eq!(words(&format!("\\{command}{{ABCEFHILMRZabeghoz0189.}}")), styled, "{command}");
    }
}

#[test]
fn a_space_alone_makes_an_empty_line_but_a_style_alone_does_not() {
    assert!(laid_out(r"\quad").drawing.unwrap().shapes.is_empty());
    assert_eq!(laid_out(r"\displaystyle").drawing, None);
}

#[test]
fn every_part_of_a_nested_formula_keeps_its_place() {
    for (latex, places) in [
        (r"(\text{ab}),x", "(@0 a@78 b@178 )@289 ,@367 𝑥@422"),
        (r"\overline{\overline{1-}^{2-}}_{3-}", "1−@0 2@256 −@326 3@435 −@505"),
        (r"\underline{\hat{1-}^{2-}}_{3-}", "1−@0 2−@256 3−@435"),
        (r"1^23^4-\frac{1-}{2-}", "1@0 2@100 3@181 4@281 −@407 1−@607 2−@607"),
        (r"\sqrt[3-]{1-}+\left(-2-\right)", "1−@239 3−@56 +@539 −2−@839"),
        (r"\begin{matrix}-1&2-\\3-4&f'\end{matrix}", "−1@94 2@644 −@789 3@0 −@144 4@344 𝑓@708 ′@824"),
    ] {
        let found: Vec<_> =
            texts(latex).iter().map(|(text, x, _)| format!("{text}@{:.0}", (x * 10.0).round())).collect();
        assert_eq!(found.join(" "), places, "{latex}");
    }
    let line = texts(r"(\text{ab}),x");
    assert_eq!(line.iter().map(|text| text.0.as_str()).collect::<Vec<_>>(), ["(", "a", "b", ")", ",", "𝑥"]);
    for (part, x) in line.iter().zip([0.0, 7.78, 17.78, 28.9, 36.68, 42.24]) {
        assert!(is_near(part.1, x), "{} at {}", part.0, part.1);
    }
    assert!(line.iter().all(|text| text.2 == line[0].2));
}

#[test]
fn long_sums_stay_on_one_baseline_per_row() {
    let sum = "1+".repeat(40) + "2";
    let parts = texts(&format!(r"\begin{{matrix}}{sum}\\3\end{{matrix}}"));
    assert_eq!(parts.iter().map(|part| part.0.as_str()).collect::<String>(), sum + "3");
    let (last, row) = parts.split_last().unwrap();
    assert!(row.iter().all(|part| part.2 == row[0].2) && last.2 < row[0].2);
}

#[test]
fn a_nested_matrix_keeps_the_outer_row_and_column() {
    let cells = texts(r"1&\begin{matrix}2\\3\end{matrix}\cr 4&5");
    let [one, two, three, four, five] = cells.as_slice() else { panic!("{cells:?}") };
    assert_eq!(cells.iter().map(|cell| cell.0.as_str()).collect::<String>(), "12345");
    assert_eq!((one.1, two.1, four.2), (four.1, five.1, five.2));
    assert!(two.2 > three.2 && three.2 > four.2);
}

#[test]
fn an_array_aligns_every_column_by_its_letter() {
    check_all(&[
        (r"\begin{array}{cc}1&2\\3&4\end{array}", r"\begin{matrix}1&2\\3&4\end{matrix}"),
        (
            r"\left(\begin{array}{ll}1&2\\33&4\end{array}\right)",
            r"\left(\begin{matrix*}[l]1&2\\33&4\end{matrix*}\right)",
        ),
        (r"\begin{equation}1=2\end{equation}", r"\begin{gather}1=2\end{gather}"),
    ]);
    let cells = texts(r"\begin{array}{lr}1&1\\22&22\end{array}");
    assert_eq!(cells.iter().map(|cell| cell.0.as_str()).collect::<Vec<_>>(), ["1", "1", "22", "22"]);
    assert!(is_near(cells[0].1, cells[2].1));
    assert!(is_near(cells[1].1 + 10.0, cells[3].1 + 20.0));
    assert!(refused(r"\begin{array}1\end{array}"));
    assert!(refused(r"\begin{array}{p{1cm}}1\end{array}"));
}

#[test]
fn a_starred_matrix_aligns_its_columns() {
    assert_eq!(words(r"\begin{matrix*}[2]\end{matrix*}"), "[2]");
    assert_eq!(words(r"\begin{pmatrix}[r]\end{pmatrix}"), "[\u{1D45F}]");
    for (argument, left) in [("[l]", 0.0), ("[r]", 20.0), ("[c]", 10.0), ("", 10.0)] {
        let cells = texts(&format!(r"\begin{{pmatrix*}}{argument}1\\222\end{{pmatrix*}}"));
        assert_eq!((cells[0].0.as_str(), cells[1].0.as_str(), cells.len()), ("1", "222", 2));
        assert!(is_near(cells[0].1 - cells[1].1, left), "{argument}");
    }
}

#[test]
fn a_note_stands_above_or_below_its_symbol_and_arrow() {
    for (latex, is_above) in [(r"\overset{1}{2}", true), (r"\stackrel{1}{2}", true), (r"\underset{1}{2}", false)] {
        let parts = texts(latex);
        assert_eq!(parts.len(), 2, "{latex}");
        let up = |digit| parts.iter().find(|part| part.0 == digit).unwrap().2;
        assert!(if is_above { up("1") > up("2") } else { up("1") < up("2") }, "{latex}");
    }
    assert_eq!(words(r"\xrightarrow{1}"), "1");
    let mut arrow = texts(r"\xleftarrow[2]{1}");
    arrow.sort_by(|first, second| second.2.total_cmp(&first.2));
    assert_eq!(arrow.iter().map(|part| part.0.as_str()).collect::<Vec<_>>(), ["1", "2"]);
    assert_eq!(texts(r"3^{\overset{1}{2}}").len(), 3);
}

fn gaps(latex: &str, symbol: &str) -> [f64; 2] {
    let parts = texts(latex);
    let middle = parts.iter().find(|part| part.0 == symbol).unwrap().1;
    let last = parts.iter().rfind(|part| part.0 == "3").unwrap().1;
    let width = laid_out(&format!("\\text{{{symbol}}}")).drawing.unwrap().width;
    [middle - 10.0, last - middle - width].map(hundredths)
}

#[test]
fn a_symbol_with_a_note_keeps_its_spaces() {
    const RELATION: [f64; 2] = [5.56, 5.56];
    const BINARY: [f64; 2] = [4.44, 4.44];
    for (latex, symbol, expected) in [
        ("2=3", "=", RELATION),
        ("2+3", "+", BINARY),
        (r"2\overset{1}{=}3", "=", RELATION),
        (r"2\underset{1}{=}3", "=", RELATION),
        (r"2\overset{1}{+}3", "+", BINARY),
        (r"2\bmod 3", "mod", BINARY),
    ] {
        assert_eq!(gaps(latex, symbol), expected, "{latex}");
    }
    assert_eq!(gaps("2=^13", "=")[0], 0.0);
    assert!((texts(r"2\\3").pop().unwrap().1 - 21.111).abs() < 0.001);
    let arrow: Vec<_> = texts(r"2\xrightarrow{1}3").iter().map(|part| hundredths(part.1)).collect();
    assert_eq!(arrow, [0.0, 26.75, 50.49]);
}

#[test]
fn every_space_has_its_own_width() {
    assert_eq!(texts("1x2")[0].1, 0.0);
    for (space, width) in [
        ("!", -3.0),
        ("negthinspace ", -3.0),
        (",", 3.0),
        ("thinspace ", 3.0),
        (">", 4.0),
        ("medspace ", 4.0),
        (";", 5.0),
        ("thickspace ", 5.0),
        ("enspace ", 9.0),
        ("quad ", 18.0),
        ("qquad ", 36.0),
    ] {
        let digit = texts(&format!("1\\{space}2")).into_iter().rfind(|part| part.0 == "2").unwrap().1;
        assert_eq!(((digit - 10.0) * 18.0 / 20.0).round(), width, "{space}");
    }
}

#[test]
fn a_boxed_answer_is_drawn_inside_four_lines() {
    let shapes = |latex| laid_out(latex).drawing.unwrap().shapes;
    let boxed = shapes(r"\boxed{12}");
    assert_eq!(words(r"\boxed{12}"), "12");
    assert_eq!(boxed.len(), shapes("12").len() + 4);
    assert_eq!(boxed.iter().filter(|shape| matches!(shape, Shape::Line { .. })).count(), 4);
}
