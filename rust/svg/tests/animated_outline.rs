use telegram_svg::color::ColorPicture;

fn is_ink_in_the_middle(path: &str) -> bool {
    let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{path}</svg>"##);
    let image = ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap();
    image.pixels[(20 * image.width + 20) * 4 + 3] == 255
}

fn animated(outline: &str, animation: &str) -> bool {
    is_ink_in_the_middle(&format!(r##"<path fill="#000" d="{outline}"><animate {animation}/></path>"##))
}

const SQUARE: &str = "M10 10H30V30H10Z";
const CORNER: &str = "M0 0H5V5H0Z";

#[test]
fn a_path_with_an_empty_outline_shows_the_first_frame_of_its_animation() {
    let frames = format!(r#"attributeName="d" dur="20s" values="{SQUARE};{CORNER}""#);
    assert!(animated("", &frames));
    assert!(animated("", &format!(r#"{frames} begin="0s""#)));
    assert!(animated("", &format!(r#"{frames} begin="-10s""#)));
}

#[test]
fn an_animation_does_not_replace_an_outline_or_start_early() {
    let frames = format!(r#"attributeName="d" dur="20s" values="{SQUARE};{CORNER}""#);
    assert!(!animated(CORNER, &frames));
    assert!(!animated("", &format!(r#"{frames} begin="2s""#)));
    assert!(!animated("", &format!(r#"attributeName="opacity" values="{SQUARE}""#)));
}
