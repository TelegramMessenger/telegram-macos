use telegram_svg::color::ColorPicture;

const HALF_TURN: [&str; 5] = ["180", "180deg", "200grad", "3.141592653589793rad", "0.5turn"];

fn icon(fill: &str) -> Vec<u8> {
    let svg = include_str!("intrinsic/circle.svg").replace("#147EA3", fill);
    let mut picture = ColorPicture::read(svg.into_bytes()).unwrap();
    picture.measure().unwrap();
    picture.image(1.0).unwrap().pixels
}

#[test]
fn hsl_hues_use_the_angle_unit() {
    let cyan = icon("#00ffff");
    let translucent = icon("hsla(180, 100%, 50%, 0.5)");
    for hue in HALF_TURN {
        assert!(icon(&format!("hsl({hue} 100% 50%)")) == cyan, "hsl {hue}");
        assert!(icon(&format!("hsla({hue}, 100%, 50%, 0.5)")) == translucent, "hsla {hue}");
    }
}

#[test]
fn oklch_hues_use_the_angle_unit() {
    let teal = icon("oklch(70% 0.1 180)");
    for hue in HALF_TURN {
        assert!(icon(&format!("oklch(70% 0.1 {hue})")) == teal, "oklch {hue}");
    }
}

#[test]
fn filter_hue_rotate_accepts_angle_units_regardless_of_case() {
    let filtered = |angle: &str| {
        let svg = format!(
            r##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#ff0000" filter="hue-rotate({angle})"/></svg>"##
        );
        let picture = ColorPicture::read(svg.into_bytes()).unwrap();
        picture.image(1.0).unwrap().pixels
    };
    let expected = filtered("180deg");
    assert_ne!(expected, filtered("0deg"));
    for angle in ["200GRAD", "200Grad", "3.141592653589793RAD", "3.141592653589793Rad", "0.5TURN", "0.5Turn"] {
        assert_eq!(filtered(angle), expected, "{angle}");
    }
}
