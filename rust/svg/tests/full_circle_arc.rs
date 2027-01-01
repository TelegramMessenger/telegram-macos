use telegram_svg::color::{ColorPicture, Image};

fn draw(path: &str) -> Image {
    let svg = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="600" height="600"><path fill="#000" d="{path}"/></svg>"##
    );
    ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap()
}

fn is_ink(image: &Image, x: usize, y: usize) -> bool {
    image.pixels[(y * image.width + x) * 4 + 3] == 255
}

#[test]
fn an_arc_that_ends_next_to_its_start_is_a_full_circle() {
    let image = draw(
        "M364.800000 26.700000 A240.300000 240.300000 0 1 1 364.797597 26.700000 L364.800000 267.000000 A0.000000 0.000000 0 1 0 364.800000 267.000000 z",
    );
    for (x, y) in [(320, 40), (590, 267), (320, 490), (140, 267), (220, 130)] {
        assert!(is_ink(&image, x, y), "{x} {y}");
    }
}

#[test]
fn a_short_arc_between_the_same_points_stays_short() {
    let image = draw("M364.800000 26.700000 A240.300000 240.300000 0 0 0 364.797597 26.700000 L300 300 L500 300 z");
    assert!(!is_ink(&image, 140, 267));
    assert!(is_ink(&image, 380, 280));
}

#[test]
fn an_arc_of_a_very_large_radius_is_a_straight_edge() {
    let image = draw("M20 20 A1e10 1e10 0 0 1 180 20 L180 180 L20 180 z");
    assert!(is_ink(&image, 60, 140));
    assert!(is_ink(&image, 100, 170));
}
