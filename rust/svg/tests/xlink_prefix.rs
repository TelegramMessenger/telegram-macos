use telegram_svg::color::ColorPicture;

fn inked(text: &str) -> usize {
    let picture = ColorPicture::read(text.as_bytes().to_vec()).expect("a picture");
    let image = picture.image(1.0).expect("an image");
    image.pixels.as_chunks::<4>().0.iter().filter(|pixel| pixel[3] > 127).count()
}

#[test]
fn a_link_of_the_xlink_namespace_counts_under_any_prefix() {
    let as_python_writes_it = "<ns0:svg xmlns:ns0='http://www.w3.org/2000/svg' xmlns:ns1='http://www.w3.org/1999/xlink' width='20' height='20'><ns0:defs><ns0:rect id='a' width='5' height='5'/></ns0:defs><ns0:use ns1:href='#a' x='3'/></ns0:svg>";
    assert_eq!(inked(as_python_writes_it), 25);
    let declared_on_the_link = "<svg xmlns='http://www.w3.org/2000/svg' width='20' height='20'><defs><rect id='a' width='5' height='5'/></defs><use l:href='#a' xmlns:l='http://www.w3.org/1999/xlink'/></svg>";
    assert_eq!(inked(declared_on_the_link), 25);
    let another_namespace = "<svg xmlns='http://www.w3.org/2000/svg' xmlns:l='urn:other' width='20' height='20'><defs><rect id='a' width='5' height='5'/></defs><use l:href='#a'/></svg>";
    assert_eq!(inked(another_namespace), 0);
}
