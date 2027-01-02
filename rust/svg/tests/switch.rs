use telegram_svg::color::ColorPicture;

fn first_pixel(body: &str) -> [u8; 4] {
    let file = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2">{body}</svg>"#);
    let image = ColorPicture::read(file.into_bytes()).unwrap().image(1.0).unwrap();
    image.pixels[..4].try_into().unwrap()
}

#[test]
fn a_switch_takes_the_english_child_and_passes_over_descriptions() {
    let rect = |language: &str, color: &str| format!(r#"<rect width="2" height="2" fill="{color}" {language}/>"#);
    let fallback = rect("", "blue");
    let red = [0, 0, 255, 255];
    let blue = [255, 0, 0, 255];
    for (language, expected) in
        [("en", red), ("en-GB", red), ("ru, EN-us", red), ("ru", blue), ("eng", blue), ("", blue)]
    {
        let first = rect(&format!(r#"systemLanguage="{language}""#), "red");
        assert_eq!(first_pixel(&format!("<switch>{first}{fallback}</switch>")), expected, "{language}");
    }
    let described = format!("<switch><title>t</title><desc>d</desc>{fallback}</switch>");
    assert_eq!(first_pixel(&described), blue);
}
