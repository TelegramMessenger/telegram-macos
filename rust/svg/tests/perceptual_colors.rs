use telegram_svg::color::ColorPicture;

fn pixel(fill: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='4' height='4'><rect width='4' height='4' fill='{fill}'/></svg>");
    let picture = ColorPicture::read(text.into_bytes()).expect("a picture");
    picture.image(1.0).expect("an image").pixels[..4].to_vec()
}

fn same(fill: &str, named: &str) {
    let (drawn, expected) = (pixel(fill), pixel(named));
    assert!(drawn.iter().zip(&expected).all(|(left, right)| left.abs_diff(*right) <= 1), "{fill}: {drawn:?} for {expected:?}");
}

#[test]
fn oklab_and_oklch_paint_the_colour_they_name() {
    same("oklch(95% 0.15 108)", "#f8f676");
    same("oklch(62.7955% 0.257683 29.2339)", "#ff0000");
    same("OKLCH(0.627955 64.42075% 29.2339deg)", "#ff0000");
    same("oklab(86.644% -0.233888 0.179498)", "#00ff00");
    same("oklab(0.452014 -8.11425% -77.882%)", "#0000ff");
    same("oklch(100% 0 0)", "#ffffff");
    same("oklch(62.7955% 0.257683 29.2339 / 50%)", "#ff000080");
}
