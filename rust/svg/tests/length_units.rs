use telegram_svg::color::ColorPicture;

fn read(body: &str) -> ColorPicture {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' {body}</svg>");
    ColorPicture::read(text.into_bytes()).expect("a picture")
}

fn painted(body: &str) -> Vec<u8> {
    read(&format!("width='40' height='40'>{body}")).image(1.0).expect("an image").pixels
}

#[test]
fn a_length_reads_the_same_in_capital_letters() {
    assert_eq!(read("width='36PT' height='2EM'>").size, Some([48.0, 32.0]));
    for length in ["12px", "9pt", "1pc", "3mm", ".3cm", ".125in", "1.5em", "2ex", "30%"] {
        let capital = length.to_uppercase();
        let sides = |length: &str| painted(&format!("<rect x='5' y='5' width='{length}' height='{length}'/>"));
        assert!(sides(&capital) == sides(length), "{capital}");
        let line = |length: &str| painted(&format!("<path d='M5 20H35' stroke='red' style='stroke-width:{length}'/>"));
        assert!(line(&capital) == line(length), "{capital}");
    }
    let styled = |unit: &str| painted(&format!("<rect style='width:20{unit};height:10{unit}'/>"));
    assert!(styled("PX") == styled("px"));
}
