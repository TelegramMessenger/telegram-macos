use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
    let shapes = layout.drawing.iter().flat_map(|drawing| &drawing.shapes).map(|shape| match shape {
        Shape::Text { text, size, at, .. } => {
            format!("{} {size} {at:?}", &layout.text[text.start as usize..text.end as usize])
        }
        other => format!("{other:?}"),
    });
    shapes.collect::<Vec<_>>().join("\n")
}

#[test]
fn sets_and_brakets_of_the_braket_package_are_drawn() {
    for (written, meant) in [
        (r"\Bra{\phi}", r"\left\langle\phi\right|"),
        (r"\Ket{\frac12}", r"\left|\frac12\right\rangle"),
        (r"\Braket{a|\frac{b}{2}|c}", r"\left\langle a\,\middle\vert\,\frac{b}{2}\,\middle\vert\,c\right\rangle"),
        (r"\Braket{a||b}", r"\left\langle a\,\middle\vert\,b\right\rangle"),
        (r"\set{x | x<5}", r"\{\,x\mid x<5\,\}"),
        (r"\set{x | |x|<5}", r"\{\,x\mid |x|<5\,\}"),
        (r"\Set{x | x^2<\frac12}", r"\left\{\:x\;\middle\vert\;x^2<\frac12\:\right\}"),
        (r"\Set{x \| {|x|}}", r"\left\{\:x\;\middle\Vert\;{|x|}\:\right\}"),
        (r"\newcommand{\set}[1]{(#1)} \set{a}", r"(a)"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
}
