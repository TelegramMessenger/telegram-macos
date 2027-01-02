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
fn dollars_inside_text_set_a_formula() {
    for (written, meant) in [
        (r"\text{if $x>0$}", r"\text{if \(x>0\)}"),
        (r"x, & \text{$n$ is even}", r"x, & \text{\(n\) is even}"),
        (r"\textbf{for all $a_{1}$, $b^2$}", r"\textbf{for all \(a_{1}\), \(b^2\)}"),
        (r"\mbox{$\frac{a}{b}$ of it}", r"\mbox{\(\frac{a}{b}\) of it}"),
        (r"\text{$\text{at $t$}$}", r"\text{\(\text{at \(t\)}\)}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
        assert!(!drawn(written).contains('$'), "{written}");
    }
}

#[test]
fn spaces_after_a_command_name_in_text_are_not_drawn() {
    for (written, meant) in [
        (r"\text{a\quad b}", r"\text{a\quad{}b}"),
        (r"\text{a\S b}", r"\text{a\S{}b}"),
        (r"\text{\o  b}", r"\text{\o{}b}"),
    ] {
        assert_eq!(drawn(written), drawn(meant), "{written}");
    }
}

#[test]
fn a_dollar_without_a_partner_stays_a_dollar() {
    for latex in [r"\text{$5}", r"\text{costs $5} + \text{and $7}", r"\text{\$x\$}", r"\text{$$}", r"\text{{$}$}"] {
        assert!(drawn(latex).contains('$'), "{latex}");
    }
}
