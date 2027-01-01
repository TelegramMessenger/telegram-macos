use std::time::{Duration, Instant};
use telegram_svg::color::{ColorPicture, Limits, PictureReader, PreparedTexture};

struct Grey;

impl PictureReader for Grey {
    fn picture(&self, _uri: &[u8], allows: &mut dyn FnMut(usize) -> bool) -> Option<PreparedTexture<'_>> {
        allows(4).then(|| PreparedTexture::new([1, 1], 4, &[128, 128, 128, 255]))?
    }
}

fn centre(defs: &str, body: &str) -> [u8; 4] {
    let text =
        format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><defs>{defs}</defs>{body}</svg>"##);
    let picture = ColorPicture::read(text.into_bytes()).unwrap();
    let ready = picture.with_readers(None, Some(&Grey)).unwrap();
    let (image, _) = ready.render_within(1.0, Limits::PICTURE).unwrap();
    let place = (4 * image.width + 4) * 4;
    image.pixels[place..place + 4].try_into().unwrap()
}

const PICTURES: &str = r##"<g id="a"><rect width="8" height="8" fill="#808080"/></g>
<g id="b"><rect width="8" height="8" fill="#c86432"/></g>"##;
const CARRIER: &str = r##"<g filter="url(#f)"><rect width="8" height="8" fill="#000"/></g>"##;

fn joined(join: &str) -> [u8; 4] {
    let filter = format!(
        r##"<filter id="f" x="0%" y="0%" width="100%" height="100%"><feImage href="#a" result="s" x="0" y="0" width="8" height="8"/><feImage href="#b" result="d"/>{join}</filter>"##
    );
    centre(&format!("{PICTURES}{filter}"), CARRIER)
}

#[test]
fn a_multiply_of_two_pictures_is_drawn_as_cairo_writes_it() {
    let [blue, green, red, alpha] =
        joined(r##"<feBlend in="s" in2="d" mode="multiply" color-interpolation-filters="sRGB"/>"##);
    assert_eq!(alpha, 255);
    assert!(red.abs_diff(100) <= 1 && green.abs_diff(50) <= 1 && blue.abs_diff(25) <= 1, "{red} {green} {blue}");
}

#[test]
fn a_sum_of_two_pictures_is_drawn_as_cairo_writes_it() {
    let add = r##"<feComposite in="s" in2="d" operator="arithmetic" k1="0" k2="1" k3="1" k4="0" color-interpolation-filters="sRGB"/>"##;
    assert_eq!(joined(add), [178, 228, 255, 255]);
}

#[test]
fn an_embedded_picture_in_a_blended_group_is_drawn() {
    let defs = r##"<g id="a"><image width="8" height="8" href="data:image/png;base64,AAAA"/></g><g id="b"><rect width="8" height="8" fill="#c86432"/></g>
<filter id="f" x="0%" y="0%" width="100%" height="100%"><feImage href="#a" result="s"/><feImage href="#b" result="d"/><feBlend in="s" in2="d" mode="multiply" color-interpolation-filters="sRGB"/></filter>"##;
    let [blue, green, red, _] = centre(defs, CARRIER);
    assert!(red.abs_diff(100) <= 1 && green.abs_diff(50) <= 1 && blue.abs_diff(25) <= 1, "{red} {green} {blue}");
}

#[test]
fn a_picture_that_reads_itself_ends() {
    let defs = r##"<filter id="f"><feImage href="#a" result="s"/><feImage href="#a" result="d"/><feBlend in="s" in2="d" color-interpolation-filters="sRGB"/></filter>
<g id="a" filter="url(#f)"><rect width="8" height="8" fill="#f00"/></g>"##;
    centre(defs, CARRIER);
}

#[test]
fn nested_and_repeated_pictures_are_drawn_in_short_time() {
    let mut defs = String::from(r##"<g id="g0"><rect width="2000" height="2000" fill="#123456"/></g>"##);
    for step in 1..60 {
        let last = step - 1;
        defs.push_str(&format!(
            r##"<filter id="f{step}" x="0" y="0" width="900000%" height="900000%"><feImage href="#g{last}" result="s"/><feImage href="#g{last}" result="d"/><feBlend in="s" in2="d" mode="screen" color-interpolation-filters="sRGB"/></filter><g id="g{step}" filter="url(#f{step})"><rect width="2000" height="2000"/></g>"##
        ));
    }
    let body = r##"<use href="#g59"/>"##.repeat(2000);
    let text = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="2000" height="2000"><defs>{defs}</defs>{body}</svg>"##
    );
    let picture = ColorPicture::read(text.into_bytes()).unwrap();
    let ready = picture.with_readers(None, None).unwrap();
    let start = Instant::now();
    let _ = ready.render_within(1.0, Limits::PICTURE);
    assert!(start.elapsed() < Duration::from_secs(10), "{:?}", start.elapsed());
}

fn pixel(filter_image: &str, body: &str, x: usize) -> [u8; 4] {
    let filter = format!(
        r##"<filter id="f" x="0%" y="0%" width="100%" height="100%">{filter_image}<feImage href="#b" result="d"/><feBlend in="s" in2="d" mode="multiply" color-interpolation-filters="sRGB"/></filter>"##
    );
    let text = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><defs>{PICTURES}{filter}</defs>{body}</svg>"##
    );
    let picture = ColorPicture::read(text.into_bytes()).unwrap();
    let ready = picture.with_readers(None, None).unwrap();
    let (image, _) = ready.render_within(1.0, Limits::PICTURE).unwrap();
    let place = (4 * image.width + x) * 4;
    image.pixels[place..place + 4].try_into().unwrap()
}

#[test]
fn a_blended_group_keeps_its_opacity() {
    let body = r##"<g filter="url(#f)" opacity=".5"><rect width="8" height="8"/></g>"##;
    let [blue, green, red, alpha] = pixel(r##"<feImage href="#a" result="s"/>"##, body, 4);
    assert!(alpha.abs_diff(128) <= 1, "{alpha}");
    assert!(red.abs_diff(50) <= 1 && green.abs_diff(25) <= 1 && blue.abs_diff(13) <= 1, "{red} {green} {blue}");
}

#[test]
fn a_picture_stays_inside_its_own_area() {
    for size in [r##"width="2" height="8""##, r##"width="25%" height="100%""##, r##"x="0" y="0" width="2""##] {
        let top = format!(r##"<feImage href="#a" result="s" {size}/>"##);
        assert_eq!(pixel(&top, CARRIER, 1), [25, 50, 100, 255], "{size}");
        assert_eq!(pixel(&top, CARRIER, 5), [50, 100, 200, 255], "{size}");
    }
}
