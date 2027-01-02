use telegram_svg::color::{ColorPicture, Image};

fn preview(root: &str, body: &str) -> Image {
    let text = format!("<svg xmlns='http://www.w3.org/2000/svg' {root}>{body}</svg>");
    ColorPicture::read(text.into_bytes()).unwrap().with_readers(None, None).unwrap().image(1.0).unwrap()
}

#[test]
fn lengths_in_rem_and_quarters_of_a_millimeter_are_read() {
    let drawn = |size: &str, line: &str| {
        let line = format!("<path d='M2 8H30' font-size='20' stroke='#336699' stroke-width='{line}'/>");
        preview(&format!("width='{size}' height='{size}' viewBox='0 0 32 32'"), &line)
    };
    let expected = drawn("32", "4");
    for (size, line) in [("2rem", "0.25rem"), ("2REM", ".2em"), ("2em", "0.25Rem")] {
        let actual = drawn(size, line);
        assert_eq!((actual.width, actual.height), (32, 32), "{size}");
        assert!(actual.pixels == expected.pixels, "{size} {line}");
    }
    let plain = preview("width='32' height='32'", "<rect x='8' width='15' height='15'/>");
    for body in
        ["<rect x='.5rem' width='15.875Q' height='15.875q'/>", "<rect style='x:.5rem;width:15.875q;height:15px'/>"]
    {
        assert!(preview("style='width:2rem;height:2rem'", body).pixels == plain.pixels, "{body}");
    }
}

#[test]
fn a_canvas_of_the_size_of_the_window_has_the_size_of_its_view() {
    let body = "<circle cx='20' cy='10' r='9' fill='#336699'/>";
    let expected = preview("viewBox='0 0 40 20'", body);
    for root in ["width='100vw' height='100vh'", "style='width:100vw;height:100VH'", "width='100dvw' height='100vmin'"]
    {
        let actual = preview(&format!("{root} viewBox='0 0 40 20'"), body);
        assert_eq!((actual.width, actual.height), (40, 20), "{root}");
        assert!(actual.pixels == expected.pixels, "{root}");
    }
    let view = preview("viewBox='0 0 40 20'", "<rect width='50vw' height='100vh'/>");
    assert!(view.pixels == preview("viewBox='0 0 40 20'", "<rect width='20' height='20'/>").pixels);
}
