use telegram_svg::color::ColorPicture;

fn solid(body: &str) -> Vec<(usize, usize)> {
    let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"#);
    let image = ColorPicture::read(svg.into_bytes()).and_then(|picture| picture.image(1.0)).expect("a picture");
    let places = (0..40).flat_map(|y| (0..40).map(move |x| (x, y)));
    places.filter(|&(x, y)| image.pixels[(y * 40 + x) * 4 + 3] > 127).collect()
}

fn square(own: &str, animations: &str) -> Vec<(usize, usize)> {
    solid(&format!(r#"<rect width="10" height="10" {own}>{animations}</rect>"#))
}

fn still(transform: &str) -> Vec<(usize, usize)> {
    square(&format!(r#"transform="{transform}""#), "")
}

fn moves(kind: &str, values: &str, more: &str) -> String {
    format!(
        r#"<animateTransform attributeName="transform" type="{kind}" dur="0.2s" fill="freeze" values="{values}" {more}/>"#
    )
}

#[test]
fn a_shape_that_grows_from_nothing_is_shown() {
    assert_eq!(square(r#"transform="scale(0)""#, &moves("scale", "0;2", "")), still("scale(2)"));
}

#[test]
fn the_last_transform_replaces_the_own_one() {
    let turned = square(r#"transform="translate(20 20)""#, &moves("translate", "0 0;5 7", ""));
    assert_eq!(turned, still("translate(5 7)"));
    let added = square("", &moves("rotate", "0 5 5;45 5 5", ""));
    assert_eq!(added, still("rotate(45 5 5)"));
}

#[test]
fn a_sum_is_applied_on_the_own_transform() {
    let moved = square(r#"transform="translate(10 0)" style="opacity:1""#, &moves("scale", "1;2", r#"additive="sum""#));
    assert_eq!(moved, still("translate(10 0) scale(2)"));
    let gone_to = r#"<animateTransform attributeName="transform" dur="1s" fill="freeze" to="20" additive="sum"/>"#;
    assert_eq!(square(r#"transform="translate(4)""#, gone_to), still("translate(20)"));
}

#[test]
fn a_chain_ends_with_the_animation_that_begins_last() {
    let chain = moves("translate", "0;20", r#"begin="a.end""#) + &moves("translate", "0;5", r#"id="a""#);
    assert_eq!(square("", &chain), still("translate(20)"));
    let both = moves("translate", "0;20", "") + &moves("scale", "0;2", r#"begin="1s" additive="sum""#);
    assert_eq!(square("", &both), still("translate(20) scale(2)"));
}

#[test]
fn a_loop_that_starts_from_nothing_keeps_the_frozen_transform() {
    let grown = moves("scale", "0;2", "")
        + &moves("rotate", "0 5 5;360 5 5", r#"additive="sum" repeatCount="indefinite" begin="1s""#);
    assert_eq!(square(r#"transform="scale(0)""#, &grown), still("scale(2)"));
}

#[test]
fn other_transforms_stay_as_they_are_written() {
    let own = r#"transform="translate(3 4)""#;
    let written = still("translate(3 4)");
    let looped = moves("rotate", "45;90", r#"repeatCount="indefinite""#);
    let gone = r#"<animateTransform attributeName="transform" type="scale" dur="1s" to="3"/>"#;
    let clicked = moves("scale", "1;3", r#"begin="click""#);
    let wrong = moves("scale", "1;big", "");
    for animations in [looped.as_str(), gone, &clicked, &wrong] {
        assert_eq!(square(own, animations), written, "{animations}");
    }
}
