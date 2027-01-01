use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> Drawing {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}")).drawing.unwrap()
}

fn size(latex: &str) -> [f64; 3] {
    let drawing = drawn(latex);
    [drawing.width, drawing.ascent, drawing.descent].map(|length| (length * 100.0).round() / 100.0)
}

fn starts(latex: &str) -> Vec<f64> {
    drawn(latex)
        .shapes
        .iter()
        .filter_map(|shape| match shape {
            Shape::Text { at, .. } => Some((at.x * 100.0).round() / 100.0),
            _ => None,
        })
        .collect()
}

#[test]
fn an_overlap_box_takes_no_width() {
    let width = size("x")[0];
    for lap in [r"\mathrlap", r"\mathclap", r"\mathllap", r"\rlap", r"\clap", r"\llap"] {
        assert_eq!(size(&format!("aaaa{lap}{{x}}bbbb"))[0], size("aaaabbbb")[0], "{lap}");
    }
    let [full, half, none] = [r"\mathrlap", r"\mathclap", r"\mathllap"].map(|lap| starts(&format!("aaaa{lap}{{x}}b"))[1]);
    assert!((half - (full - width / 2.0)).abs() < 0.02, "{full} {half}");
    assert!((none - (full - width)).abs() < 0.02, "{full} {none}");
}

#[test]
fn a_box_that_sticks_out_of_the_formula_is_drawn_whole() {
    let [width, ascent, descent] = size("x");
    assert_eq!(size(r"\mathrlap{x}"), [width, ascent, descent]);
    assert_eq!(size(r"\mathllap{x}"), [width, ascent, descent]);
    assert_eq!(starts(r"\mathllap{x}"), [0.0]);
    assert_eq!(size(r"\smash{\frac{a}{b}}")[1..], size(r"\frac{a}{b}")[1..]);
}

#[test]
fn a_smashed_box_takes_no_height_where_it_stands() {
    let full = size(r"\sqrt{\frac{a}{b}}");
    let smashed = size(r"\sqrt{\smash{\frac{a}{b}}}");
    assert!(smashed[1] < full[1] && smashed[2] < full[2], "{smashed:?} {full:?}");
    let top = size(r"\sqrt{\smash[t]{\frac{a}{b}}}");
    assert!(top[1] < full[1] && top[2] > smashed[2], "{top:?}");
    let bottom = size(r"\sqrt{\smash[b]{\frac{a}{b}}}");
    assert!(bottom[2] < full[2] && bottom[1] > smashed[1], "{bottom:?}");
    assert_eq!(size(r"\sqrt{\smash [tb] {\frac{a}{b}}}"), smashed);
}

#[test]
fn an_unknown_smash_option_is_refused() {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    assert!(render(r"\smash[x]{a}", &font, 20.0, Mode::Display, &[]).is_err());
    assert!(render(r"\smash[t{a}", &font, 20.0, Mode::Display, &[]).is_err());
}
