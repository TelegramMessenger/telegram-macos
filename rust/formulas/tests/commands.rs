use std::ops::Range;

use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

fn laid_out(latex: &str) -> Layout {
    render(latex, &font(), 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"))
}

fn drawn(latex: &str) -> Drawing {
    laid_out(latex).drawing.unwrap_or_else(|| panic!("{latex}"))
}

fn words(latex: &str) -> String {
    let layout = laid_out(latex);
    let text = |shape: &Shape| match shape {
        Shape::Text { text, .. } => &layout.text[text.start as usize..text.end as usize],
        _ => "",
    };
    layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(text).collect()
}

fn assert_same(latex: &str, other: &str) {
    let [first, second] = [latex, other].map(drawn);
    let sizes = |drawing: &Drawing| [drawing.width, drawing.ascent, drawing.descent];
    assert_eq!(sizes(&first), sizes(&second), "{latex} {other}");
    assert_eq!((words(latex), signs(latex)), (words(other), signs(other)));
}

fn lines(latex: &str) -> Vec<[f64; 4]> {
    let line = |shape: &Shape| match shape {
        Shape::Line { from, to, .. } => Some([from.x, from.y, to.x, to.y]),
        _ => None,
    };
    drawn(latex).shapes.iter().filter_map(line).collect()
}

fn signs(latex: &str) -> Vec<(Range<u32>, Point)> {
    let sign = |shape: &Shape| match shape {
        Shape::Sign { pieces, at, .. } => Some((pieces.clone(), *at)),
        _ => None,
    };
    drawn(latex).shapes.iter().filter_map(sign).collect()
}

fn stretches(drawing: &Drawing) -> [f64; 3] {
    let stretch = |shape: &Shape| match shape {
        Shape::Sign { stretch, .. } => Some(*stretch),
        _ => None,
    };
    drawing.shapes.iter().filter_map(stretch).collect::<Vec<_>>().try_into().unwrap()
}

fn refused(latex: &str) -> ErrorCode {
    read(latex).map(|_| latex).unwrap_err().code
}

fn is_near(first: f64, second: f64) -> bool {
    (first - second).abs() < 1e-6
}

#[test]
fn allowbreak_keeps_coordinates_drawable_without_adding_space_or_a_line() {
    let source = concat!(
        r"(-5,-4),\allowbreak (-2,5),\allowbreak (-1,3),",
        r"\allowbreak (1,-5),\allowbreak (3,2),\allowbreak (5,2)."
    );
    let expected = "(-5,-4),(-2,5),(-1,3),(1,-5),(3,2),(5,2).";
    let font = font();
    for mode in [Mode::Display, Mode::Text] {
        let [found, plain] = [source, expected].map(|latex| render(latex, &font, 20.0, mode, &[]).unwrap());
        assert_eq!(found.letters, plain.letters);
        let [found, plain] = [found, plain].map(|layout| layout.drawing.unwrap());
        assert_eq!([found.width, found.ascent, found.descent], [plain.width, plain.ascent, plain.descent]);
        assert_eq!(found.text_places, plain.text_places);
        assert_eq!(found.shapes.len(), plain.shapes.len());
    }
    assert!(read_for_authoring(source).is_some());
    assert_eq!(refused(r"\text{a\allowbreak b}"), ErrorCode::InvalidCommand);
}

#[test]
fn optimization_operators_are_upright_and_put_limits_below_in_display() {
    let formula = r"\argmin_x f(x)";
    let font = font();
    let [display, inline] = [Mode::Display, Mode::Text].map(|mode| {
        let layout = render(formula, &font, 20.0, mode, &[]).unwrap();
        assert!(layout.foreign.is_empty());
        layout.drawing.unwrap()
    });
    assert!(display.descent > inline.descent);
    assert!(display.width < inline.width);
    assert!(words(formula).contains("arg\u{2006}min"));
    assert_same(r"\operatornamewithlimits{argmin}_x", r"\operatorname*{argmin}_x");
    for name in ["argmax", "injlim", "projlim", "plim", "varlimsup", "varliminf"] {
        assert!(drawn(&format!(r"\{name}_x")).descent > 0.0, "{name}");
    }
}

#[test]
fn mathop_preserves_its_body_and_obeys_explicit_limits() {
    let font = font();
    let body = r"L = \mathop{\text{lcm}}[a,b]";
    assert!(words(body).contains("lcm"));
    assert_eq!(lines(r"\mathop{\frac{1}{n}}").len(), 1);
    let [beside, below, beside_again] = [
        r"\mathop{\text{lcm}}_{i=1}",
        r"\mathop{\text{lcm}}\limits_{i=1}",
        r"\mathop{\text{lcm}}\limits\nolimits_{i=1}",
    ]
    .map(|latex| render(latex, &font, 20.0, Mode::Text, &[]).unwrap().drawing.unwrap());
    assert!(below.descent > beside.descent);
    assert_eq!([beside.width, beside.descent], [beside_again.width, beside_again.descent]);
}

#[test]
fn text_commands_keep_units_escapes_and_accented_letters() {
    assert_eq!(words(r"\text{\textsterling 12 \textemdash{} 20\textdegree C}"), "\u{A3}12 \u{2014} 20\u{B0}C");
    assert_eq!(words(r"\text{\textbackslash{}\textbraceleft{}x\textbraceright{}}"), r"\{x}");
    assert_eq!(words(r"\text{caf\'{e}}"), "cafe");
    assert!(!signs(r"\text{caf\'{e}}").is_empty());
    assert_eq!(lines(r"\text{a \(\frac a b\) c}").len(), 1);
    assert_eq!(lines(r"\fbox{Hi there!}").len(), 4);
    assert_eq!(words(r"\emph{\emph{one} ok}"), "one \u{1D45C}\u{1D458}");
    assert_eq!(refused(r"\text{\textunknown}"), ErrorCode::InvalidCommand);
}

#[test]
fn size_declarations_end_at_their_group_and_keep_separate_runs() {
    let layout = laid_out(r"1{\small 2{\Large 3}4}5{\tiny 6}\Huge 7");
    let sizes: Vec<_> = layout
        .drawing
        .unwrap()
        .shapes
        .into_iter()
        .filter_map(|shape| match shape {
            Shape::Text { size, .. } => Some(size),
            _ => None,
        })
        .collect();
    assert_eq!(sizes.len(), 7);
    for (actual, expected) in sizes.into_iter().zip([20.0, 18.0, 28.8, 18.0, 20.0, 10.0, 49.76]) {
        assert!(is_near(actual, expected), "{actual} {expected}");
    }
    assert_same(r"{\it AaBb}", r"\mathit{AaBb}");
    assert_same(r"{\tt AaBb123}", r"\mathtt{AaBb123}");
}

#[test]
fn labeled_arrows_have_their_own_glyphs_and_two_centered_labels() {
    let names = [
        "xleftarrow",
        "xrightarrow",
        "xLeftarrow",
        "xRightarrow",
        "xleftrightarrow",
        "xLeftrightarrow",
        "xmapsto",
        "xhookleftarrow",
        "xhookrightarrow",
        "xlongequal",
        "xleftharpoonup",
        "xleftharpoondown",
        "xrightharpoonup",
        "xrightharpoondown",
        "xleftrightharpoons",
        "xrightleftharpoons",
        "xtofrom",
        "xtwoheadleftarrow",
        "xtwoheadrightarrow",
    ];
    let mut glyphs = std::collections::BTreeSet::new();
    for name in names {
        let layout = laid_out(&format!(r"\{name}[g]{{abc}}"));
        assert!(!layout.pieces.is_empty() && layout.pieces.iter().all(|piece| piece.glyph != 0), "{name}");
        let drawing = layout.drawing.unwrap();
        let [upper, lower, arrow, ..] = &drawing.shapes[..] else { panic!("{name}") };
        let (Shape::Text { at: upper, .. }, Shape::Text { at: lower, .. }, Shape::Sign { at: arrow, .. }) =
            (upper, lower, arrow)
        else {
            panic!("{name}")
        };
        assert!(upper.y > arrow.y && arrow.y > lower.y, "{name}");
        assert!(is_near(drawing.width / 2.0 - upper.x, drawn("abc").width * 0.7 / 2.0), "{name}");
        assert!(glyphs.insert(layout.pieces.iter().map(|piece| piece.glyph).collect::<Vec<_>>()), "{name}");
    }
}

#[test]
fn labeled_arrows_grow_to_fit_long_labels_without_stretching_the_heads() {
    for name in ["xrightarrow", "xmapsto", "xlongequal", "xhookrightarrow"] {
        let short = laid_out(&format!(r"\{name}{{x}}"));
        let long = laid_out(&format!(r"\{name}[abcdefghijklmnop]{{x}}"));
        let glyphs = |layout: &Layout| layout.pieces.iter().map(|piece| piece.glyph).collect::<Vec<_>>();
        assert_eq!(glyphs(&long), glyphs(&short), "{name}");
        let [short, long] = [short, long].map(|layout| layout.drawing.unwrap());
        let [[start, shaft, end], [long_start, long_shaft, long_end]] = [&short, &long].map(stretches);
        assert_eq!([start, end, long_start, long_end], [1.0; 4], "{name}");
        assert!(long_shaft > shaft * 2.0, "{name}: {shaft} {long_shaft}");
        assert!(long.width > short.width * 2.0, "{name}");
    }
    assert!(!signs(r"\overset{p}{\xmapsto{f}}").is_empty());
}

#[test]
fn a_script_without_a_base_is_drawn_whole() {
    let alone = drawn("7");
    for latex in ["_7", "{}_7", "\\,_7", "^7", "{}^7", "{}^7_7"] {
        let drawing = drawn(latex);
        let (mut ascent, mut descent) = (0.0_f64, 0.0_f64);
        for shape in &drawing.shapes {
            let Shape::Text { at, size, .. } = shape else { panic!("{latex}") };
            let (up, scale) = (at.y - drawing.descent, size / 20.0);
            ascent = ascent.max(alone.ascent * scale + up);
            descent = descent.max(alone.descent * scale - up);
        }
        let sizes = [drawing.ascent, drawing.descent];
        assert!(is_near(sizes[0], ascent) && is_near(sizes[1], descent), "{latex}: {sizes:?}, not {ascent} {descent}");
    }
}

#[test]
fn a_brace_is_as_wide_as_its_formula() {
    let long = "a+b+c+d+e+f+g+h+i+j+k+l+m+n+o+p+q+r+s+t";
    for name in ["overbrace", "underbrace"] {
        let plain = drawn(long);
        let braced = drawn(&format!("\\{name}{{{long}}}"));
        assert!(is_near(plain.width, braced.width), "{} {}", plain.width, braced.width);
        assert_eq!(braced.descent > plain.descent, name == "underbrace");
        assert_eq!(braced.ascent > plain.ascent, name == "overbrace");
        assert!(signs(&format!("\\{name}{{{long}}}")).len() > 3);
        assert_eq!(signs(&format!("\\{name}{{x}}")).len(), 1);
    }
}

#[test]
fn a_note_is_below_or_above_its_brace() {
    let below = drawn("\\underbrace{a+b}_{n}");
    assert!(below.descent > drawn("\\underbrace{a+b}").descent);
    assert!(is_near(below.width, drawn("\\underbrace{a+b}").width));
    let above = drawn("\\overbrace{a+b}^{n}");
    assert!(above.ascent > drawn("\\overbrace{a+b}").ascent);
    let sum = drawn("\\underbrace{a+b}+c").width - drawn("\\underbrace{a+b}").width;
    assert!(is_near(sum, drawn("b+c").width - drawn("b").width));
}

#[test]
fn a_degree_stands_at_its_root() {
    let distance = |latex: &str| {
        let layout = laid_out(latex);
        let degree = |shape: &Shape| match shape {
            Shape::Text { text, at, .. } if &layout.text[text.start as usize..text.end as usize] == "3" => Some(*at),
            _ => None,
        };
        let degree = layout.drawing.iter().flat_map(|drawing| &drawing.shapes).find_map(degree).unwrap();
        let [left, top, ..] = *lines(latex).last().unwrap();
        [left - degree.x, top - degree.y]
    };
    let [aside, below] = distance("\\sqrt[3]{x}");
    assert!(aside > 0.0 && below > 0.0);
    for latex in ["y=\\sqrt[3]{x}", "2\\sqrt[3]{x}", "\\sqrt{2}+\\sqrt[3]{x}", "\\left(a+\\sqrt[3]{x}\\right)"] {
        let [x, y] = distance(latex);
        assert!(is_near(x, aside) && is_near(y, below), "{latex}: {x} {y}, alone {aside} {below}");
    }
}

#[test]
fn a_phantom_takes_space_without_ink() {
    let inner = drawn("\\frac{1}{x}");
    let sizes = |latex: &str| drawn(latex);
    let whole = sizes("\\phantom{\\frac{1}{x}}");
    assert_eq!((whole.width, whole.ascent, whole.descent), (inner.width, inner.ascent, inner.descent));
    let wide = sizes("\\hphantom{\\frac{1}{x}}");
    assert_eq!((wide.width, wide.ascent, wide.descent), (inner.width, 0.0, 0.0));
    let tall = sizes("\\vphantom{\\frac{1}{x}}");
    assert_eq!((tall.width, tall.ascent, tall.descent), (0.0, inner.ascent, inner.descent));
    assert!([whole, wide, tall].iter().all(|drawing| drawing.shapes.is_empty()));
}

#[test]
fn a_crossed_formula_has_its_lines_over_it() {
    let [[left, bottom, right, top]] = lines("\\cancel{x+y}")[..] else { panic!() };
    assert!(left < right && bottom < top);
    let [[left, top, right, bottom]] = lines("\\bcancel{x+y}")[..] else { panic!() };
    assert!(left < right && bottom < top);
    assert_eq!(lines("\\xcancel{x+y}").len(), 2);
    assert_eq!(drawn("\\cancel{x+y}").width, drawn("x+y").width);
    assert!(drawn("a\\cancel{}").shapes.len() == 1);
}

#[test]
fn a_script_stands_at_the_edge_of_a_tall_base() {
    let rows = |count: usize| format!("\\begin{{pmatrix}}{}\\end{{pmatrix}}", vec!["a"; count].join("\\\\"));
    let height = |latex: &str| {
        let layout = laid_out(latex);
        let drawing = layout.drawing.unwrap();
        let script = |shape: &Shape| match shape {
            Shape::Text { text, at, .. } if &layout.text[text.start as usize..text.end as usize] == "7" => Some(at.y),
            _ => None,
        };
        drawing.shapes.iter().find_map(script).unwrap() - drawing.descent
    };
    let others = ["\\left(\\frac{a}{b}\\right)", "\\sqrt{\\frac{a}{b}}", "\\binom{n}{k}", "\\bigg|", "\\frac{a}{b}"];
    for base in [rows(2), rows(8)].into_iter().chain(others.map(String::from)) {
        let alone = drawn(&base);
        let (above, below) = (height(&format!("{base}^7")), height(&format!("{base}_7")));
        assert!(is_near(alone.ascent - above, 3.5), "{base}: {above} of {}", alone.ascent);
        assert!(is_near(-below - alone.descent, 2.8), "{base}: {below} of {}", alone.descent);
    }
}

#[test]
fn a_script_does_not_move_the_lines_of_its_base() {
    for base in ["\\sqrt{x}", "\\boxed{x}", "\\cancel{x}", "\\xcancel{ab}"] {
        for script in ["^2", "_2", "^2_3"] {
            let latex = format!("{base}{script}");
            let lower = drawn(&latex).descent - drawn(base).descent;
            for (line, alone) in lines(&latex).into_iter().zip(lines(base)) {
                let expected = [alone[0], alone[1] + lower, alone[2], alone[3] + lower];
                assert!(line.iter().zip(expected).all(|(value, other)| is_near(*value, other)), "{latex}: {line:?}");
            }
        }
    }
}

#[test]
fn a_rule_goes_over_the_whole_table() {
    let latex = "\\begin{array}{cc} \\hline a & b \\\\ \\hline \\hline c & d \\\\ e & f \\\\ \\hline \\end{array}";
    let rules = lines(latex);
    let drawing = drawn(latex);
    assert_eq!(rules.len(), 3);
    for [left, y, right, end] in &rules {
        assert_eq!((*left, y), (0.0, end));
        assert!(is_near(*right, drawing.width));
    }
    assert!(rules[0][1] > rules[1][1] && rules[1][1] > rules[2][1]);
    assert_eq!(words(latex), words("abcdef"));
    assert_eq!(lines("\\begin{matrix} a \\\\\\hline b \\end{matrix}").len(), 1);
    assert_eq!(words("\\text{\\begin{gather} a \\\\ b \\end{gather}}"), " a  b ");
    assert_eq!(refused("\\hline"), ErrorCode::InvalidCommand);
    assert_eq!(refused("\\begin{matrix} a \\hline \\end{matrix}"), ErrorCode::InvalidCommand);
    assert_eq!(refused("\\begin{matrix} a & \\hline b \\end{matrix}"), ErrorCode::InvalidCommand);
}

#[test]
fn a_delimiter_in_the_middle_is_as_tall_as_its_sides() {
    let fraction = "\\frac{\\frac{a}{b}}{\\frac{c}{d}}";
    let latex = format!("\\left| x \\middle| {fraction} \\middle. y \\right|");
    let layout = laid_out(&latex);
    let pieces = |range: &Range<u32>| layout.pieces[range.start as usize..range.end as usize].to_vec();
    let [left, middle, right] = &signs(&latex)[..] else { panic!("{latex}") };
    assert_eq!(pieces(&left.0), pieces(&middle.0));
    assert_eq!(pieces(&left.0), pieces(&right.0));
    assert!(left.1.x < middle.1.x && middle.1.x < right.1.x);
    assert_eq!((left.1.y, middle.1.y), (middle.1.y, right.1.y));
    let without = drawn(&format!("\\left| x {fraction} y \\right|"));
    assert!(drawn(&latex).width > without.width);
    for wrong in [
        "\\middle|",
        "\\left( {a \\middle| b} \\right)",
        "\\left( \\frac{a \\middle| b}{c} \\right)",
        "\\left( a \\middle| b & c \\right)",
        "\\left( a \\middle| b \\over c \\right)",
        "\\left( \\begin{matrix} a \\middle| b \\end{matrix} \\right)",
    ] {
        assert_eq!(refused(wrong), ErrorCode::MissingLeft, "{wrong}");
    }
    drawn("\\left( a \\middle| \\left[ b \\middle/ c \\right] \\middle| d \\right)");
}

#[test]
fn a_number_stands_behind_its_formula() {
    assert_eq!(words("x \\tag{1.2 a}"), format!("{}(1.2 a)", words("x")));
    assert_eq!(words("x \\tag*{A}"), format!("{}A", words("x")));
    assert!(is_near(drawn("x\\tag*{A}").width, drawn("x\\qquad\\text{A}").width));
    for quiet in ["x\\label{eq:a_b^{c}", "x\\nonumber", "x\\notag", "\\label{}x"] {
        assert_same(quiet, "x");
    }
    assert_eq!(refused("x\\label{a"), ErrorCode::MismatchedBraces);
}

#[test]
fn a_space_has_the_given_length() {
    let width = |latex: &str| drawn(latex).width - drawn("xx").width;
    for (space, ems) in [
        ("\\hspace{1em}", 1.0),
        ("\\hspace*{ 2.5 em }", 2.5),
        ("\\hspace{-0.5em}", -0.5),
        ("\\mspace{9mu}", 0.5),
        ("\\kern1em", 1.0),
        ("\\mkern18mu", 1.0),
        ("\\hskip 20pt", 2.0),
        ("\\mskip+.5em", 0.5),
        ("\\hspace{99999999999cm}", 100.0),
    ] {
        assert!(is_near(width(&format!("x{space}x")), 20.0 * ems), "{space}");
    }
    for wrong in ["\\hspace{}", "\\hspace{1}", "\\hspace{em}", "\\kern", "\\kern 1.2.3em", "\\hspace{1px}"] {
        assert_eq!(refused(wrong), ErrorCode::InvalidCommand, "{wrong}");
    }
}

#[test]
fn cases_open_to_both_sides() {
    let rows = "\\frac{1}{x} & a \\\\ b & c";
    let around = |name: &str| drawn(&format!("\\begin{{{name}}} {rows} \\end{{{name}}}"));
    let is_brace_first = |name: &str| matches!(around(name).shapes[0], Shape::Sign { .. });
    assert!(is_brace_first("cases") && is_brace_first("dcases"));
    assert!(!is_brace_first("rcases") && !is_brace_first("drcases"));
    assert!(is_near(around("cases").width, around("rcases").width + 20.0 / 6.0));
    assert!(around("dcases").ascent > around("cases").ascent);
    assert!(around("drcases").ascent > around("rcases").ascent);
}

#[test]
fn bold_vectors_use_upright_bold_glyphs() {
    assert_same(
        r"\bold{v} = \begin{pmatrix} x \\ y \end{pmatrix}",
        r"\mathbf{v} = \begin{pmatrix} x \\ y \end{pmatrix}",
    );
    assert_same(r"\|A\bold{v}\|^2 \le C^2\|\bold{v}\|^2", r"\|A\mathbf{v}\|^2 \le C^2\|\mathbf{v}\|^2");
    assert_eq!(words(r"\bold{v}=\bold{0}"), "\u{1D42F}=\u{1D7CE}");
}

#[test]
fn gathered_equations_are_centered_with_display_fractions() {
    let sample = r"\begin{gathered}a=b\\e=b+c\end{gathered}";
    let drawing = drawn(sample);
    let mut rows = drawing.shapes.iter().filter_map(|shape| match shape {
        Shape::Text { at, .. } => Some(*at),
        _ => None,
    });
    let first = rows.clone().next().unwrap();
    let second = rows.find(|at| at.y < first.y).unwrap();
    assert!(first.x > second.x);
    assert!(is_near(first.y - second.y, 30.0));
    assert!(read_for_authoring(sample).is_some());

    let fractions = r"\begin{gathered}\frac{1}{2}\\\frac{3}{4}\end{gathered}";
    let font = font();
    let sizes = |mode| {
        let drawing = render(fractions, &font, 20.0, mode, &[]).unwrap().drawing.unwrap();
        [drawing.width, drawing.ascent, drawing.descent]
    };
    assert_eq!(sizes(Mode::Text), sizes(Mode::Display));
    assert_eq!(refused(r"\begin{gathered}a&=b\end{gathered}"), ErrorCode::InvalidColumnCount);
}

#[test]
fn other_names_and_signs_are_known() {
    assert_same("\\mathscr{L}", "\\mathcal{L}");
    assert_same("\\left\\lbrack x \\right\\rbrack", "\\left[ x \\right]");
    assert_same("\\intop_0", "\\int_0");
    for name in NAMES.split_whitespace() {
        let layout = laid_out(&format!("\\{name}"));
        let is_drawn =
            layout.letters.iter().map(|letter| letter.glyph).chain(layout.pieces.iter().map(|piece| piece.glyph));
        assert!(layout.foreign.is_empty() && layout.drawing.is_some(), "{name}");
        assert!(is_drawn.clone().count() > 0 && is_drawn.min() > Some(0), "{name}");
    }
}

const NAMES: &str = "varGamma varDelta varTheta varLambda varXi varPi varSigma varUpsilon varPhi varPsi varOmega \
    lbrack rbrack lparen rparen oiint oiiint intop iddots adots blacktriangleleft blacktriangleright Colon dblcolon \
    eqcolon coloneq colonequals gtreqless lesseqgtr gtreqqless lesseqqgtr eqslantgtr eqslantless curlyeqprec \
    curlyeqsucc gtrdot lessdot mapsfrom Cap doublecap Cup doublecup ldotp";

#[test]
fn a_definition_has_no_relation_space_between_colon_and_equals() {
    for latex in [r"f:=g", r"f\vcentcolon=g", r"f : = g", r"f=:g"] {
        let reference = if latex == "f=:g" { r"f=\mkern-10mu:g" } else { r"f:\mkern-10mu=g" };
        assert!(is_near(drawn(latex).width, drawn(reference).width), "{latex}");
        assert_eq!(words(latex), words(reference));
    }
    assert_same(r"a\vcentcolon b", "a:b");
    assert_same(r"a\ratio b", "a:b");
    assert_same(r"a\coloncolon b", r"a\dblcolon b");
    assert!(drawn(r"f:\,=g").width > drawn("f:=g").width);
}

#[test]
fn the_modulus_is_set_apart_in_display_and_inline_math() {
    let font = font();
    for (mode, space) in [(Mode::Display, r"\quad"), (Mode::Text, r"\mkern8mu")] {
        let draw = |source: &str| render(source, &font, 20.0, mode, &[]).unwrap().drawing.unwrap();
        for (command, inside) in [(r"\pmod{n}", r"\operatorname{mod}\mkern6mu n"), (r"\pod{n}", "n")] {
            let actual = draw(&format!(r"a\equiv b{command}"));
            let expected = draw(&format!(r"a\equiv b{space}\left({inside}\right)"));
            assert_eq!(actual.width, expected.width, "{command} in {mode:?}");
            assert_eq!(actual.text_places, expected.text_places);
        }
    }
    assert_same(r"\textstyle a\pod n", r"\textstyle a\mkern8mu\left(n\right)");
}

#[test]
fn dots_follow_the_next_math_symbol() {
    for (input, expected) in [
        (r"1+2+\dots+n", r"1+2+\cdots+n"),
        (r"a_1\le\dots \le a_n", r"a_1\le\cdots \le a_n"),
        (r"a\times\dots\times b", r"a\times\cdots\times b"),
        (r"a≤\dots≤b", r"a≤\cdots≤b"),
        (r"x_1,\dots,x_n", r"x_1,\ldots,x_n"),
        (r"a\dots", r"a\ldots"),
        (r"\text{a\dots+b}", r"\text{a\ldots+b}"),
    ] {
        assert_same(input, expected);
    }
}

#[test]
fn number_sets_have_blackboard_letters() {
    for (name, letter) in [
        ("N", "N"),
        ("natnums", "N"),
        ("R", "R"),
        ("reals", "R"),
        ("Reals", "R"),
        ("Z", "Z"),
        ("Complex", "C"),
        ("cnums", "C"),
    ] {
        assert_same(&format!(r"x\in\{name}^n"), &format!(r"x\in\mathbb{{{letter}}}^n"));
    }
}

#[test]
fn set_notation_keeps_the_kind_of_each_symbol() {
    assert_same(r"\exist x\isin A", r"\exists x\in A");
    assert_same(r"A\sub B\sube C\supe D", r"A\subset B\subseteq C\supseteq D");
    assert_same(r"A\cap B=\empty", r"A\cap B=\emptyset");
    assert_same(r"x\not\isin A", r"x\notin A");
    assert_same(r"A\not\sub B", r"A\not\subset B");
}

#[test]
fn short_arrow_names_keep_direction_and_number_of_strokes() {
    assert_same(r"\left\uarr\frac12\right\darr", r"\left\uparrow\frac12\right\downarrow");
    for (names, target) in [
        ("rarr", "rightarrow"),
        ("rArr Rarr", "Rightarrow"),
        ("larr", "leftarrow"),
        ("lArr Larr", "Leftarrow"),
        ("harr lrarr", "leftrightarrow"),
        ("hArr Harr lrArr Lrarr", "Leftrightarrow"),
        ("uarr", "uparrow"),
        ("uArr Uarr", "Uparrow"),
        ("darr", "downarrow"),
        ("dArr Darr", "Downarrow"),
    ] {
        for name in names.split_whitespace() {
            assert_same(&format!(r"a\{name} b"), &format!(r"a\{target} b"));
        }
    }
}

#[test]
fn short_arithmetic_names_keep_binary_spacing() {
    assert_same(r"x=\plusmn\sqrt a", r"x=\pm\sqrt a");
    assert_same(r"a\sdot b", r"a\cdot b");
    assert_same(r"u\bull v", r"u\bullet v");
}

#[test]
fn short_angle_brackets_grow_with_the_inner_product() {
    assert_same(r"\lang u,v\rang", r"\langle u,v\rangle");
    assert_same(r"\left\lang\frac12,x\right\rang", r"\left\langle\frac12,x\right\rangle");
    assert_same(r"\Bigl\lang a,b\Bigr\rang", r"\Bigl\langle a,b\Bigr\rangle");
}

#[test]
fn real_and_imaginary_parts_use_their_own_signs() {
    assert_same(r"z=\real z+i\image z", r"z=\Re z+i\Im z");
}

#[test]
fn infinite_limits_and_cardinals_accept_texvc_names() {
    assert_same(r"\lim_{n\to\infin}1/n=0", r"\lim_{n\to\infty}1/n=0");
    assert_same(r"\alef_0<\alefsym_1", r"\aleph_0<\aleph_1");
}

#[test]
fn explicit_space_moves_a_single_index_or_exponent() {
    let positions = |latex: &str| {
        let drawing = drawn(latex);
        let [_, Shape::Text { at: upper, .. }, Shape::Text { at: lower, .. }, Shape::Text { at: next, .. }] =
            drawing.shapes[..]
        else {
            panic!("{latex}");
        };
        [upper.x, lower.x, next.x]
    };
    let [upper, lower, next] = positions("T_i^j v");
    let [raised, lowered, after] = positions(r"T_{\,i}^{\enskip j} v");
    assert!(is_near(raised - upper, 7.0));
    assert!(is_near(lowered - lower, 14.0 / 6.0));
    assert!(is_near(after - next, 7.0));
    assert!(is_near(positions(r"T_{\mkern-4mu i}^j v")[1] - lower, -14.0 * 4.0 / 18.0));
}
