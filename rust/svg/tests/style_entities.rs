use telegram_svg::color::ColorPicture;
use telegram_svg::is_acceptable;

#[test]
fn styles_that_illustrator_keeps_in_entities_are_applied() {
    let artwork = |value: &str, body: &str| {
        format!(
            r#"<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd" [
                <!ENTITY st0 "{value}">
            ]>
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 3 2">{body}</svg>"#
        )
        .into_bytes()
    };
    let rect = r#"<rect width="3" height="2" style="&st0;"/>"#;
    let file = artwork("fill-rule:evenodd;fill:#FF0000;", rect);
    assert!(!is_acceptable(&file, false));
    assert!(is_acceptable(&file, true));
    let image = ColorPicture::read(file).unwrap().image(1.0).unwrap();
    assert_eq!(image.pixels, [0, 0, 255, 255].repeat(6));

    let long = format!("fill:{};", "a".repeat(1000));
    let file = artwork(&long, &rect.repeat(10_000));
    assert!(ColorPicture::read(file).is_err());
}
