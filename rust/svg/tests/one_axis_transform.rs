use telegram_svg::color::ColorPicture;

fn painted(transform: &str) -> Vec<u8> {
    let text = format!(
        "<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40'><rect width='10' height='10' style='transform:{transform}'/></svg>"
    );
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    picture.image(1.0).expect("an image").pixels
}

#[test]
fn a_transform_of_one_axis_leaves_the_other_one() {
    assert_eq!(painted("translateY(20px)"), painted("translate(0px,20px)"));
    assert_eq!(painted("translateX(20px)"), painted("translate(20px,0px)"));
    assert_eq!(painted("scaleX(3)"), painted("scale(3,1)"));
    assert_eq!(painted("scaleY(3)"), painted("scale(1,3)"));
}
