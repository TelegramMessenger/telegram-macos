use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn font() -> Font {
    Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap()
}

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

fn same(defined: &str, written: &str) {
    assert_eq!(drawn(defined), drawn(written), "{defined}");
}

fn error(latex: &str) -> Option<ErrorCode> {
    read(latex).err().map(|error| error.code)
}

#[test]
fn absolute_values_and_norms_grow_with_their_content() {
    same(r"\abs{x}", r"\left|x\right|");
    same(r"\abs{\frac{a}{b}}+1", r"\left|\frac{a}{b}\right|+1");
    same(r"\norm{v}", r"\left\Vert v\right\Vert");
    same(r"\abs*{x}", r"|x|");
    same(r"\abs x", r"\left|x\right|");
}

#[test]
fn a_quantity_takes_the_delimiters_that_follow_it() {
    same(r"\qty(\frac{a}{b})", r"\left(\frac{a}{b}\right)");
    same(r"\qty[x+(y)]", r"\left[x+(y)\right]");
    same(r"\qty|x|", r"\left|x\right|");
    assert!(error(r"\qty(x").is_some());
}

#[test]
fn brackets_of_quantum_mechanics_are_written_out() {
    same(r"\expval{A}", r"\left\langle A\right\rangle");
    same(r"\comm{A}{B}", r"\left[A,B\right]");
    same(r"\acomm{A}{B}", r"\left\{A,B\right\}");
    same(r"\ketbra{a}{b}", r"\left|a\right\rangle\left\langle b\right|");
    same(r"\ketbra{a}", r"\left|a\right\rangle\left\langle a\right|");
    same(r"\mel{n}{A}{m}", r"\left\langle n\middle|A\middle|m\right\rangle");
    same(r"\mel{n}{A}", r"\left\langle n\middle|A\middle|n\right\rangle");
    same(r"\order{x^2}", r"\mathcal{O}\left(x^2\right)");
}

#[test]
fn a_general_fraction_takes_its_brackets_rule_and_style() {
    same(r"\genfrac{}{}{}{}{a}{b}", r"\frac{a}{b}");
    same(r"\genfrac(){0pt}{}{n}{k}", r"\left({n\atop k}\right)");
    same(r"\genfrac{\{}{\}}{0pt}{0}{n}{k}", r"{\displaystyle\left\{{n\atop k}\right\}}");
    same(r"\genfrac[.{ 0 em }{2}ab", r"{\scriptstyle\left[{a\atop b}\right.}");
    same(r"x\genfrac{}{\rangle}{}{1}{a}{b}", r"x{\textstyle\left.\frac{a}{b}\right\rangle}");
    assert!(error(r"\genfrac{}{}{2pt}{}{a}{b}").is_some());
    assert!(error(r"\genfrac{}{}{}{4}{a}{b}").is_some());
}

#[test]
fn derivatives_and_vectors_of_physics_are_written_out() {
    same(r"\dv{f}{x}", r"\frac{\mathrm{d}f}{\mathrm{d}x}");
    same(r"\dv{x}", r"\frac{\mathrm{d}}{\mathrm{d}x}");
    same(r"\dv[2]{f}{x}", r"\frac{\mathrm{d}^{2}f}{\mathrm{d}x^{2}}");
    same(r"\dv*{f}{x}", r"\mathrm{d}f/\mathrm{d}x");
    same(r"\pdv{u}{t}", r"\frac{\partial u}{\partial t}");
    same(r"\pdv[2]{u}{x}", r"\frac{\partial^{2}u}{\partial x^{2}}");
    same(r"\pdv{f}{x}{y}", r"\frac{\partial^{2}f}{\partial x\partial y}");
    same(r"f(x)\dd x", r"f(x)\,\mathrm{d}x");
    same(r"\dd[3]{r}", r"\,\mathrm{d}^{3}r");
    same(r"\vb{E}+\vb*{B}", r"\mathbf{E}+\boldsymbol{B}");
    same(r"\va{a}\cdot\vu{n}", r"\vec{\mathbf{a}}\cdot\hat{\mathbf{n}}");
    same(r"\eval{x^2}_0^1", r"\left.x^2\right|_0^1");
    assert!(error(r"\dv").is_some());
    assert!(error(r"\dv[2{f}{x}").is_some());
}

#[test]
fn vector_operators_and_named_functions_are_read() {
    same(r"\grad f", r"\nabla f");
    same(r"\curl\vec{F}", r"\nabla\times\vec{F}");
    same(r"\laplacian\phi", r"\nabla^2\phi");
    same(r"\divergence\vec{F}", r"\nabla\cdot\vec{F}");
    for name in ["tr", "Tr", "rank", "erf", "Res", "PV"] {
        same(&format!(r"\{name} A"), &format!(r"\operatorname{{{name}}} A"));
    }
}

#[test]
fn commands_inside_the_arguments_are_read_too() {
    same(r"\abs{\norm{x}}", r"\left|\left\Vert x\right\Vert\right|");
    same(r"\abs{\tr A}", r"\left|\operatorname{tr}A\right|");
}

#[test]
fn a_missing_argument_is_refused() {
    assert!(error(r"\abs").is_some());
    assert!(error(r"\comm{A}").is_some());
    assert!(error(r"\abs{x").is_some());
}

#[test]
fn a_comment_and_a_control_symbol_before_a_name_are_not_expanded() {
    same("% \\abs{x}\nx", "x");
    same(r"a\\abs{x}", r"a\\ abs{x}");
}

#[test]
fn nesting_and_size_are_limited() {
    let deep = format!("{}x{}", r"\abs{".repeat(40), "}".repeat(40));
    assert_eq!(error(&deep), Some(ErrorCode::NestingTooDeep));
    let many = r"\abs{x}".repeat(5000);
    assert_eq!(error(&many), Some(ErrorCode::TooComplex));
    let shallow = format!("{}x{}", r"\abs{".repeat(10), "}".repeat(10));
    assert_eq!(error(&shallow), None);
}
