use super::support::{
    NoFonts, check, check_in, colors, colors_in, file, file_in, image, letters, render, rows_of, size,
};
use telegram_svg::color::Limits;

#[test]
fn shapes_have_exact_pixels() {
    check(
        r##"<rect x="1" y="1" width="3" height="2" fill="red"/><path d="M5 0h1v4h-1z" fill="#00f"/>"##,
        [".....B", ".RRR.B", ".RRR.B", ".....B"],
    );
    check(
        r##"<rect width="6" height="4" fill="lime"/><rect x=".5" width="1" height="1"/><polygon points="3,2 6,2 6,4 3,4" fill="#fff"/>"##,
        ["<008000ff><008000ff>GGGG", "GGGGGG", "GGGWWW", "GGGWWW"],
    );
    check(r#"<path fill-rule="evenodd" d="M0 0h6v4H0zM1 1h4v2H1z"/>"#, ["KKKKKK", "K....K", "K....K", "KKKKKK"]);
    check(r#"<path d="M0 0h6v4H0zM1 1h4v2H1z"/>"#, ["KKKKKK"; 4]);
    check(
        r#"<circle cx="3" cy="2" r="9" fill="blue"/><ellipse r="4"/><rect width="0" height="4" fill="red"/><path d=""/>"#,
        ["BBBBBB"; 4],
    );
    check(r#"<path d="M-9 2a10 10 0 1120 0 10 10 0 01-20 0"/>"#, ["KKKKKK"; 4]);
    check(
        r#"<g transform="translate(1 1) scale(2)"><rect width="1" height=".5" fill="red"/></g><rect transform="rotate(90)" x="3" y="-2" width="1" height="2"/>"#,
        ["......", ".RR...", "......", "KK...."],
    );
    check(r#"<rect x="50%" y="25%" width="50%" height="50%"/>"#, ["......", "...KKK", "...KKK", "......"]);
    check(
        r#"<rect x="5" width="-4" height="4"/><rect y="4" width="6" height="-4"/><circle r="-9"/><ellipse rx="-9" ry="-9"/><ellipse rx="0" ry="9"/>"#,
        ["......"; 4],
    );
    check(
        r#"<ellipse cx="3" cy="2" rx="9" fill="blue"/><rect width="2" height="4" rx="-1" fill="red"/>"#,
        ["RRBBBB"; 4],
    );
    check(
        r#"<circle cx="3" cy="2" rx="9" ry="9" fill="red"/><ellipse cx="3" cy="2" r="9" fill="blue"/>"#,
        ["......"; 4],
    );
    check(
        r#"<circle cx="3" cy="2" r="9" rx="0" ry="0" fill="blue"/><ellipse cx="3" cy="2" rx="0" ry="9" r="9" fill="red"/>"#,
        ["BBBBBB"; 4],
    );
    for path in ["M3 4C3 9 3 9 3 2T6 2V4z", "M3 4Q3 9 3 2S6 2 6 2V4z"] {
        check(format!(r#"<path d="{path}"/>"#), ["......", "......", "...KKK", "...KKK"])
    }
}

#[test]
fn strokes_have_caps_joins_and_dashes() {
    check(r##"<path d="M1 2h4" stroke="#00f" stroke-width="2"/>"##, ["......", ".BBBB.", ".BBBB.", "......"]);
    check(
        r#"<line x1="2" y1="2" x2="4" y2="2" stroke="blue" stroke-width="2" stroke-linecap="square"/>"#,
        ["......", ".BBBB.", ".BBBB.", "......"],
    );
    check(
        r#"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2"/>"#,
        ["BBBBBB", "BBBBBB", "BB....", "BB...."],
    );
    check(
        r#"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2" stroke-linejoin="bevel"/>"#,
        ["bBBBBB", "BBBBBB", "BB....", "BB...."],
    );
    check(
        r#"<polyline points="1,4 1,1 6,1" fill="none" stroke="blue" stroke-width="2" stroke-miterlimit="1"/>"#,
        ["bBBBBB", "BBBBBB", "BB....", "BB...."],
    );
    for (dashes, offset, row) in [
        ("2 1", "0", "BB.BB."),
        ("2,1", "1", "B.BB.B"),
        ("2 1", "-1", ".BB.BB"),
        ("1", "0", "B.B.B."),
        ("1 2 1", "0", "B..B.B"),
        ("none", "0", "BBBBBB"),
        ("0", "0", "BBBBBB"),
        ("2 -1", "0", "BBBBBB"),
    ] {
        let body = format!(
            r#"<path d="M0 1h6" stroke="blue" stroke-width="2" stroke-dasharray="{dashes}" stroke-dashoffset="{offset}"/>"#
        );
        assert_eq!(letters(&colors(&body)[1]), row, "{body}");
    }
    for (count, row) in [(1024, "B.B.B."), (1025, "BBBBBB")] {
        check(
            format!(r#"<path d="M0 2h6" stroke="blue" stroke-width="4" stroke-dasharray="{}"/>"#, "1 ".repeat(count)),
            [row; 4],
        );
    }
    check(
        r#"<rect x="1" y="1" width="4" height="2" fill="none" stroke="red" stroke-width="2" stroke-dasharray="4 2"/>"#,
        [".RRRR."; 4],
    );
    check(r#"<g transform="scale(2 1)"><path d="M.5 0v4" stroke="red"/></g>"#, ["RR...."; 4]);
}

#[test]
fn opacity_of_a_group_is_applied_once() {
    check(
        r#"<g opacity=".5"><rect width="4" height="2" fill="red"/><rect x="2" width="4" height="2" fill="blue"/></g>"#,
        ["rrbbbb", "rrbbbb", "......", "......"],
    );
    check(
        r#"<g opacity="50%"><rect width="4" height="2" fill="red"/></g><rect y="2" width="6" height="2" fill-opacity=".5"/>"#,
        ["rrrr..", "rrrr..", "kkkkkk", "kkkkkk"],
    );
    check(
        r#"<rect x="1" y="1" width="4" height="2" fill="red" stroke="blue" stroke-width="2" opacity=".5"/>"#,
        ["bbbbbb", "bbbbbb", "bbbbbb", "bbbbbb"],
    );
    check(
        r#"<rect width="6" height="4" fill="red" opacity="0"/><path d="M0 1h6" stroke="blue" stroke-width="2" stroke-opacity=".5"/>"#,
        ["bbbbbb", "bbbbbb", "......", "......"],
    );
    check(r##"<rect width="6" height="4" fill="#ff000080"/>"##, ["rrrrrr"; 4]);
}

#[test]
fn clips_and_masks_cut_away_pixels() {
    let clip = r#"<clipPath id="a"><rect x="1" y="1" width="3" height="2"/></clipPath><clipPath id="b"><path clip-rule="evenodd" d="M0 0h6v4H0zM1 1h4v2H1z"/></clipPath>"#;
    check(
        format!(r#"{clip}<rect width="6" height="4" fill="red" clip-path="url(#a)"/>"#),
        ["......", ".RRR..", ".RRR..", "......"],
    );
    check(
        format!(
            r#"{clip}<g clip-path="url('#b')"><g clip-path="url(#a)"><rect width="6" height="4"/></g><rect x="4" width="2" height="4" fill="red"/></g>"#
        ),
        ["....RR", ".....R", ".....R", "....RR"],
    );
    check(format!(r#"{clip}<rect width="6" height="4" fill="red" clip-path="url(#missing)"/>"#), ["RRRRRR"; 4]);
    check(r#"<clipPath id="a"/><rect width="6" height="4" clip-path="url(#a)"/>"#, ["......"; 4]);
    check(
        r##"<defs><rect id="r" width="2" height="4"/><clipPath id="a"><use href="#r" x="1"/><rect x="5" width="1" height="1"/></clipPath></defs><rect width="6" height="4" fill="red" clip-path="url(#a)"/>"##,
        [".RR..R", ".RR...", ".RR...", ".RR..."],
    );
    check(
        r#"<clipPath id="a" clipPathUnits="objectBoundingBox"><rect width=".5" height="1"/></clipPath><g clip-path="url(#a)"><rect x="2" width="1" height="2"/><rect x="4" width="2" height="4" fill="red"/></g>"#,
        ["..K...", "..K...", "......", "......"],
    );
    check(
        r#"<clipPath id="a" style="display:none"><rect x="1" y="1" width="3" height="2"/><rect width="6" height="4" display="none"/></clipPath><rect width="6" height="4" fill="red" clip-path="url(#a)"/>"#,
        ["......", ".RRR..", ".RRR..", "......"],
    );
    check(
        r##"<mask id="a" display="none" transform="scale(9)"><rect width="2" height="4" fill="#fff"/></mask><rect width="6" height="4" fill="red" mask="url(#a)"/>"##,
        ["RR...."; 4],
    );
    let mask = r##"<mask id="m"><rect width="2" height="4" fill="#fff"/><rect x="2" width="2" height="4" fill="#fff" fill-opacity=".5"/><rect x="4" width="2" height="4"/></mask>"##;
    check(format!(r#"{mask}<rect width="6" height="4" fill="red" mask="url(#m)"/>"#), ["RRrr.."; 4]);
    check(
        format!(
            r#"{mask}<g mask="url(#m)"><rect width="6" height="4" fill="red"/><rect width="6" height="4" fill="blue"/></g>"#
        ),
        ["BBbb.."; 4],
    );
    check(
        format!(
            r#"{}<rect width="6" height="4" fill="red" mask="url(#m)"/>"#,
            mask.replace(r#""m""#, r#""m" style="mask-type:alpha""#)
        ),
        ["RRrrRR"; 4],
    );
}

#[test]
fn reused_and_nested_pictures() {
    check(
        r##"<defs><path id="p" d="M0 0h1v1H0z"/></defs><use href="#p" x="1" y="1" fill="red"/><use xlink:href="#p" transform="translate(3 2) scale(2)" fill="blue"/><use href="#none"/>"##,
        ["......", ".R....", "...BB.", "...BB."],
    );
    check(
        r##"<symbol id="s" viewBox="0 0 1 1"><rect width="9" height="9" fill="red"/></symbol><use href="#s" x="1" y="1" width="2" height="2"/>"##,
        ["......", ".RR...", ".RR...", "......"],
    );
    check(
        r##"<symbol id="s" x="1" y="1" width="2" height="2" viewBox="0 0 1 1"><rect width="9" height="9" fill="red"/></symbol><use href="#s"/>"##,
        ["......", ".RR...", ".RR...", "......"],
    );
    check(
        r#"<svg x="1" y="1" width="2" height="2" viewBox="0 0 1 1"><rect width="9" height="1"/></svg><svg x="4" width="1" height="1" overflow="visible"><rect width="2" height="4" fill="red"/></svg>"#,
        ["....RR", ".KK.RR", ".KK.RR", "....RR"],
    );
    check(
        r#"<switch><foreignObject requiredExtensions="x"/><rect width="1" height="4" systemLanguage="xx"/><a><rect width="6" height="1" fill="red"/></a><rect width="6" height="4"/></switch>"#,
        ["RRRRRR", "......", "......", "......"],
    );
    let hidden = r#"<g display="none"><rect width="6" height="4"/></g><g visibility="hidden"><rect width="6" height="4"/><rect width="2" height="1" fill="red" visibility="visible"/></g><text x="1" y="3">Text</text>"#;
    let hidden = render(file(hidden), &NoFonts, None, 1.0, Limits::PICTURE).expect("an image").0;
    let hidden: Vec<_> = rows_of(&hidden).iter().map(|row| letters(row)).collect();
    assert_eq!(hidden, ["RR....", "......", "......", "......"]);
}

#[test]
fn the_frame_follows_the_view_box() {
    let square = r#"<rect width="2" height="2" fill="red"/>"#;
    let frame = r#"width="6" height="4" viewBox="0 0 2 2""#;
    check_in(square, [".RRRR."; 4], frame);
    check_in(square, ["RRRR.."; 4], format!(r#"{frame} preserveAspectRatio="xMinYMin""#));
    check_in(square, ["..RRRR"; 4], format!(r#"{frame} preserveAspectRatio="xMaxYMax meet""#));
    check_in(square, ["RRRRRR"; 4], format!(r#"{frame} preserveAspectRatio="none""#));
    check_in(
        r#"<rect width="2" height="1" fill="red"/>"#,
        ["RRRRRR", "RRRRRR", "......", "......"],
        format!(r#"{frame} preserveAspectRatio="xMidYMid slice""#),
    );
    for (frame, width, height) in [
        (r#"width="20" height="10""#, 20.0, 10.0),
        (r#"viewBox="5 5 30 15""#, 30.0, 15.0),
        (r#"width="60px" viewBox="0 0 30 15""#, 60.0, 30.0),
        (r#"height="100%" width="100%" viewBox="0,0,8,9""#, 8.0, 9.0),
        (r#"width="1in" height="72pt""#, 96.0, 96.0),
        ("", 5.0, 3.0),
    ] {
        let body = r#"<g transform="translate(2 2)"><path d="M1 1h5v3"/></g>"#;
        assert_eq!(size(file_in(body, frame), &NoFonts, None), Some([width, height]), "{frame}");
    }
    let larger = render(file_in(square, frame), &NoFonts, None, 2.1, Limits::PICTURE).unwrap().0;
    assert_eq!([larger.width, larger.height], [13, 9]);
}

#[test]
fn styles_follow_their_order() {
    let sheet = "<style>/* a { */ @media print { rect { fill: blue } } * { fill: blue } rect { fill: lime } .a, .b { fill: #f00 } rect.w { fill: white } #k { fill: #000 } g rect { fill: blue } .u { fill: red !important }</style>";
    check(
        format!(
            r#"{sheet}<rect fill="blue" width="1" height="4"/><rect x="1" class="x a" width="1" height="4"/><rect x="2" class="a w" width="1" height="4"/><rect x="3" id="k" class="a" width="1" height="4"/><rect x="4" id="k" style="fill:blue" width="1" height="4"/><rect x="5" class="u" style="fill:blue" width="1" height="4"/>"#
        ),
        ["GRWKBR"; 4],
    );
    check(
        r#"<g fill="red" color="blue"><rect width="1" height="4"/><rect x="1" fill="currentColor" width="1" height="4"/><rect x="2" fill="inherit" width="1" height="4"/><rect x="3" fill="wrong" width="1" height="4"/><rect x="4" fill="none" width="1" height="4"/><rect x="5" style="fill : #000 ; broken" width="1" height="4"/></g>"#,
        ["RBRR.K"; 4],
    );
    check(
        r##"<rect width="1" height="4" fill="rgb(255, 0, 0)"/><rect x="1" width="1" height="4" fill="rgb(0%,100%,0%)"/><rect x="2" width="1" height="4" fill="hsl(240 100% 50%)"/><rect x="3" width="1" height="4" fill="#F00F"/><rect x="4" width="1" height="4" fill="rgba(0,0,0,.5)"/><rect x="5" width="1" height="4" fill="RebeccaPurple"/>"##,
        ["RGBRk<663399ff>"; 4],
    );
    check(
        r#"<rect width="2" height="4" fill="url(#none) red"/><rect x="2" width="2" height="4" fill="url(#none)"/><rect x="4" width="2" height="4" fill="transparent"/>"#,
        ["RR...."; 4],
    );
    let prefixed = r#"<?xml version="1.0"?><!DOCTYPE s:svg><s:svg xmlns:s="http://www.w3.org/2000/svg" xmlns:x="x" viewBox="0 0 2 1"><x:rect width="2" height="1"/><s:rect width="1" height="1" fill="&#x72;ed"/></s:svg>"#;
    assert_eq!(letters(&rows_of(&image(prefixed).unwrap())[0]), "R.");
}

#[test]
fn gradients_have_exact_levels() {
    let stops = r##"<stop stop-color="#000"/><stop offset="1" stop-color="#fff"/>"##;
    let ramp = [13, 38, 64, 89, 115, 140, 166, 191, 217, 242];
    let reversed = [242, 217, 191, 166, 140, 115, 89, 64, 38, 13];
    let levels = |body: &str| -> Vec<u8> {
        colors_in(body, r#"viewBox="0 0 10 2""#)[0]
            .iter()
            .map(|color| u8::from_str_radix(&color[..2], 16).unwrap())
            .collect()
    };
    let linear_in = |attributes: &str, stops: &str| {
        levels(&format!(
            r#"<linearGradient id="a" {attributes}>{stops}</linearGradient><rect width="10" height="2" fill="url(#a)"/>"#
        ))
    };
    let linear = |attributes: &str| linear_in(attributes, stops);
    assert_eq!(linear(""), ramp);
    assert_eq!(linear(r#"x1="1" x2="0""#), reversed);
    assert_eq!(linear(r#"gradientUnits="userSpaceOnUse" x2="10""#), ramp);
    assert_eq!(linear(r#"gradientUnits="userSpaceOnUse" x2="100%""#), ramp);
    assert_eq!(linear(r#"gradientTransform="scale(.5 1)""#), [26, 77, 128, 179, 230, 255, 255, 255, 255, 255]);
    assert_eq!(linear(r#"x2=".5" spreadMethod="reflect""#), [26, 77, 128, 179, 230, 230, 179, 128, 77, 26]);
    assert_eq!(linear(r#"x2="50%" spreadMethod="repeat""#), [26, 77, 128, 179, 230, 26, 77, 128, 179, 230]);
    assert_eq!(
        linear_in("", r##"<stop offset=".5" stop-color="#000"/><stop offset="50%" stop-color="#fff"/>"##),
        [0, 0, 0, 0, 0, 255, 255, 255, 255, 255]
    );
    assert_eq!(linear_in("", r#"<stop offset=".5" style="stop-color:#fff"/>"#), [255; 10]);
    assert_eq!(linear(r#"x2="0""#), [255; 10]);
    assert_eq!(
        linear_in("", r##"<stop stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0"/>"##),
        reversed
    );
    assert_eq!(
        levels(&format!(
            r##"<linearGradient id="b">{stops}</linearGradient><linearGradient id="a" xlink:href="#b" x2="0" y2="1"/><path d="M0 1h10" stroke="url(#a)" stroke-width="2"/>"##
        )),
        [0; 10]
    );
    let radial = format!(
        r#"<radialGradient id="a" gradientUnits="userSpaceOnUse" cx="5" cy="0" r="5">{stops}</radialGradient><rect width="10" height="2" fill="url(#a)"/>"#
    );
    assert_eq!(levels(&radial), [231, 180, 130, 81, 36, 36, 81, 130, 180, 231]);
    check_in(radial.replace(r#"r="5""#, r#"r="2" fr="2""#), ["WWWKKKKWWW", "WWWWKKWWWW"], r#"viewBox="0 0 10 2""#);
    check(
        format!(
            r#"<linearGradient id="a">{stops}</linearGradient><path d="M0 1h6" stroke="url(#a) blue" stroke-width="2"/>"#
        ),
        ["BBBBBB", "BBBBBB", "......", "......"],
    );
    let focus = levels(&radial.replace(r#"cx="5""#, r#"cx="5" fx="2""#));
    assert_eq!(focus.iter().position(|level| level == focus.iter().min().unwrap()), Some(2));
}
