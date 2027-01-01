use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";

fn drawn(latex: &str) -> String {
    let font = Font::read(&std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()).unwrap();
    let layout = render(latex, &font, 20.0, Mode::Display, &[]).unwrap_or_else(|error| panic!("{latex}: {error:?}"));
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
fn not_draws_a_slash_over_what_has_no_negated_sign() {
    for (latex, same) in [
        (r"\not k", r"\cancel{k}"),
        (r"\not{k}+1", r"\cancel{k}+1"),
        (r"\not\partial", r"\cancel{\partial}"),
        (r"\not\!\partial\psi", r"\cancel{\partial}\psi"),
        (r"\not\!{D}_{\mu}", r"\cancel{D}_{\mu}"),
        (r"\not\! p", r"\cancel{p}"),
        (r"\not{p_1}", r"\cancel{p_1}"),
    ] {
        assert_eq!(drawn(latex), drawn(same), "{latex:?}");
    }
}

#[test]
fn a_braced_relation_is_negated_and_plain_relations_do_not_change() {
    for (latex, same) in [
        (r"a\not{=}b", r"a\neq b"),
        (r"a\not{\in} B", r"a\notin B"),
        (r"a\not=b", r"a\neq b"),
        (r"a\not\leq b", r"a\nleq b"),
    ] {
        assert_eq!(drawn(latex), drawn(same), "{latex:?}");
    }
    for latex in [r"\not", r"a\not", r"{\not}", r"\not{}", r"\not\!", r"\not\foo"] {
        assert!(read(latex).is_err(), "{latex:?}");
    }
}

#[test]
fn every_narrow_space_before_the_crossed_letter_is_skipped() {
    for latex in [
        r"\not\!\!D",
        r"\not\!\!\!D",
        r"\not \! \! D",
        r"\not\,D",
        r"\not\;D",
        r"\not\:D",
        r"\not~D",
        r"\not\negthinspace\negthinspace D",
        r"\not\negmedspace D",
        r"\not\negthickspace\!D",
        r"\not\thinspace{D}",
        r"\not\!\!{D}",
    ] {
        assert_eq!(drawn(latex), drawn(r"\cancel{D}"), "{latex:?}");
    }
}

#[test]
fn a_slash_over_nothing_visible_is_refused() {
    for latex in [
        r"\not\mathstrut",
        r"\not\quad",
        r"\not\qquad k",
        r"\not\phantom{x}",
        r"\not{\,}",
        r"\not{\!\!}",
        r"\not{~}",
        r"\not{ }",
        r"\not\ ",
        r"\not\!\!",
        r"\not{\quad}",
    ] {
        assert!(read(latex).is_err(), "{latex:?}");
    }
}
