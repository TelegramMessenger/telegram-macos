use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40'>{body}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    picture.image(1.0).expect("an image").pixels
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
