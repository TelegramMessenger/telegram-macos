use telegram_svg::color::ColorPicture;

fn columns(clips: &str, shape: &str) -> Vec<usize> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='100' height='100'>{clips}{shape}</svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    let image = picture.image(1.0).expect("an image");
    (0..image.width).filter(|column| image.pixels[(50 * image.width + column) * 4 + 3] > 127).collect()
}

#[test]
fn the_clip_of_a_clip_path_ignores_its_transform_and_box_units() {
    let outer = "<clipPath id='o'><rect width='40' height='100'/></clipPath>";
    let moved = "<clipPath id='c' clip-path='url(#o)' transform='translate(30 0)'><rect width='50' height='100'/></clipPath>";
    let all = "<rect width='100' height='100' fill='red' clip-path='url(#c)'/>";
    assert_eq!(columns(&format!("{outer}{moved}"), all), (30..40).collect::<Vec<_>>());
    let boxed = "<clipPath id='c' clip-path='url(#o)' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath>";
    let narrow = "<rect x='10' width='80' height='100' fill='red' clip-path='url(#c)'/>";
    assert_eq!(columns(&format!("{outer}{boxed}"), narrow), (10..40).collect::<Vec<_>>());
}
