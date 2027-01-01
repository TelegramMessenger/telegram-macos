use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'>{body}</svg>");
    ColorPicture::read(text.into_bytes()).expect("a picture").image(1.0).expect("an image").pixels
}

#[test]
fn a_variable_that_the_file_does_not_set_has_its_fallback() {
    let shape = |look: &str| painted(&format!("<path d='M4 4H28V24Z' {look}/>"));
    let expected = shape("fill='#b88cd9' stroke='#6e2e9e' stroke-width='3'");
    for look in [
        "fill='var(--fill-0, #B88CD9)' stroke='var(--stroke-0, #6E2E9E)' stroke-width='var(--width, 3)'",
        "fill='var(--a,var( --b , rgb(184, 140, 217) ))' stroke='VAR(--c,#6e2e9e)' stroke-width='3'",
        "style='fill:var(--fill-0, #B88CD9);stroke:var(--stroke-0, #6E2E9E) !important;stroke-width:3' stroke='red'",
    ] {
        assert!(shape(look) == expected, "{look}");
    }
    let sheet = "<style>.a{fill:var(--fill-0, #B88CD9);stroke:var(--b, #6e2e9e);stroke-width:3}</style>";
    assert!(painted(&format!("{sheet}<path class='a' d='M4 4H28V24Z'/>")) == expected);
    let sized = painted("<rect style='width:var(--w, 12px);height:var(--h, 8px)'/>");
    assert!(sized == painted("<rect width='12' height='8'/>"));
    assert!(shape("fill='var(--fill-0)'") == shape(""));
}
