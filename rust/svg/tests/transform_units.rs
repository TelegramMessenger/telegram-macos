use telegram_svg::color::ColorPicture;

fn painted(attributes: &str) -> Vec<u8> {
    let source = format!("<svg xmlns='http://www.w3.org/2000/svg' width='64' height='64'><rect {attributes}/></svg>");
    ColorPicture::read(source.into_bytes()).unwrap().image(1.0).unwrap().pixels
}

fn transformed(style: &str) -> Vec<u8> {
    painted(&format!("x='8' y='12' width='12' height='6' style='{style}'"))
}

#[test]
fn css_angles_turn_an_icon_around_its_origin() {
    let expected = painted("x='34' y='10' width='6' height='12'");
    for angle in ["90deg", ".25turn", "100grad", "1.57079633rad"] {
        let style = format!("transform-origin:24px 24px;transform:translate(4px,2px) rotate({angle})");
        assert!(transformed(&style) == expected, "{angle}");
    }
    for skew in ["skewX", "skewY"] {
        let render = |angle: &str| transformed(&format!("transform:translate(4px,2px) {skew}({angle})"));
        let degrees = render("45deg");
        for angle in [".125turn", "50grad", "0.7853981634rad"] {
            assert!(render(angle) == degrees, "{skew}({angle})");
        }
    }
}

#[test]
fn percentage_scales_keep_the_icon_in_view() {
    let expected = painted("x='8' y='24' width='6' height='9'");
    for scale in ["scale(.5,1.5)", "scale(50%,150%)", "scaleX(50%) scaleY(150%)"] {
        let style = format!("transform:translate(4px,6px) {scale}");
        assert!(transformed(&style) == expected, "{scale}");
    }
}
