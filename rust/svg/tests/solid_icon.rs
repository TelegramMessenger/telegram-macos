use telegram_svg::color::{ColorPicture, Image};

fn preview(svg: &str) -> Image {
    let picture = ColorPicture::read(svg.as_bytes().to_vec()).unwrap();
    picture.with_readers(None, None).unwrap().image(1.0).unwrap()
}

#[test]
fn a_solid_icon_keeps_its_margins_when_css_sets_the_canvas_size() {
    for (svg, side, length) in
        [(include_str!("intrinsic/width.svg"), "width", 32), (include_str!("intrinsic/height.svg"), "height", 28)]
    {
        let expected = preview(svg);
        let attribute = format!("{side}=\"{length}\"");
        let inline = svg.replace(&attribute, &format!("style='{side}:{length}px'"));
        let sheet = svg.replacen('>', &format!("><style>svg{{{side}:{length}px}}</style>"), 1);
        for styled in [inline, sheet.replace(&attribute, &format!("{side}='12'"))] {
            let actual = preview(&styled);
            assert_eq!((actual.width, actual.height), (expected.width, expected.height), "{styled}");
            assert_eq!(actual.pixels, expected.pixels, "{styled}");
        }
    }
}
