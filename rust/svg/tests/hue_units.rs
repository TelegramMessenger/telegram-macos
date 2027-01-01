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
