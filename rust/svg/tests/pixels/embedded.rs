use super::support::{Album, BlockFonts, FRAME, Photo, colors_with, file_in, letters, size};

const RED: [u8; 4] = [0, 0, 255, 255];
const WHITE: [u8; 4] = [255; 4];
const BLACK: [u8; 4] = [0, 0, 0, 255];
const ROW: &str = r#"viewBox="0 0 6 1""#;

fn image_of(attributes: &str, link: &str) -> String {
    format!(r#"<image href="{link}" {attributes}/>"#)
}

fn image(attributes: &str) -> String {
    image_of(attributes, "data:image/png;base64,AQ==")
}

fn four_colors() -> Album {
    let pixels = [RED, [0, 255, 0, 255], [255, 0, 0, 255], [0; 4]].concat();
    Album::new(vec![Photo::of_file(&[1], [2, 2], pixels)], 4)
}

fn painted(files: &[&str]) -> Album {
    let photo = |file: &&str| {
        let rows: Vec<_> = file.split('/').collect();
        let ink = |letter| match letter {
            'R' => RED,
            'G' => [0, 255, 0, 255],
            'B' => [255, 0, 0, 255],
            'K' => BLACK,
            'W' => WHITE,
            _ => panic!("no ink {letter}"),
        };
        Photo::of_file(file.as_bytes(), [rows[0].len(), rows.len()], rows.concat().chars().flat_map(ink).collect())
    };
    Album::new(files.iter().map(photo).collect(), 0)
}

fn check<const ROWS: usize>(body: impl AsRef<str>, rows: [&str; ROWS], album: &Album) {
    let drawn: Vec<_> = colors_with(&body, FRAME, Some(album)).iter().map(|row| letters(row)).collect();
    assert_eq!(drawn, rows, "{}", body.as_ref());
}

#[test]
fn embedded_pictures_have_exact_pixels() {
    let album = four_colors();
    for head in ["data:image/png;base64,", "data:image/png; base64 ,"] {
        let body = image_of(r#"width="4" height="4" image-rendering="pixelated""#, &format!("{head}AQ=="));
        check(body, ["RRGG..", "RRGG..", "BB....", "BB...."], &album);
    }
    for (attributes, rows) in [
        (r#"width="6" height="4" image-rendering="pixelated""#, [".RRGG.", ".RRGG.", ".BB...", ".BB..."]),
        (
            r#"width="6" height="4" preserveAspectRatio="none" image-rendering="pixelated""#,
            ["RRRGGG", "RRRGGG", "BBB...", "BBB..."],
        ),
        (
            r#"width="4" height="2" preserveAspectRatio="xMidYMin slice" image-rendering="pixelated""#,
            ["RRGG..", "RRGG..", "......", "......"],
        ),
        (r#"x="1" y="1""#, ["......", ".RG...", ".B....", "......"]),
    ] {
        check(image(attributes), rows, &album);
    }
    let half = image_of(r#"height="2" opacity=".5" image-rendering="pixelated""#, " data:;base64,A Q\n");
    check(half, ["r<00800080>....", "b.....", "......", "......"], &album);
    let small = image_of(r#"width="2" height="2""#, "data:image/png,%01");
    check(small, ["RG....", "B.....", "......", "......"], &album);
    let clipped = image(r#"width="2" height="2""#);
    check(
        format!(r#"<clipPath id="c"><rect width="1" height="4"/></clipPath><g clip-path="url(#c)">{clipped}</g>"#),
        ["R.....", "B.....", "......", "......"],
        &album,
    );
    let tile = image(r#"id="i" width="2" height="2" image-rendering="pixelated""#);
    check(
        format!(
            r##"<pattern id="p" width="1" height="1" patternContentUnits="objectBoundingBox"><use href="#i" transform="scale(.5)"/></pattern><defs>{tile}</defs><rect width="4" height="4" fill="url(#p)"/>"##
        ),
        ["RRGG..", "RRGG..", "BB....", "BB...."],
        &album,
    );
    assert_eq!(album.asked.get(), 10);
    for (side, look) in [("width", "crisp-edges"), ("height", "optimizeSpeed")] {
        let body = image_of(&format!(r#"{side}="4" image-rendering="{look}""#), "DATA:;BASE64,AQ==");
        check(body.replace("href", "xlink:href"), ["RRGG..", "RRGG..", "BB....", "BB...."], &album);
    }
}

#[test]
fn only_pictures_inside_of_the_file_are_asked_for() {
    let album = four_colors();
    for link in
        ["picture.png", "file:///etc/hosts", "http://127.0.0.1/a.png", "//a/b.png", "data:image/png;base64", "#i", ""]
    {
        check(image_of(r#"width="4" height="4""#, link), ["......"; 4], &album);
    }
    assert_eq!(album.asked.get(), 0);
    let damaged = image_of(r#"width="4" height="4""#, "data:,x");
    check(format!(r#"{damaged}<rect width="1" height="4" fill="red"/>"#), ["R....."; 4], &album);
    let clipped = image(r#"width="2" height="2""#);
    check(
        format!(r#"<clipPath id="c">{clipped}</clipPath><rect width="6" height="4" fill="red" clip-path="url(#c)"/>"#),
        ["......"; 4],
        &album,
    );
    let body = image(r#"width="4" height="4""#);
    let drawn: Vec<_> = colors_with(&body, FRAME, None).iter().map(|row| letters(row)).collect();
    assert_eq!(drawn, ["......"; 4]);
}

#[test]
fn an_embedded_picture_gives_the_size_of_the_file() {
    let album = four_colors();
    for (width, expected) in [("9", 9.0), ("1e6", 6.0), ("1e38", 6.0)] {
        let body = format!(r#"<rect width="6" height="4"/>{}"#, image(&format!(r#"width="{width}" height="2""#)));
        assert_eq!(size(file_in(body, ""), &BlockFonts, Some(&album)), Some([expected, 4.0]), "{width}");
    }
    let wide = file_in(image(r#"width="9000" height="2""#), "");
    assert_eq!(size(wide, &BlockFonts, Some(&album)), Some([9000.0, 2.0]));
    let own = file_in(image_of("", "data:,RGB/RGB"), "");
    assert_eq!(size(own, &BlockFonts, Some(&painted(&["RGB/RGB"]))), Some([3.0, 2.0]));
}

#[test]
fn embedded_pictures_over_the_limit_are_left_out() {
    let large = Album::new(vec![Photo::of_any_file([1, 1], WHITE.to_vec())], 1 << 25);
    check(image(r#"width="4" height="4""#), ["......"; 4], &large);
    let two = Album::new(vec![Photo::of_any_file([1, 1], RED.to_vec())], 9_000_000);
    let body = image(r#"width="1" height="1""#) + &image(r#"x="1" width="1" height="1""#);
    check(body, ["R.....", "......", "......", "......"], &two);
}

#[test]
fn smaller_and_larger_pictures_are_mixed_exactly() {
    let dots = (0..20).flat_map(|place| if place % 2 == 0 { WHITE } else { BLACK }).collect();
    let dots = Album::new(vec![Photo::of_any_file([5, 4], dots)], 0);
    let body = image(r#"width="1" height="1" preserveAspectRatio="none""#);
    assert_eq!(colors_with(body, r#"viewBox="0 0 1 1""#, Some(&dots)), [["808080ff"]]);
    let line = (0..8).flat_map(|place| if place % 4 == 2 { WHITE } else { BLACK }).collect();
    let line = Album::new(vec![Photo::of_any_file([8, 1], line)], 0);
    let body = r##"<defs><image id="i" width="8" height="1" preserveAspectRatio="none" href="data:,"/></defs><use href="#i" transform="scale(.001 1)"/><use href="#i" x="8" transform="scale(.25 1)"/>"##;
    assert_eq!(colors_with(body, ROW, Some(&line))[0][2..=3], ["404040ff", "404040ff"]);

    let album = painted(&["RG", "WKK", "WWWWKKKK", "WWKKKKKK", "RR/GG/BB/KK", "R", "B"]);
    for (attributes, name, row) in [
        (r#"width="4""#, "RG", "R<bf4000ff><40bf00ff>G.."),
        (r#"width="4" opacity=".5""#, "RG", "r<60200080><20600080><00800080>.."),
        (r#"width="1""#, "WKK", "<404040ff>....."),
        (r#"width="2""#, "WWWWKKKK", "WK...."),
        (r#"width="2" image-rendering="pixelated""#, "WWKKKKKK", "KK...."),
        (r#"width="4" visibility="hidden""#, "RG", "......"),
    ] {
        let body =
            image_of(&format!(r#"height="1" preserveAspectRatio="none" {attributes}"#), &format!("data:,{name}"));
        let drawn: Vec<_> = colors_with(body, ROW, Some(&album)).iter().map(|row| letters(row)).collect();
        assert_eq!(drawn, [row], "{attributes}");
    }
    let middle = r#"y="1" width="2" height="2" preserveAspectRatio="xMidYMid slice" image-rendering="crisp-edges""#;
    check(image_of(middle, "data:,RR/GG/BB/KK"), ["......", "GG....", "BB....", "......"], &album);
    let [below, above] = ["R", "B"].map(|name| image_of(r#"width="1" height="1""#, &format!("data:,{name}")));
    check(format!(r#"<g opacity=".5">{below}{above}</g>"#), ["b.....", "......", "......", "......"], &album);
}
