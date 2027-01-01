use telegram_svg::color::ColorPicture;

fn is_ink_in_the_middle(body: &str) -> bool {
    let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"##);
    let image = ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap();
    image.pixels[(20 * image.width + 20) * 4 + 3] == 255
}

fn square(attribute: &str, animation: &str) -> bool {
    is_ink_in_the_middle(&format!(r##"<rect width="40" height="40" {attribute}><{animation}/></rect>"##))
}

fn line(animation: &str) -> bool {
    is_ink_in_the_middle(&format!(
        r##"<path d="M0 20H40" stroke="#000" stroke-width="8" stroke-dasharray="40" stroke-dashoffset="40"><{animation}/></path>"##
    ))
}

#[test]
fn an_icon_that_draws_itself_and_stays_is_drawn() {
    assert!(line(r#"animate fill="freeze" attributeName="stroke-dashoffset" dur="0.6s" values="40;0""#));
    assert!(line(r#"animate fill="freeze" attributeName="stroke-dashoffset" begin="0.6s" dur="1s" to="0""#));
    let fade = r#"attributeName="fill-opacity" begin="0.6s" dur="0.4s" values="0;1;""#;
    assert!(square(r#"fill-opacity="0""#, &format!(r#"animate fill="freeze" {fade}"#)));
    assert!(square(r#"opacity="0""#, r#"set attributeName="opacity" begin="0.7s" to="1""#));
}

#[test]
fn an_animation_that_does_not_stay_changes_nothing() {
    let draw = r#"attributeName="stroke-dashoffset" dur="1s" values="40;0""#;
    assert!(!line(&format!("animate {draw}")));
    assert!(!line(&format!(r#"animate fill="freeze" repeatCount="indefinite" {draw}"#)));
    assert!(!line(&format!(r#"animate fill="freeze" begin="click" {draw}"#)));
    assert!(!square(r#"opacity="0""#, r#"set attributeName="opacity" dur="1s" to="1""#));
}

#[test]
fn a_frozen_animation_does_not_hide_what_is_drawn() {
    assert!(square(r#"opacity="1""#, r#"animate fill="freeze" attributeName="opacity" dur="1s" values="1;0""#));
}
