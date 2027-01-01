use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40'>{body}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    picture.image(1.0).expect("an image").pixels
}

#[test]
fn a_transform_of_the_whole_picture_turns_around_its_middle() {
    let drawn = |root: &str, body: &str| {
        let text = format!("<svg xmlns='http://www.w3.org/2000/svg' {root}>{body}</svg>");
        let mut picture = ColorPicture::read(text.into_bytes()).expect("a picture");
        picture.measure().expect("a size");
        picture.image(1.0).expect("an image").pixels
    };
    let bar = "<rect x='4' y='8' width='12' height='6' fill='red'/>";
    for (root, body) in [
        ("width='40' height='40' transform='rotate(90)matrix(1, 0, 0, 1, 0, 0)'", bar),
        ("viewBox='0 0 40 40' transform='rotate(90)matrix(1, 0, 0, 1, 0, 0)'", bar),
        ("viewBox='0 0 40 40' style='transform:rotate(90deg)'", bar),
        (
            "width='40' height='40' viewBox='5 -5 20 20' transform='rotate(90)'",
            "<rect x='7' y='-1' width='6' height='3' fill='red'/>",
        ),
    ] {
        let expected = painted("<rect x='26' y='4' width='6' height='12' fill='red'/>");
        assert!(drawn(root, body) == expected, "{root}");
    }
    let mirrored = drawn("viewBox='0 0 40 40' transform='scale(-1 1)'", bar);
    assert!(mirrored == painted("<rect x='24' y='8' width='12' height='6' fill='red'/>"));
    let corner = drawn("viewBox='0 0 40 40' transform='scale(0.5)' transform-origin='0 0'", bar);
    assert!(corner == painted("<rect x='2' y='4' width='6' height='3' fill='red'/>"));
    let moved = drawn("width='40' height='40' viewBox='0 0 20 20' transform='translate(4 5)'", bar);
    assert!(moved == painted("<rect x='12' y='21' width='24' height='12' fill='red'/>"));
    let whole = "<rect x='-9' y='-9' width='99' height='99' fill='red'/>";
    let smaller = drawn("viewBox='0 0 40 40' transform='scale(0.5)'", whole);
    assert!(smaller == painted("<rect x='10' y='10' width='20' height='20' fill='red'/>"));
    let without_a_size = drawn("transform='scale(-1 1)'", bar);
    assert!(without_a_size == drawn("", "<rect x='-16' y='8' width='12' height='6' fill='red'/>"));
}

#[test]
fn a_transform_turns_around_its_origin() {
    let turned = |more: &str| painted(&format!("<rect x='4' y='8' width='12' height='6' fill='red' {more}/>"));
    let at = |x: u8, y: u8| painted(&format!("<rect x='{x}' y='{y}' width='12' height='6' fill='red'/>"));
    for origin in [
        "transform-origin='20 20'",
        "style='transform-origin:20px 20px'",
        "transform-origin='center'",
        "transform-origin='50% 50%'",
    ] {
        assert_eq!(turned(&format!("transform='rotate(180)' {origin}")), at(24, 26), "{origin}");
    }
    let half = |more: &str| turned(&format!("transform='scale(0.5)' {more}"));
    assert_eq!(half("transform-origin='20 20'"), painted("<rect x='12' y='14' width='6' height='3' fill='red'/>"));
    assert_eq!(half("transform-origin='right top'"), painted("<rect x='22' y='4' width='6' height='3' fill='red'/>"));
    assert_eq!(half("transform-origin='top'"), painted("<rect x='12' y='4' width='6' height='3' fill='red'/>"));
    assert_eq!(half(""), painted("<rect x='2' y='4' width='6' height='3' fill='red'/>"));
}
