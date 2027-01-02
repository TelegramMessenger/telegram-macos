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
fn numbers_and_units_of_siunitx_are_typeset() {
    for (written, meant) in [
        (r"\SI{9.8}{m/s^2}", r"9.8\,\mathrm{m/s^2}"),
        (r"\qty{5}{\kilo\metre}", r"5\,\mathrm{km}"),
        (r"\SI[per-mode=symbol]{3}{\metre\per\second\squared}", r"3\,\mathrm{m\,s^{-2}}"),
        (r"\si{kg.m}", r"\mathrm{kg\,m}"),
        (r"\unit{\mega\hertz}", r"\mathrm{MHz}"),
        (r"\num{1.5e-3}", r"1.5\times 10^{-3}"),
        (r"\num{3,14 +- 0,01}", r"3{,}14 \pm 0{,}01"),
        (r"\num{e6}", r"10^{6}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
    for latex in [r"\si{\furlong}", r"\SI{1}", r"\qty{x}"] {
        assert!(read(latex).is_err(), "{latex}");
    }
}

#[test]
fn a_slanted_fraction_is_a_raised_and_a_lowered_part() {
    for (written, meant) in [
        (r"\nicefrac{1}{2}", r"{{}^{1}\!/_{2}}"),
        (r"\sfrac{m}{s^2}x", r"{{}^{m}\!/_{s^2}}x"),
        (r"\nicefrac[\mathrm]{a}{b}^2", r"{{}^{a}\!/_{b}}^2"),
        (r"x_\nicefrac12", r"x_{{}^{1}\!/_{2}}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
}
