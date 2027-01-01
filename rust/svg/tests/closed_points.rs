use telegram_svg::color::ColorPicture;

fn painted(body: &str) -> Vec<u8> {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' width='32' height='32'>{body}</svg>");
    ColorPicture::read(text.into_bytes()).expect("a picture").image(1.0).expect("an image").pixels
}

#[test]
fn a_closed_point_is_drawn_with_the_ends_of_its_line() {
    let line = |data: &str, more: &str| {
        painted(&format!("<path d='{data}' fill='none' stroke='#1971c2' stroke-width='6' {more}/>"))
    };
    for end in ["round", "square"] {
        let cap = format!("stroke-linecap='{end}'");
        let dots = line("M8 8h0M24 8h0M24 24h0", &cap);
        assert!(dots != line("", &cap));
        assert!(line("M8 8zM24 8zM24 24z", &cap) == dots, "{end}");
        assert!(line("m8 8zm16 0zm0 16z", &cap) == dots, "{end}");
        assert!(line("M8 8H24zz", &cap) == line("M8 8H24z", &cap), "{end}");
        assert!(line("M8 8", &cap) == line("", &cap), "{end}");
    }
    assert!(line("M8 8z", "") == line("", ""));
}
