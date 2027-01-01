use telegram_svg::color::ColorPicture;

fn is_ink_in_the_middle(body: &str) -> bool {
    let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"##);
    let image = ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap();
    image.pixels[(20 * image.width + 20) * 4 + 3] == 255
}

fn lines(group: &str, inside: &str) -> bool {
    is_ink_in_the_middle(&format!(r##"<g stroke="#000" stroke-width="8" stroke-dasharray="40" {group}>{inside}</g>"##))
}

fn line(animation: &str) -> String {
    format!(r##"<path d="M0 20H40"><{animation}/></path>"##)
}

const DRAW: &str = r#"animate fill="freeze" attributeName="stroke-dashoffset" dur="0.6s" values="40;0""#;

#[test]
fn a_line_that_takes_its_hidden_value_from_a_group_is_drawn() {
    let hidden = r#"stroke-dashoffset="40""#;
    assert!(lines(hidden, &line(DRAW)));
    assert!(lines(hidden, &format!("<g><g>{}</g></g>", line(DRAW))));
    assert!(lines(hidden, &format!(r##"<g><{DRAW}/><path d="M0 20H40"/></g>"##)));
    assert!(lines(r#"style="stroke-dashoffset: 40""#, &line(DRAW)));
    let fade = r#"animate fill="freeze" attributeName="stroke-opacity" dur="1s" to="1""#;
    assert!(lines(r#"stroke-opacity="0""#, &line(fade)));
    assert!(lines(r#"stroke-opacity="0""#, &line(r#"set attributeName="stroke-opacity" to="1""#)));
}

#[test]
fn only_the_animated_line_of_a_group_is_drawn() {
    let still = r##"<path d="M0 20H40"/>"##;
    assert!(!lines(r#"stroke-dashoffset="40""#, still));
    assert!(!lines(r#"stroke-dashoffset="40""#, &format!(r##"<path d="M0 0H1"><{DRAW}/></path>{still}"##)));
}

#[test]
fn a_group_value_stays_when_the_animation_does_not() {
    let hidden = r#"stroke-dashoffset="40""#;
    assert!(!lines(hidden, &line(r#"animate attributeName="stroke-dashoffset" dur="1s" values="40;0""#)));
    assert!(lines("", &line(r#"animate fill="freeze" attributeName="stroke-opacity" dur="1s" to="0""#)));
    assert!(!lines(r#"opacity="0""#, &line(r#"animate fill="freeze" attributeName="opacity" dur="1s" to="1""#)));
}
