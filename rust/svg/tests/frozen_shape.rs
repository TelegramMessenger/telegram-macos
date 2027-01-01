use telegram_svg::color::ColorPicture;

fn alpha(body: &str, x: usize, y: usize) -> u8 {
    let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"#);
    let image = ColorPicture::read(svg.into_bytes()).and_then(|picture| picture.image(1.0)).expect("a picture");
    image.pixels[(y * 40 + x) * 4 + 3]
}

fn radius(own: u32, animations: &str) -> usize {
    let body = format!(r#"<circle cx="20" cy="20" r="{own}">{animations}</circle>"#);
    (0..20).take_while(|&step| alpha(&body, 20, 20 + step) > 127).count()
}

fn grows(values: &str, more: &str) -> String {
    format!(r#"<animate fill="freeze" attributeName="r" dur="0.2s" values="{values}" {more}/>"#)
}

#[test]
fn a_path_keeps_the_shape_its_animation_ends_with() {
    let body = r#"<path d="M5 20l0 5l0 -10Z"><animate fill="freeze" attributeName="d" dur="1s" values="M5 20l0 5l0 -10Z;M5 5H35V35H5Z"/></path>"#;
    assert_eq!(alpha(body, 20, 20), 255);
}

#[test]
fn a_circle_keeps_the_radius_and_the_centre_its_animation_ends_with() {
    let body = r#"<circle cx="5" cy="5" r="1"><animate fill="freeze" attributeName="r" dur="1s" to="10"/><animate fill="freeze" attributeName="cx" dur="1s" to="20"/><animate fill="freeze" attributeName="cy" dur="1s" to="20"/></circle>"#;
    assert_eq!(alpha(body, 20, 27), 255);
}

#[test]
fn an_animation_after_another_one_gives_the_shape() {
    let chain = grows("15;0", r#"id="a""#) + &grows("0;15", r#"begin="a.end""#);
    assert_eq!(radius(15, &chain), 15);
    let late = grows("0;12", r#"begin="b.end+0.5s""#);
    let chain = late + &grows("10;0", r#"begin="a.end" id="b""#) + &grows("3;10", r#"id="a""#);
    assert_eq!(radius(3, &chain), 12);
    let after =
        grows("3;8", r#"id="a""#) + &grows("8;12", r#"begin="a.end+0.5s""#) + &grows("8;15", r#"begin="500ms""#);
    assert_eq!(radius(3, &after), 12);
}

#[test]
fn the_animation_that_begins_last_gives_the_shape() {
    let animations = grows("0;15", r#"begin="0.3s""#) + &grows("15;0", r#"begin="0s""#);
    assert_eq!(radius(15, &animations), 15);
    let animations = grows("3;12", "") + r#"<set attributeName="r" to="7" begin="1s"/>"#;
    assert_eq!(radius(3, &animations), 7);
}

#[test]
fn a_shape_stays_when_a_begin_is_not_known() {
    for begin in ["click", "z.end", "0.5s;2s", "0;a.end", "a.end"] {
        let animations = grows("15;0", "") + &grows("0;12", &format!(r#"id="a" begin="{begin}""#));
        assert_eq!(radius(9, &animations), 9, "{begin}");
    }
}

#[test]
fn a_shape_stays_when_the_end_of_the_animation_is_not_known() {
    for animation in [
        r#"<animate fill="freeze" attributeName="r" to="12"/>"#,
        r#"<animate fill="freeze" attributeName="r" values="5;12"/>"#,
        r#"<animate attributeName="r" dur="1s" to="12"/><animate fill="freeze" attributeName="r" dur="1s" additive="sum" to="2"/>"#,
        r#"<animate fill="freeze" attributeName="r" dur="1s" repeatCount="2" values="3;12"/>"#,
    ] {
        assert_eq!(radius(9, animation), 9, "{animation}");
    }
}

#[test]
fn an_endless_animation_takes_over_only_the_shape_it_starts_with() {
    let endless = |first: &str| {
        format!(
            r#"<animate attributeName="r" begin="a.end" dur="1s" repeatCount="indefinite" values="{first};9;{first}"/>"#
        )
    };
    assert_eq!(radius(1, &(grows("1;12", r#"id="a""#) + &endless("12"))), 12);
    assert_eq!(radius(15, &(grows("15;0", r#"id="a""#) + &endless("15"))), 15);
}

#[test]
fn a_shape_that_starts_again_keeps_its_own_value() {
    let body = r#"<circle cx="20" cy="20" r="3"><animate id="a" fill="freeze" attributeName="r" begin="0;a.end" dur="1s" values="0;15"/></circle>"#;
    assert_eq!(alpha(body, 20, 30), 0);
}

#[test]
fn a_shape_without_its_own_value_shows_the_one_its_animation_ends_with() {
    let circle = |animation: &str| format!(r#"<circle cx="20" cy="20">{animation}</circle>"#);
    for animation in [
        r#"<animate fill="freeze" attributeName="r" begin="0.9s" dur="0.2s" to="12"/>"#,
        r#"<animate fill="freeze" attributeName="r" dur="0.2s" values="0;12"/>"#,
        r#"<set attributeName="r" begin="1s" to="12"/>"#,
    ] {
        assert_eq!(alpha(&circle(animation), 20, 30), 255, "{animation}");
    }
    let left = r#"<animate attributeName="r" dur="1s" to="12"/>"#;
    assert_eq!(alpha(&circle(left), 20, 20), 0);
    let path = r#"<path><animate fill="freeze" attributeName="d" dur="1s" values="M5 20Z;M5 5H35V35H5Z"/></path>"#;
    assert_eq!(alpha(path, 20, 20), 255);
    let styled = r#"<circle r="2" style="fill:#f00"><animate fill="freeze" attributeName="cx" dur="1s" to="20"/><animate fill="freeze" attributeName="cy" dur="1s" to="20"/><animate fill="freeze" attributeName="r" dur="1s" to="9"/></circle>"#;
    assert_eq!(alpha(styled, 20, 27), 255);
}
