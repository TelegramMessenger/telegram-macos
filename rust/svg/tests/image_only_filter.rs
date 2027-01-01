use std::time::{Duration, Instant};
use telegram_svg::color::{ColorPicture, Limits};

fn centre(filter: &str) -> [u8; 4] {
    let text = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8">
<rect width="8" height="8" fill="#0f0"/>
<filter id="f" x="0%" y="0%" width="100%" height="100%">{filter}</filter>
<g id="a"><rect width="8" height="8" fill="#f00"/></g>
<g filter="url(#f)"><rect width="8" height="8" fill="#000"/></g>
</svg>"##
    );
    let picture = ColorPicture::read(text.into_bytes()).unwrap();
    let ready = picture.with_readers(None, None).unwrap();
    let (image, _) = ready.render_within(1.0, Limits::PICTURE).unwrap();
    let place = (4 * image.width + 4) * 4;
    image.pixels[place..place + 4].try_into().unwrap()
}

#[test]
fn a_filter_of_its_own_pictures_does_not_show_the_shape_that_carries_it() {
    let pictures = r##"<feImage href="#a" result="source"/><feImage href="#a" result="destination"/>"##;
    let cairo_multiply = r##"<feBlend in="source" in2="destination" mode="multiply"/>"##;
    let cairo_add = r##"<feComposite in="source" in2="destination" operator="arithmetic" k2="1" k3="1"/>"##;
    for join in [cairo_multiply, cairo_add] {
        assert_ne!(centre(&format!("{pictures}{join}")), [0, 0, 0, 255], "{join}");
    }
}

#[test]
fn a_filter_that_also_reads_the_shape_still_shows_it() {
    let filter = r##"<feImage href="#a" result="paper"/><feBlend in="SourceGraphic" in2="paper" mode="multiply"/>"##;
    assert_eq!(centre(filter), [0, 0, 0, 255]);
}

#[test]
fn a_long_filter_of_pictures_with_many_users_is_read_in_short_time() {
    let mut filter: String = (0..4000).map(|index| format!(r##"<feImage href="#a" result="p{index}"/>"##)).collect();
    filter.extend((0..4000).map(|_| r##"<feBlend in="p3999" in2="p3998"/>"##));
    let users = r##"<rect width="8" height="8" filter="url(#f)"/>"##.repeat(200);
    let text = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><filter id="f">{filter}</filter>{users}</svg>"##
    );
    let picture = ColorPicture::read(text.into_bytes()).unwrap();
    let ready = picture.with_readers(None, None).unwrap();
    let start = Instant::now();
    ready.render_within(1.0, Limits::PICTURE).unwrap();
    assert!(start.elapsed() < Duration::from_secs(10), "{:?}", start.elapsed());
}
