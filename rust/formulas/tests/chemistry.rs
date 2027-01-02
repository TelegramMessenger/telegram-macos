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
fn chemical_formulas_of_ce_are_typeset() {
    for (written, meant) in [
        (r"\ce{H2O}", r"\mathrm{H_{2}O}"),
        (r"\ce{2H2 + O2 -> 2H2O}", r"\mathrm{2\,H_{2} + O_{2} \longrightarrow 2\,H_{2}O}"),
        (r"\ce{2 H2O}", r"\mathrm{2\,H_{2}O}"),
        (r"\ce{N2 + 3H2 <=> 2NH3}", r"\mathrm{N_{2} + 3\,H_{2} \rightleftharpoons 2\,NH_{3}}"),
        (r"\ce{SO4^2- + Ba^{2+} -> BaSO4 v}", r"\mathrm{SO_{4}^{2-} + Ba^{2+} \longrightarrow BaSO_{4} \downarrow}"),
        (r"\ce{Na+ + Cl-}", r"\mathrm{Na^{+} + Cl^{-}}"),
        (r"\ce{CaCO3 ->[\Delta] CaO + CO2 ^}", r"\mathrm{CaCO_{3} \xrightarrow{\Delta} CaO + CO_{2} \uparrow}"),
        (r"\ce{A ->[H2O][heat] B}", r"\mathrm{A \xrightarrow[heat]{H_{2}O} B}"),
        (r"\ce{CuSO4*5H2O}", r"\mathrm{CuSO_{4}\cdot 5\,H_{2}O}"),
        (r"\ce{(NH4)2SO4(aq)}", r"\mathrm{(NH_{4})_{2}SO_{4}(aq)}"),
        (r"\ce{CH2=CH-CH3}", r"\mathrm{CH_{2}{=}CH{-}CH_{3}}"),
        (r"\ce{^{14}C}", r"\mathrm{{}^{14}C}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
}

#[test]
fn an_unfinished_ce_is_not_a_stop() {
    for latex in [r"\ce{}", r"\ce{^}", r"\ce{_}", r"\ce{->[}", r"\ce{$}", r"\ce{2}"] {
        let _ = read(latex);
    }
    assert!(read(r"\ce").is_err());
}
