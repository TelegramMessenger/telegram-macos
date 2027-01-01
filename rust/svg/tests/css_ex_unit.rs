use telegram_svg::color::{ColorPicture, Image};

fn preview(svg: &str) -> Image {
    let picture = ColorPicture::read(svg.as_bytes().to_vec()).unwrap();
    picture.with_readers(None, None).unwrap().image(1.0).unwrap()
}

#[test]
fn a_canvas_size_in_ex_is_read_from_css_as_from_an_attribute() {
    let icon = |root: &str| {
        format!(
            "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10' {root}>\
             <rect width='10' height='10' fill='#336699'/></svg>"
        )
    };
    let expected = preview(&icon("width='40ex' height='40ex'"));
    for root in ["style='width:40ex;height:40ex'", "style='width:40EX;height:40Ex'"] {
        let actual = preview(&icon(root));
        assert_eq!((actual.width, actual.height), (expected.width, expected.height), "{root}");
        assert_eq!(actual.pixels, expected.pixels, "{root}");
    }
    let sheet = icon("").replacen('>', "><style>svg{width:40ex;height:40ex}</style>", 1);
    let actual = preview(&sheet);
    assert_eq!((actual.width, actual.height), (expected.width, expected.height));
}
