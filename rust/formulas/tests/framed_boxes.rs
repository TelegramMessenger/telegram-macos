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

#[test]
fn framebox_is_a_frame_around_text_like_fbox() {
    for content in ["x+1", "ab", r"\alpha"] {
        assert_eq!(drawn(&format!(r"\framebox{{{content}}}")), drawn(&format!(r"\fbox{{{content}}}")), "{content}");
    }
}

#[test]
fn a_framed_color_box_takes_two_colors_and_keeps_the_frame_and_text() {
    for colors in ["{red}{blue}", "{#ff0000}{yellow}", "{red}{white}"] {
        assert_eq!(drawn(&format!(r"\fcolorbox{colors}{{x+1}}")), drawn(r"\fbox{x+1}"), "{colors}");
    }
    assert_eq!(drawn(r"a\fcolorbox{red}{blue}{b}c"), drawn(r"a\fbox{b}c"));
    assert_eq!(drawn(r"\frac{\fcolorbox{red}{blue}{1}}{2}"), drawn(r"\frac{\fbox{1}}{2}"));
    for latex in [r"\fcolorbox", r"\fcolorbox{red}", r"\fcolorbox{red}{blue}{"] {
        assert!(render(latex, &font(), 20.0, Mode::Display, &[]).is_err(), "{latex}");
    }
}
