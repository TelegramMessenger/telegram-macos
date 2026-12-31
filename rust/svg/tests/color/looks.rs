use super::cases::random;
use std::thread;
use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Family, Ink, Kind, Look, Name, Paint, Tint, Tree};

const RED: Tint = [0.0, 0.0, 1.0, 1.0];
const BLUE: Tint = [1.0, 0.0, 0.0, 1.0];
const LIME: Tint = [0.0, 1.0, 0.0, 1.0];
const TAN: Tint = [140.0 / 255.0, 180.0 / 255.0, 210.0 / 255.0, 1.0];

fn tree(body: &str) -> Tree {
    Tree::read(format!("<svg>{body}</svg>").into_bytes()).expect("a tree")
}

fn look(tree: &Tree, index: usize) -> Look {
    let mut look = tree.elements()[index].parent().map_or(Look::PLAIN, |parent| look(tree, parent));
    look.read(tree, &tree.declarations(index, |_| true).expect("declarations"), [30.0, 40.0]);
    look
}

fn fill(body: &str) -> Ink {
    let tree = tree(body);
    let last = tree.elements().iter().rposition(|element| element.kind == Kind::Rect).expect("a rectangle");
    look(&tree, last).fill.ink
}

#[test]
fn the_rule_with_the_most_weight_wins() {
    let body = |rules: &str| format!("<style>{rules}</style><rect class='a b' id='c' fill='red'/>");
    for (rules, expected) in [
        ("", RED),
        ("*{fill:blue}", BLUE),
        ("rect{fill:blue}*{fill:lime}", BLUE),
        (".a{fill:blue}rect{fill:lime}", BLUE),
        (".a{fill:lime}.b{fill:blue}", BLUE),
        (".a.b{fill:blue}.b{fill:lime}rect.a{fill:lime}", BLUE),
        ("#c{fill:blue}rect.a.b{fill:lime}", BLUE),
        ("#c{fill:lime}*{fill:blue!important}", BLUE),
        (".x{fill:lime}rect#d{fill:lime}g{fill:lime}g .a{fill:lime}.a:hover{fill:lime}", RED),
        ("/* } */.a/**/{fill:/*lime*/blue}", BLUE),
        ("@media print{.a{fill:lime}}@import 'x';.x,.a{fill:blue}", BLUE),
        (".a{fill:blue", BLUE),
    ] {
        assert_eq!(fill(&body(rules)), Ink::Tint(expected), "{rules}");
    }
}

#[test]
fn a_rule_may_name_the_elements_around() {
    let body = |rules: &str| {
        let rect = "<rect class='e' fill='red'/>";
        format!("<style>{rules}</style><g class='a x' id='d'><g class='b'><g>{rect}</g></g></g>")
    };
    for (rules, expected) in [
        (".a rect{fill:blue}", BLUE),
        ("#d .b\n\t.e{fill:blue}", BLUE),
        ("svg>g.a.x#d > .b>g> *{fill:blue}", BLUE),
        (".a > g rect{fill:blue}", BLUE),
        (".a g>.e{fill:blue}.b .e{fill:lime}.e{fill:lime}", BLUE),
        ("#d *{fill:blue}.a .b .e{fill:lime}", BLUE),
        (".a .e{fill:lime}.b .e{fill:blue}", BLUE),
        (".a>.e{fill:lime}.b .a .e{fill:lime}g g g g .e{fill:lime}rect .e{fill:lime}.a.b .e{fill:lime}", RED),
        (">.e{fill:lime}.a> >.e{fill:lime}.e>{fill:lime}.a+.e{fill:lime}.a:hover .e{fill:lime}", RED),
    ] {
        assert_eq!(fill(&body(rules)), Ink::Tint(expected), "{rules}");
    }
}

#[test]
fn rules_for_a_linked_element_end_at_the_link() {
    for (selector, expected) in [
        (".b path", BLUE),
        ("#b>path", BLUE),
        ("g path", BLUE),
        ("path", BLUE),
        (".a path", RED),
        (".a>.b>path", RED),
        ("defs path", RED),
        (".c path", RED),
    ] {
        let file = format!(
            "<svg width='9' height='9'><style>{selector}{{fill:blue}}</style><defs><g class='a'>\
            <g class='b' id='b'><path d='M0 0H9V9H0' fill='red'/></g></g></defs><use class='c' href='#b'/></svg>"
        );
        let image = ColorPicture::read(file.into_bytes()).and_then(|picture| picture.image(1.0)).expect("an image");
        assert_eq!(image.pixels[..4], expected.map(|part| (part * 255.0) as u8), "{selector}");
    }
}

#[test]
fn inherit_brings_back_the_look_of_the_element_around() {
    let read = |rules: &str| {
        let rect = "<rect fill='red' stroke='red' font-size='3'/>";
        let tree =
            tree(&format!("<style>{rules}</style><g class='a' fill='blue' font-size='9'><g class='b'>{rect}</g></g>"));
        let look = look(&tree, 4);
        (look.fill.ink, look.stroke.map(|paint| paint.ink), look.font_size)
    };
    let blue = Ink::Tint(BLUE);
    for (rules, expected) in [
        (".a rect{fill:none;stroke:tan}.a .b rect{fill:inherit;stroke:none}", (blue, Some(Ink::None), 3.0)),
        (
            "rect{fill:lime!important}.b rect{fill:INHERIT!important;stroke:inherit;font-size:inherit}",
            (blue, None, 9.0),
        ),
        (".b rect{fill:inherit}.a .b rect{fill:lime}", (Ink::Tint(LIME), Some(Ink::Tint(RED)), 3.0)),
    ] {
        assert_eq!(read(rules), expected, "{rules}");
    }
}

#[test]
fn a_style_wins_over_rules_that_are_not_important() {
    let body =
        |style: &str| format!("<style>#c{{fill:lime;stroke:tan!important}}</style><rect id='c' style='{style}'/>");
    assert_eq!(fill(&body("")), Ink::Tint(LIME));
    assert_eq!(fill(&body("fill:red;fill:blue")), Ink::Tint(BLUE));
    assert_eq!(fill(&body("fill:red ! important;fill:blue")), Ink::Tint(RED));
    assert_eq!(fill(&body("/* fill:tan; */fill : blue /* */ ;x")), Ink::Tint(BLUE));
    let tree = tree(&body("stroke:red;fill:currentColor;color:rgb(210 180 140)"));
    let look = look(&tree, 2);
    assert_eq!(look.stroke, Some(Paint { ink: Ink::Tint(TAN), server: None }));
    assert_eq!(look.fill.tint(look.color), Some(TAN));
}

#[test]
fn links_lead_to_the_first_element_with_the_name() {
    let tree = tree(
        "<g id='a&amp;b'/><use href='#a&#38;b'/><g id='a&amp;b'/><use xlink:href='#x'/><rect fill='url( \"#a&amp;b\" ) red'/>",
    );
    assert_eq!(tree.element(b"a&b"), Some(1));
    assert_eq!([2, 4].map(|index| tree.link(index)), [Some(1), None]);
    let fill = look(&tree, 5).fill;
    assert_eq!((fill.ink, fill.server.and_then(|server| server.target)), (Ink::Tint(RED), Some(1)));
}

#[test]
fn text_is_kept_in_its_place() {
    let tree = tree(
        "skipped<text font-family='x, monospace' font-size='2em'>a<tspan font-size='50%'>&lt;</tspan> <![CDATA[&]]></text>",
    );
    let texts = tree.elements().iter().enumerate().filter(|(_, element)| element.kind == Kind::Characters);
    let texts: Vec<_> = texts.map(|(index, element)| (tree.text_of(index), element.parent())).collect();
    assert_eq!(texts, [(&b"a"[..], Some(1)), (b"<", Some(3)), (b" ", Some(1)), (b"&", Some(1))]);
    assert_eq!(tree.children(1).collect::<Vec<_>>(), [2, 3, 5, 6]);
    let look = look(&tree, 3);
    assert_eq!((look.font_size, look.letters.family), (16.0, Family::Mono));
}

#[test]
fn a_picture_has_a_size_or_has_to_be_measured() {
    let size =
        |attributes: &str| ColorPicture::read(format!("<svg {attributes}/>").into_bytes()).map(|picture| picture.size);
    for (attributes, expected) in [
        ("width='20' height='1in'", Ok(Some([20.0, 96.0]))),
        ("viewBox='0 0 20 40'", Ok(Some([20.0, 40.0]))),
        ("viewBox='0 0 20 40' width='5'", Ok(Some([5.0, 10.0]))),
        ("viewBox='0 0 20 40' width='100%' height='5'", Ok(Some([2.5, 5.0]))),
        ("viewBox='0 0 1e-20 1e30' width='1e30'", Err(Error::Refused)),
        ("viewBox='0 0 20 0' width='20'", Ok(None)),
        ("", Ok(None)),
    ] {
        assert_eq!(size(attributes), expected, "{attributes}");
    }
}

#[test]
fn the_background_of_a_picture_is_painted() {
    let white = [255; 4];
    for (attributes, inside, expected) in [
        ("style='background:#fff'", "", white),
        ("style='max-width:9px;background-color: white;'", "", white),
        ("style='background:rgb(255, 255, 255) none;background-color:light-dark(#fff, #000)'", "", white),
        ("id='a'", "<style>#a{background:#fff}svg{background:red}</style>", white),
        ("style='background:rgba(255,255,255,.4)'", "", [102; 4]),
        ("style='background:#fff'", "<rect width='9' height='9' fill='blue'/>", [255, 0, 0, 255]),
        (
            "style='background:#fff'",
            "<rect width='9' height='9' fill='blue' style='mix-blend-mode:difference'/>",
            [255, 0, 0, 255],
        ),
        ("", "", [0; 4]),
        ("background='#fff'", "", [0; 4]),
        ("style='background:#fff;background:none'", "", [0; 4]),
        ("", "<svg style='background:#fff'/><g style='background:#fff'><path d='M0 0'/></g>", [0; 4]),
    ] {
        let file = format!("<svg viewBox='0 0 9 5' width='9' height='9' {attributes}>{inside}</svg>");
        let image = ColorPicture::read(file.into_bytes()).and_then(|picture| picture.image(1.0)).expect("an image");
        let expected = if inside.contains("rect") { [white, expected] } else { [expected; 2] };
        assert_eq!([&image.pixels[..4], &image.pixels[4 * 9 * 4..][..4]], expected, "{attributes} {inside}");
    }
}

#[test]
fn what_is_too_large_is_refused() {
    let is_read = |text: String| Tree::read(text.into_bytes()).is_ok();
    let spaces = (1 << 23) - "<svg></svg>".len();
    assert!(is_read(format!("<svg>{}</svg>", " ".repeat(spaces))));
    assert!(!is_read(format!("<svg>{}</svg>", " ".repeat(spaces + 1))));
    assert!(is_read(format!("<svg>{}</svg>", "<a/>".repeat((1 << 17) - 1))));
    assert!(!is_read(format!("<svg>{}</svg>", "<a/>".repeat(1 << 17))));
    let pieces = |count: usize| tree(&format!("<text>{}</text>", "a<?b?>".repeat(count))).elements().len();
    assert_eq!([1 << 17, (1 << 17) + 1].map(pieces), [(1 << 17) + 2; 2]);
}

#[test]
fn no_declarations_are_given_over_the_limit() {
    for (selector, costs) in [(".a", &[14, 8, 18][..]), (".b .a", &[14, 8, 18, 8])] {
        let tree = tree(&format!("<style>{selector}{{fill:red}}</style><g class='b'><rect class='a'/></g>"));
        let mut asked = Vec::new();
        let ask = |cost| {
            asked.push(cost);
            true
        };
        assert!(tree.declarations(3, ask).is_some());
        assert_eq!(asked, costs);
        for refused in 0..costs.len() {
            let mut places = 0..;
            assert!(tree.declarations(3, |_| places.next() != Some(refused)).is_none());
        }
    }
}

#[test]
fn every_child_knows_its_parent() {
    let mut count = 0;
    for tree in random(1, 2000).into_iter().filter_map(|case| Tree::read(case.data).ok()) {
        let mut parents = vec![None; tree.elements().len()];
        for index in 0..tree.elements().len() {
            tree.children(index).for_each(|child| parents[child] = Some(index));
        }
        assert!(parents.iter().copied().eq(tree.elements().iter().map(|element| element.parent())));
        count += parents.len();
    }
    assert!(count > 5000, "{count}");
}

#[test]
fn deep_documents_fit_a_small_stack() {
    let read = || {
        let tree = tree(&format!("{}{}", "<g id='a'>".repeat(255), "</g>".repeat(255)));
        (tree.elements().len(), tree.attribute(255, Name::Id).map(<[u8]>::len))
    };
    let thread = thread::Builder::new().stack_size(64 << 10).spawn(read).expect("a thread");
    assert_eq!(thread.join().expect("a result"), (256, Some(1)));
}
