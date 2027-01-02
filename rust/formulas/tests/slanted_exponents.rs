use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn left_of_script(latex: &str) -> f64 {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let drawing = render(latex, &font, 20.0, Mode::Display, &[]).unwrap().drawing.unwrap();
    let scripts = drawing.shapes.iter().filter_map(|shape| match shape {
        Shape::Text { size, at, .. } if *size < 20.0 => Some(at.x),
        _ => None,
    });
    scripts.fold(f64::MAX, f64::min)
}

#[test]
fn an_exponent_clears_the_slant_of_its_letter() {
    for (letter, least) in [("V", 4.0), ("Y", 4.0), ("T", 2.5), ("P", 2.5), ("f", 1.5)] {
        let [exponent, index] = ["^", "_"].map(|mark| left_of_script(&format!("{letter}{mark}2")));
        assert!(exponent - index >= least, "{letter}: {exponent} {index}");
    }
    assert!(left_of_script("xV^2") - left_of_script("xV_2") >= 4.0);
    for base in ["2", "x+1"] {
        assert_eq!(left_of_script(&format!("{base}^2")), left_of_script(&format!("{base}_2")), "{base}");
    }
}
