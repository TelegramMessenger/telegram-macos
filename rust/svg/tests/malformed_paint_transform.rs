use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'>{body}</svg>");
    ColorPicture::read(text.into_bytes()).expect("a picture").image(1.0).expect("an image").pixels
}

#[test]
fn a_transform_of_a_paint_with_too_many_numbers_is_ignored() {
    let filled = |paint: &str| painted(&format!("{paint}<path d='M2 2H30V24Z' fill='url(#a)'/>"));
    let stops = "<stop stop-color='#ffd43b'/><stop offset='1' stop-color='#c2255c'/>";
    let gradient = |more: &str| filled(&format!("<linearGradient id='a' {more}>{stops}</linearGradient>"));
    let pattern = |more: &str| {
        let dots = "<path d='M0 0H3V3Z' fill='#1971c2'/>";
        filled(&format!("<pattern id='a' width='6' height='6' patternUnits='userSpaceOnUse' {more}>{dots}</pattern>"))
    };
    for written in [
        "translate(0,5, 0,5), scale(0,448, 1), rotate(90)",
        "translate(0,500000, 0,500000), scale(0,714286, 1,000000), translate(-0,500000, -0,500000)",
        "rotate(90) matrix(1, 0, 0, 1, 0, 0, 0)",
        "skewX(0,5)",
    ] {
        assert!(gradient(&format!("gradientTransform='{written}'")) == gradient(""), "{written}");
        assert!(pattern(&format!("patternTransform='{written}'")) == pattern(""), "{written}");
    }
    let turned = "translate(0.5, 0.5), scale(0.448, 1), rotate(90)";
    assert!(gradient(&format!("gradientTransform='{turned}'")) != gradient(""));
    assert!(pattern("patternTransform='rotate(45 3 3)'") != pattern(""));
}
