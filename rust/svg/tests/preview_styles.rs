use telegram_svg::color::{ColorPicture, FontFace, FontMetrics, FontReader, FontStyle};

fn alpha(body: &str, x: usize, y: usize) -> u8 {
    let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40">{body}</svg>"#);
    let picture = ColorPicture::read(svg.into_bytes()).and_then(|picture| picture.image(1.0));
    picture.map_or(0, |image| image.pixels[(y * 40 + x) * 4 + 3])
}

#[test]
fn a_shape_with_a_filter_that_is_not_in_the_file_is_drawn() {
    let body = r##"<rect width="20" height="20" filter="url(#none)"/>"##;
    assert_eq!(alpha(body, 10, 10), 255);
}

#[test]
fn css_translate_rotate_and_scale_move_a_shape() {
    let moved = r##"<rect width="10" height="10" style="translate: 20px 20px"/>"##;
    assert_eq!(alpha(moved, 25, 25), 255);
    assert_eq!(alpha(moved, 5, 5), 0);
    let turned = r##"<rect x="20" width="10" height="10" style="rotate: 90deg"/>"##;
    assert_eq!(alpha(turned, 35, 25), 0);
    assert_eq!(alpha(turned, 5, 25), 0);
    let turned = r##"<rect x="0" y="-20" width="10" height="10" style="rotate: 90deg"/>"##;
    assert_eq!(alpha(turned, 15, 5), 255);
    let grown = r##"<rect width="10" height="10" style="scale: 3"/>"##;
    assert_eq!(alpha(grown, 25, 25), 255);
}

#[test]
fn a_style_property_in_capitals_is_read() {
    let body = r##"<rect width="20" height="20" style="FILL:none"/>"##;
    assert_eq!(alpha(body, 10, 10), 0);
}

struct Square;
impl FontFace for Square {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
    }
    fn glyph(&self, scalar: char) -> Option<u32> {
        Some(u32::from(scalar))
    }
    fn advance(&self, _: u32) -> f32 {
        1.0
    }
    fn kerning(&self, _: u32, _: u32) -> f32 {
        0.0
    }
    fn outline(&self, _: u32) -> Vec<Vec<[f32; 2]>> {
        Vec::new()
    }
}
struct Squares;
impl FontReader for Squares {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(Square)]
    }
}

#[test]
fn underline_and_line_through_are_drawn() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80"><text x="0" y="40" font-size="40" text-decoration="underline line-through">a</text></svg>"##;
    let picture = ColorPicture::read(svg.to_vec()).expect("a picture");
    let image = picture.with_font_reader(&Squares).and_then(|picture| picture.image(1.0)).expect("pixels");
    assert_eq!(image.pixels[(44 * 80 + 20) * 4 + 3], 255);
    assert_eq!(image.pixels[(30 * 80 + 20) * 4 + 3], 255);
    assert_eq!(image.pixels[(20 * 80 + 20) * 4 + 3], 0);
}

fn lined(body: &str) -> (u8, u8) {
    let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80">{body}</svg>"#);
    let picture = ColorPicture::read(svg.into_bytes()).expect("a picture");
    let image = picture.with_font_reader(&Squares).and_then(|picture| picture.image(1.0)).expect("pixels");
    (image.pixels[(44 * 80 + 20) * 4 + 3], image.pixels[(30 * 80 + 20) * 4 + 3])
}

#[test]
fn a_style_of_none_replaces_the_underline_of_the_attribute() {
    let body = r##"<text y="40" font-size="40" text-decoration="underline" style="text-decoration:none">a</text>"##;
    assert_eq!(lined(body), (0, 0));
}

#[test]
fn a_style_of_none_replaces_the_underline_of_the_sheet() {
    let body = r##"<style>a{text-decoration:underline}</style><a style="text-decoration:none"><text y="40" font-size="40">a</text></a>"##;
    assert_eq!(lined(body), (0, 0));
}

#[test]
fn a_style_line_through_replaces_the_underline_of_the_attribute() {
    let body =
        r##"<text y="40" font-size="40" text-decoration="underline" style="text-decoration:line-through">a</text>"##;
    assert_eq!(lined(body), (0, 255));
}

#[test]
fn a_part_with_none_keeps_the_underline_of_its_text() {
    let body = r##"<text y="40" font-size="40" text-decoration="underline"><tspan style="text-decoration:none">a</tspan></text>"##;
    assert_eq!(lined(body), (255, 0));
}

#[test]
fn the_underline_of_stroked_letters_is_one_box() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" width="220" height="100"><text y="60" font-size="100" stroke="#fff" stroke-width="2" text-decoration="underline">aa</text></svg>"##;
    let picture = ColorPicture::read(svg.to_vec()).expect("a picture");
    let image = picture.with_font_reader(&Squares).and_then(|picture| picture.image(1.0)).expect("pixels");
    for x in [99, 100] {
        assert_eq!(image.pixels[(70 * 220 + x) * 4..][..4], [0, 0, 0, 255]);
    }
}

#[test]
fn an_animated_shape_is_not_drawn_at_its_css_start() {
    let body = r##"<style>@keyframes pop{to{scale:1}}</style><rect width="20" height="20" style="scale:0;animation:pop 1s forwards"/>"##;
    assert_eq!(alpha(body, 10, 10), 255);
}

#[test]
fn css_rotate_accepts_angle_units_regardless_of_case() {
    for angle in ["90DEG", "90Deg", "100GRAD", "0.25TURN", "1.57079633RAD"] {
        let moved = format!(r##"<rect x="0" y="-20" width="10" height="10" style="rotate: {angle}"/>"##);
        assert_eq!(alpha(&moved, 15, 5), 255, "{angle}");
        assert_eq!(alpha(&moved, 5, 5), 0, "{angle}");
    }
    let bad = r##"<rect x="0" y="0" width="10" height="10" style="rotate: 90DEGfoo"/>"##;
    assert_eq!(alpha(bad, 5, 5), 255);
}
