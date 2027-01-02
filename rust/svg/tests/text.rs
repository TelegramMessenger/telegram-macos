use std::cell::{Cell, RefCell};
use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Family, FontFace, FontMetrics, FontReader, FontStyle, Image, Limits, Stats};

struct BlockFont;
impl FontFace for BlockFont {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
    }
    fn glyph(&self, s: char) -> Option<u32> {
        "abcdefAV\u{EA}\u{1EBF} \u{A0}".contains(s).then_some(u32::from(s))
    }
    fn advance(&self, _: u32) -> f32 {
        1.0
    }
    fn kerning(&self, a: u32, b: u32) -> f32 {
        if a == 65 && b == 86 { -1.0 } else { 0.0 }
    }
    fn outline(&self, g: u32) -> Vec<Vec<[f32; 2]>> {
        if g == 32 || g == 160 {
            return Vec::new();
        }
        let h = if g == 0x1EBF { 2.0 } else { 1.0 };
        let c = [[0.0, 0.0], [0.0, h], [1.0, h], [1.0, 0.0], [0.0, 0.0]];
        vec![std::iter::once(c[0]).chain(c.windows(2).flat_map(|p| [p[0], p[1], p[1]])).collect()]
    }
}
struct BlockFonts;
impl FontReader for BlockFonts {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(BlockFont)]
    }
}
fn fnv(i: &Image) -> u64 {
    let b = (i.width as u32)
        .to_le_bytes()
        .into_iter()
        .chain((i.height as u32).to_le_bytes())
        .chain(i.pixels.iter().copied());
    b.fold(0xCBF2_9CE4_8422_2325u64, |h, v| (h ^ u64::from(v)).wrapping_mul(0x100_0000_01B3))
}
#[test]
fn text_matches_swift_byte_for_byte_and_requires_fonts() {
    let cases = [
        (
            r#"viewBox="0 0 8 4" font-size="1""#,
            r#"<text x="1" y="2">aa a</text><text x="1 4" y="1 2 3" fill="red">abc</text>"#,
            [0xebafb9df8fe1ca65, 0xf9aeab0c4529376a, 0xe5ba5a07404a7103, 0xab3ceff5d4e07291],
        ),
        (
            r#"viewBox="0 0 8 4" font-size="1""#,
            r#"<text x="0 1 2 3" y="1">a<tspan x="5" fill="red">bc</tspan>d</text>"#,
            [0xc5c215970dee88e5, 0xef2b31bd4edd1f6a, 0xaf2c3e02d483f103, 0x479523ea0f4ccc38],
        ),
        (
            r#"viewBox="0 0 8 4" font-size="1""#,
            r#"<text x="4" y="1" text-anchor="middle">ab</text><text x="8" y="2" text-anchor="end">abc</text><text x="8" y="3" direction="rtl">a</text>"#,
            [0xfbaed732894cf3e5, 0x633a47accb956f6a, 0xf00997b791eef103, 0x646a1dd34b113948],
        ),
        (
            r#"viewBox="0 0 8 4" font-size="1""#,
            r#"<text y="1" textLength="7">abc</text><text y="2" textLength="6" lengthAdjust="spacingAndGlyphs">abc</text><text y="3" x="8" text-anchor="end" textLength="5">ab</text>"#,
            [0xecd97e1c155601e5, 0xbbb5dfddbb060f6a, 0x1276362fe724f103, 0x03471513f517487e],
        ),
        (
            r#"viewBox="0 0 8 4" font-size="1""#,
            r#"<text y="1">bAV<tspan fill="red">AV</tspan></text><text y="3">ae&#x302;be&#x302;&#x301;b</text>"#,
            [0x05cf23620e4ad965, 0x9d592e46e5d1c76a, 0x60769d2d5a317103, 0x3a85be3f29189bf3],
        ),
        (
            r#"viewBox="0 0 8 12" font-size="4""#,
            r#"<text y="8" baseline-shift="super">a<tspan baseline-shift="sub">b</tspan><tspan dominant-baseline="middle">c</tspan></text>"#,
            [0x9509b7e42b45c11b, 0xb4472f9e15762d80, 0xd5abbbbc5bc9b29d, 0xa845e2f9c94c7100],
        ),
        (
            r##"viewBox="0 0 8 4" font-size="1""##,
            r##"<linearGradient id="g"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient><text y="1" fill="url(#g)">ab<tspan>cd</tspan></text><clipPath id="c"><text x="1" y="2" fill="none">a b</text></clipPath><rect width="8" height="4" fill="red" clip-path="url(#c)"/><mask id="m"><text x="1" y="3" fill="#fff">a b</text></mask><rect width="8" height="4" fill="blue" mask="url(#m)"/>"##,
            [0xcdf523c35bdcc3e5, 0x238951922004ef6a, 0x2d57638dbf06f103, 0xbe407a13cef3b498],
        ),
        (
            r#"viewBox="0 0 6 4""#,
            r#"<marker id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse" orient="90"><text y="1" font-size="1" fill="red">a</text></marker><path d="M3 1h1" marker-start="url(#m)" filter="drop-shadow(1px 1px blue)"/>"#,
            [0x8f0baeb703778b10, 0xd6825ba25114fb6b, 0xdeffc25ad2125126, 0xe6aca7818d9926ca],
        ),
    ];
    for (frame, body, exp) in cases {
        let p =
            ColorPicture::read(format!(r#"<svg xmlns="http://www.w3.org/2000/svg" {frame}>{body}</svg>"#).into_bytes())
                .unwrap();
        assert_eq!(p.image(1.0), Err(Error::LeftOut));
        let sized = p.with_font_reader(&BlockFonts).unwrap();
        let m = f64::from(sized.size[0].max(sized.size[1]));
        assert_eq!([64.0 / m, 256.0 / m, 1024.0 / m, 1.25].map(|s| fnv(&sized.image(s).unwrap())), exp, "{body}");
    }
}
#[test]
fn letters_share_the_budget_and_take_the_fonts_and_paints_of_their_spans() {
    let lim = |work| Limits { work, bytes: 1 << 20 };
    let m = r#"<svg viewBox="0 0 6 4"><marker overflow="visible" id="m" markerWidth="1" markerHeight="1"><rect width="1" height="1" fill="red"/></marker><path d="M0 0h.5h.5h.5h.5h.5h2.5" fill="none" marker-mid="url(#m)" marker-end="url(#m)"/></svg>"#;
    let mi = ColorPicture::read(m.as_bytes().to_vec()).unwrap().image_within(1.0, lim(6000)).unwrap();
    assert_eq!(&mi.pixels[20..24], &[0, 0, 255, 255]);

    let c = r#"<svg viewBox="0 0 6 4"><linearGradient id="g" x2="6" gradientUnits="userSpaceOnUse"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient><marker overflow="visible" id="m" markerWidth="2" markerHeight="1" markerUnits="userSpaceOnUse"><text y="1" font-size="1" filter="drop-shadow(0 1px lime)" fill="context-fill">ab</text></marker><path d="M1 1h1" style="fill:url(#g)" stroke-width="0" marker-end="url(#m)"/></svg>"#;
    let cp = ColorPicture::read(c.as_bytes().to_vec()).unwrap();
    let ci = cp.with_font_reader(&BlockFonts).unwrap().image(1.0).unwrap();
    assert_eq!(
        (&ci.pixels[32..40], &ci.pixels[56..64]),
        (&[0, 0, 255, 255, 255, 0, 0, 255][..], &[0, 255, 0, 255, 0, 255, 0, 255][..])
    );

    struct SansOnly;
    impl FontReader for SansOnly {
        fn fonts(&self, s: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            if s.family == Family::Sans { vec![Box::new(BlockFont)] } else { Vec::new() }
        }
    }
    let f = r#"<svg viewBox="0 0 8 12" font-size="4"><text x="0" y="8" font-family="serif"><tspan font-family="sans-serif">a</tspan></text><text x="4" y="8" font-family="serif" baseline-shift="super"><tspan font-family="sans-serif">a</tspan></text></svg>"#;
    let fp = ColorPicture::read(f.as_bytes().to_vec()).unwrap();
    let fi = fp.with_font_reader(&SansOnly).unwrap().image(1.0).unwrap();
    assert_eq!(
        (&fi.pixels[160..164], &fi.pixels[240..244], &fi.pixels[48..52]),
        (&[0, 0, 0, 255][..], &[0, 0, 0, 255][..], &[0, 0, 0, 0][..])
    );

    let l = r#"<svg viewBox="0 0 8 4" font-size="1"><text y="1" textLength="4"><tspan textLength="4"><tspan textLength="4">ab </tspan></tspan></text></svg>"#;
    let lp = ColorPicture::read(l.as_bytes().to_vec()).unwrap();
    let ls = lp.with_font_reader(&BlockFonts).unwrap();
    assert_eq!(
        (ls.image_within(1.0, lim(640)).unwrap().pixels[3], ls.image_within(1.0, lim(644)).unwrap().pixels[3]),
        (0, 255)
    );

    let inv =
        r#"<svg viewBox="0 0 8 4" font-size="1"><text y="1" fill="none">a<tspan fill="red">b</tspan></text></svg>"#;
    let ip = ColorPicture::read(inv.as_bytes().to_vec()).unwrap();
    let is = ip.with_font_reader(&BlockFonts).unwrap();
    assert_eq!(
        (&is.image_within(1.0, lim(464)).unwrap().pixels[4..8], &is.image_within(1.0, lim(560)).unwrap().pixels[4..8]),
        (&[0, 0, 0, 0][..], &[0, 0, 255, 255][..])
    );

    let mix = format!(
        r#"<svg viewBox="0 0 6 4" font-size="1"><marker overflow="visible" id="m" markerWidth="1" markerHeight="1"><rect width="1" height="1" fill="red"/></marker><text y="2">{}</text><path d="M0 0h5" fill="none" marker-end="url(#m)"/></svg>"#,
        "a".repeat(185)
    );
    let mp = ColorPicture::read(mix.into_bytes()).unwrap();
    assert_eq!(
        &mp.with_font_reader(&BlockFonts).unwrap().image_within(1.0, lim(6000)).unwrap().pixels[20..24],
        &[0, 0, 0, 0]
    );

    let mut nosize = ColorPicture::read(b"<svg><text y=\"1\">a</text></svg>".to_vec()).unwrap();
    assert_eq!(nosize.measure(), Err(Error::LeftOut));
    assert!(nosize.with_font_reader(&BlockFonts).is_err());
}

#[test]
fn markers_filtered_text_and_todhri_compositions_match_swift() {
    let lim = Limits { work: 6000, bytes: 1 << 20 };
    let m = r#"<svg viewBox="0 0 6 4"><marker overflow="visible" id="m" markerWidth="1" markerHeight="1"><rect width="1" height="1" fill="red"/></marker><path d="M0 0h.5h.5h.5h.5h.5h2.5" fill="none" marker-mid="url(#m)" marker-end="url(#m)"/></svg>"#;
    let m0 = ColorPicture::read(m.as_bytes().to_vec()).unwrap();
    let md = ColorPicture::read(m.replace("<marker", "<defs><text>a</text></defs><marker").into_bytes()).unwrap();
    let flt = r#"<svg viewBox="0 0 4 24"><text x="1" y="1" font-size="1" rotate="90" textLength="20" lengthAdjust="spacingAndGlyphs" filter="brightness(1)">a<tspan font-size="16"/></text></svg>"#;
    let flti =
        ColorPicture::read(flt.as_bytes().to_vec()).unwrap().with_font_reader(&BlockFonts).unwrap().image(1.0).unwrap();
    struct TodhriFont;
    impl FontFace for TodhriFont {
        fn metrics(&self) -> FontMetrics {
            FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
        }
        fn glyph(&self, s: char) -> Option<u32> {
            matches!(s, '\u{105D2}' | '\u{105DA}' | '\u{105C9}' | '\u{105E4}').then_some(u32::from(s))
        }
        fn advance(&self, _: u32) -> f32 {
            1.0
        }
        fn kerning(&self, _: u32, _: u32) -> f32 {
            0.0
        }
        fn outline(&self, g: u32) -> Vec<Vec<[f32; 2]>> {
            if matches!(g, 0x105C9 | 0x105E4) { BlockFont.outline(u32::from('a')) } else { Vec::new() }
        }
    }
    struct TodhriFonts;
    impl FontReader for TodhriFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            vec![Box::new(TodhriFont)]
        }
    }
    let td = ColorPicture::read(
        br#"<svg viewBox="0 0 2 1" font-size="1"><text y="1">&#x105D2;&#x0307;&#x105DA;&#x0307;</text></svg>"#.to_vec(),
    )
    .unwrap()
    .with_font_reader(&TodhriFonts)
    .unwrap()
    .image(1.0)
    .unwrap();
    assert_eq!(
        (
            &m0.with_font_reader(&BlockFonts).unwrap().image_within(1.0, lim).unwrap().pixels[20..24],
            &md.with_font_reader(&BlockFonts).unwrap().image_within(1.0, lim).unwrap().pixels[20..24],
            &flti.pixels[324..328],
            &td.pixels[0..8],
        ),
        (&[0, 0, 255, 255][..], &[0, 0, 255, 255][..], &[0, 0, 0, 255][..], &[0, 0, 0, 255, 0, 0, 0, 255][..],)
    );
}

#[test]
fn text_intrinsic_filter_fallback_and_deep_stacks_match_swift() {
    let cases = [
        (
            r#"font-size="2""#,
            r#"<text x="2" y="3">abc</text>"#,
            [0xf2e831c36e4431e5, 0xab854bee725cd76a, 0x479274f5687b1103, 0x568f8bd4715eb1c9],
        ),
        (
            r#"viewBox="0 0 6 4""#,
            r#"<filter id="f"><feTurbulence baseFrequency=".1"/><feComposite in2="SourceGraphic" operator="in"/></filter><rect width="2" height="4" fill="red" filter="url(#f)"/>"#,
            [0xdabf771840f74210, 0xa41cf0e837d247b7, 0x5923d93228abef06, 0x1724ffbe3c85aff4],
        ),
    ];
    for (frame, body, exp) in cases {
        let doc = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" {frame}>{body}</svg>"#);
        let p = ColorPicture::read(doc.into_bytes()).unwrap();
        let sized = p.with_readers(Some(&BlockFonts), None).unwrap();
        let m = f64::from(sized.size[0].max(sized.size[1]));
        assert_eq!([64.0 / m, 256.0 / m, 1024.0 / m, 1.25].map(|s| fnv(&sized.image(s).unwrap())), exp, "{body}");
    }
    let deep = format!(
        r#"<svg viewBox="0 0 6 4">{}<rect width="6" height="4" fill="red"/>{}</svg>"#,
        r#"<svg width="6" height="4" style="mix-blend-mode:multiply;clip-path:circle(9px)" filter="drop-shadow(0 0 red)">"#
            .repeat(60),
        "</svg>".repeat(60)
    );
    let ok = std::thread::Builder::new()
        .stack_size(1 << 19)
        .spawn(move || {
            ColorPicture::read(deep.into_bytes())
                .unwrap()
                .with_readers(Some(&BlockFonts), None)
                .unwrap()
                .image(1.0)
                .unwrap()
                .pixels[0..4]
                == [0, 0, 255, 255]
        })
        .unwrap()
        .join()
        .unwrap();
    assert!(ok);
}

#[test]
fn mermaid_flowchart_labels_keep_both_rows_and_their_styles() {
    struct DiagramFont;
    impl FontFace for DiagramFont {
        fn metrics(&self) -> FontMetrics {
            BlockFont.metrics()
        }

        fn glyph(&self, scalar: char) -> Option<u32> {
            scalar.is_ascii().then_some(u32::from(scalar))
        }

        fn advance(&self, _: u32) -> f32 {
            0.5
        }

        fn kerning(&self, _: u32, _: u32) -> f32 {
            0.0
        }

        fn outline(&self, glyph: u32) -> Vec<Vec<[f32; 2]>> {
            let mut outline = BlockFont.outline(glyph);
            for point in outline.iter_mut().flatten() {
                point[0] *= 0.4;
                point[1] *= 0.6;
            }
            outline
        }
    }

    struct DiagramFonts;
    impl FontReader for DiagramFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            vec![Box::new(DiagramFont)]
        }
    }

    let svg = include_bytes!("mermaid-flowchart.svg");
    let picture = ColorPicture::read(svg.to_vec()).unwrap();
    let image = picture.with_font_reader(&DiagramFonts).unwrap().image(1.0).unwrap();
    let ink = |columns: std::ops::Range<usize>, rows: std::ops::Range<usize>, rgb: [u8; 3]| {
        let mut bounds = None::<(usize, usize, usize, usize)>;
        for y in rows {
            for x in columns.clone() {
                let i = (y * image.width + x) * 4;
                if image.pixels[i..i + 4] == [rgb[2], rgb[1], rgb[0], 255] {
                    let (left, top, right, bottom) = bounds.unwrap_or((x, y, x, y));
                    bounds = Some((left.min(x), top.min(y), right.max(x), bottom.max(y)));
                }
            }
        }
        bounds
    };
    let upper = ink(12..147, 59..79, [51; 3]);
    let lower = ink(12..147, 79..99, [51; 3]);
    let deploy = ink(402..500, 23..53, [0, 85, 170]);
    let (left, top, right, bottom) = upper.expect("Open pull request is visible");
    let (next_left, _, next_right, _) = lower.expect("Run checks is visible below the break");
    assert!((left + right).abs_diff(next_left + next_right) <= 2, "{upper:?}, {lower:?}");
    let (_, deploy_top, _, deploy_bottom) = deploy.expect("Deploy uses the inline HTML color");
    assert!(deploy_bottom - deploy_top > bottom - top, "{upper:?}, {deploy:?}");
}

struct CustomBlockFont {
    is_italic: bool,
    letters: &'static str,
}

impl FontFace for CustomBlockFont {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: self.is_italic, ascent: 1.0, descent: 0.5, x_height: 0.5 }
    }

    fn glyph(&self, scalar: char) -> Option<u32> {
        self.letters.contains(scalar).then_some(u32::from(scalar))
    }

    fn advance(&self, _: u32) -> f32 {
        1.0
    }

    fn kerning(&self, first: u32, second: u32) -> f32 {
        BlockFont.kerning(first, second)
    }

    fn outline(&self, glyph: u32) -> Vec<Vec<[f32; 2]>> {
        BlockFont.outline(glyph)
    }
}

fn pixel_rows(image: &Image) -> Vec<String> {
    (0..image.height)
        .map(|row| {
            (0..image.width)
                .map(|column| {
                    let start = (row * image.width + column) * 4;
                    let [b, g, r, a] = [
                        image.pixels[start],
                        image.pixels[start + 1],
                        image.pixels[start + 2],
                        image.pixels[start + 3],
                    ];
                    match [r, g, b, a] {
                        [0, 0, 0, 0] => ".".to_string(),
                        [255, 0, 0, 255] => "R".to_string(),
                        [0, 255, 0, 255] => "G".to_string(),
                        [0, 0, 255, 255] => "B".to_string(),
                        [0, 0, 0, 255] => "K".to_string(),
                        [255, 255, 255, 255] => "W".to_string(),
                        [128, 0, 0, 128] => "r".to_string(),
                        _ => format!("<{r:02x}{g:02x}{b:02x}{a:02x}>"),
                    }
                })
                .collect::<String>()
        })
        .collect()
}

fn text_rows(body: &str, frame: &str, fonts: &dyn FontReader) -> Vec<String> {
    let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" {frame}>{body}</svg>"#);
    let picture = ColorPicture::read(svg.into_bytes()).expect(body);
    let sized = picture.with_readers(Some(fonts), None).expect(body);
    pixel_rows(&sized.image(1.0).expect(body))
}

fn check_rows(body: &str, expected: &[&str]) {
    let expected: Vec<String> = expected.iter().map(|row| (*row).to_string()).collect();
    assert_eq!(text_rows(body, r#"viewBox="0 0 8 4" font-size="1""#, &BlockFonts), expected, "{body}");
}

fn check_first_row(body: &str, row: &str) {
    check_rows(body, &[row, "........", "........", "........"]);
}

fn draw_text_case(body: &str, most_work: usize, fonts: &dyn FontReader) -> (Image, Stats) {
    let svg = format!(
        r#"<svg width="8" height="4" font-size="1">{body}<rect x="7" width="1" height="1" fill="red"/></svg>"#
    );
    let picture = ColorPicture::read(svg.into_bytes()).expect("picture");
    let sized = picture.with_readers(Some(fonts), None).expect("sized");
    sized.render_within(1.0, Limits { work: most_work, bytes: 1 << 28 }).expect("rendered")
}

#[test]
fn letters_have_exact_places() {
    check_rows(r#"<text x="1" y="2">aa a</text>"#, &["........", ".KK.K...", "........", "........"]);
    check_rows(r#"<text x="1 4" y="1 2 3" fill="red">abc</text>"#, &[".R......", "....R...", ".....R..", "........"]);
    check_rows(r#"<text x="10%" dx=".2 1" y="1" dy="0 1 -1em">abc</text>"#, &[".K..K...", "...K....", "........", "........"]);
    check_first_row(r#"<text x="0 1 2 3" y="1">a<tspan x="5" fill="red">bc</tspan>d</text>"#, "K.RK.R..");
    check_rows(
        r#"<text y="1">a<tspan x="0" dy="1">b</tspan><tspan x="0" dy="1">c</tspan></text>"#,
        &["K.......", "K.......", "K.......", "........"],
    );
    check_rows(
        r#"<text x="4" y="1" text-anchor="middle">ab</text><text x="8" y="2" text-anchor="end">abc</text><text x="8" y="3" direction="rtl">a</text>"#,
        &["...KK...", ".....KKK", ".......K", "........"],
    );
    check_rows(
        r#"<text text-anchor="middle"><tspan x="1" y="1">ab</tspan><tspan x="6" y="2">cd</tspan></text>"#,
        &["KK......", ".....KK.", "........", "........"],
    );
    check_rows(r#"<text x="2" y="1" rotate="0 90">ab</text>"#, &["..K.....", "...K....", "........", "........"]);
    check_rows(
        r#"<g transform="translate(1 2) scale(2)"><text font-size=".5">a</text></g><text transform="matrix(2 0 0 1 4 1)">b</text>"#,
        &["....KK..", ".K......", "........", "........"],
    );
}

#[test]
fn spaces_lengths_and_kerning() {
    check_first_row("<text y=\"1\">\n  a \t <tspan fill=\"red\"> b\n</tspan>  c </text>", "K.R.K...");
    check_rows(
        "<text y=\"1\" xml:space=\"preserve\"> a\n b</text><text y=\"2\" style=\"white-space:pre\">  a</text>",
        &[".K..K...", "..K.....", "........", "........"],
    );
    check_first_row(r#"<text y="1">a&#160; b&#xAD;c</text>"#, "K..KK...");
    check_rows(
        r#"<text y="1" letter-spacing="1">ab</text><text y="2" word-spacing="2">a b</text><text y="3" text-anchor="end" x="8" letter-spacing="1">ab</text>"#,
        &["K.K.....", "K...K...", "....K.K.", "........"],
    );
    check_rows(
        r#"<text y="1" textLength="7">abc</text><text y="2" textLength="6" lengthAdjust="spacingAndGlyphs">abc</text><text y="3" x="8" text-anchor="end" textLength="5">ab</text>"#,
        &["K..K..K.", "KKKKKK..", "...K...K", "........"],
    );
    check_first_row(r#"<text y="1">bAV<tspan fill="red">AV</tspan></text>"#, "KKR.....");
    check_rows(
        r#"<text y="2">ae&#x302;be&#x302;&#x301;b</text><text x="6" y="2">e&#x301;&#x302;</text>"#,
        &["...K....", "KKKKK.K.", "........", "........"],
    );
}

#[test]
fn baselines_align_text() {
    for (name, value, top) in [
        ("dominant-baseline", "auto", 4),
        ("dominant-baseline", "middle", 5),
        ("dominant-baseline", "central", 5),
        ("dominant-baseline", "mathematical", 6),
        ("dominant-baseline", "text-before-edge", 8),
        ("dominant-baseline", "ideographic", 2),
        ("alignment-baseline", "before-edge", 8),
        ("alignment-baseline", "after-edge", 2),
        ("alignment-baseline", "baseline", 4),
        ("baseline-shift", "super", 1),
        ("baseline-shift", "sub", 7),
        ("baseline-shift", "25%", 3),
        ("baseline-shift", "-.5em", 6),
        ("baseline-shift", "2", 2),
    ] {
        for text in [
            format!(r#"<text y="8" {name}="{value}">a</text>"#),
            format!(r#"<text y="8"><tspan {name}="{value}">a</tspan></text>"#),
        ] {
            let rows = text_rows(&text, r#"viewBox="0 0 4 12" font-size="4""#, &BlockFonts);
            assert_eq!(rows.iter().position(|row| row == "KKKK"), Some(top), "{text}");
        }
    }
    let nested = text_rows(
        r#"<text y="8" baseline-shift="1"><tspan baseline-shift="1">a</tspan></text>"#,
        r#"viewBox="0 0 4 12" font-size="4""#,
        &BlockFonts,
    );
    assert_eq!(nested.iter().position(|row| row == "KKKK"), Some(2));
}

#[test]
fn paints_clips_and_opacity() {
    check_first_row(
        r#"<g fill="red"><text y="1">a<a><tspan style="fill:blue">b</tspan></a><tspan visibility="hidden">c</tspan>d<tspan display="none">e</tspan>f</text></g>"#,
        "RB.RR...",
    );
    check_rows(
        r#"<text x="1" y="3" font-size="2" fill="none" stroke="blue" stroke-width="2">a</text>"#,
        &["BBBB....", "BBBB....", "BBBB....", "BBBB...."],
    );
    check_rows(
        r#"<text y="1" opacity=".5" fill="red" stroke="red" stroke-width="0">ab</text><text y="2" fill="red" opacity=".5">a<tspan x="0">b</tspan></text>"#,
        &["rr......", "r.......", "........", "........"],
    );
    check_rows(
        r#"<text y="1" fill="red">a<tspan opacity=".5">b<tspan opacity="0">c</tspan></tspan>d</text><clipPath id="c"><text y="2">a<tspan opacity=".5">b</tspan></text></clipPath><rect width="8" height="4" fill="red" clip-path="url(#c)"/>"#,
        &["Rr.R....", "RR......", "........", "........"],
    );
    check_first_row(
        r#"<linearGradient id="g"><stop offset=".5" stop-color="red"/><stop offset=".5" stop-color="blue"/></linearGradient><text y="1" fill="url(#g)">ab<tspan>cd</tspan></text>"#,
        "RRBB....",
    );
    check_rows(
        r#"<clipPath id="c"><text x="1" y="2" fill="none">a b</text></clipPath><rect width="8" height="4" fill="red" clip-path="url(#c)"/>"#,
        &["........", ".R.R....", "........", "........"],
    );
    check_rows(
        r##"<mask id="m"><text x="1" y="2" fill="#fff">a b</text></mask><rect width="8" height="4" fill="red" mask="url(#m)"/>"##,
        &["........", ".R.R....", "........", "........"],
    );
    check_rows(
        r##"<defs><text id="t" y="1">a</text></defs><use href="#t"/><use href="#t" x="2" y="1" fill="red"/><switch><foreignObject><p>no</p></foreignObject><text x="4" y="1">b</text></switch>"##,
        &["K...K...", "..R.....", "........", "........"],
    );
    let intrinsic_picture = ColorPicture::read(
        br#"<svg xmlns="http://www.w3.org/2000/svg" font-size="2"><text x="2" y="3">abc</text></svg>"#.to_vec(),
    )
    .unwrap();
    let intrinsic = intrinsic_picture.with_readers(Some(&BlockFonts), None).unwrap();
    assert_eq!(intrinsic.size, [6.0, 3.0]);
}

#[test]
fn the_order_of_fill_and_stroke() {
    let stroked = ["BBBBBBBB", "BRRBBRRB", "BRRBBRRB", "BBBBBBBB"];
    let plain = ["BBBBBBBB", "BBBBBBBB", "BBBBBBBB", "BBBBBBBB"];
    for (order, is_stroke_first) in [
        ("stroke", true),
        ("stroke fill markers", true),
        ("Markers Stroke", true),
        ("normal", false),
        ("fill stroke", false),
        ("markers", false),
        ("stroke bogus", false),
        ("", false),
    ] {
        for body in [
            format!(
                r#"<text x="1" y="3" font-size="2" paint-order="{order}">a</text><rect x="5" y="1" width="2" height="2" style="paint-order:{order}"/>"#
            ),
            format!(
                r#"<g style="paint-order:{order}"><text x="1" y="3" font-size="2">a</text><path d="M5 1h2v2h-2z"/></g>"#
            ),
        ] {
            check_rows(
                &format!(r#"<g fill="red" stroke="blue" stroke-width="2">{body}</g>"#),
                if is_stroke_first { &stroked } else { &plain },
            );
        }
    }
}

#[test]
fn fonts_are_chosen_by_name_weight_and_slant() {
    struct RecordingFonts {
        styles: RefCell<Vec<FontStyle>>,
    }
    impl FontReader for RecordingFonts {
        fn fonts(&self, style: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            self.styles.borrow_mut().push(style);
            vec![
                Box::new(CustomBlockFont { is_italic: style.is_italic, letters: "a" }),
                Box::new(CustomBlockFont { is_italic: style.is_italic, letters: "ab" }),
            ]
        }
    }

    let style = |family, is_bold, is_italic| FontStyle { family, is_bold, is_italic };
    for (attributes, expected) in [
        ("", style(Family::Serif, false, false)),
        (r#"font-family="Arial""#, style(Family::Sans, false, false)),
        (r#"font-family="Unknown""#, style(Family::Sans, false, false)),
        (r#"font-family="Times,serif""#, style(Family::Serif, false, false)),
        (r#"font-family="'Trebuchet MS', sans-serif""#, style(Family::Sans, false, false)),
        (r#"font-family="Menlo, 'DejaVu Sans Mono'""#, style(Family::Mono, false, false)),
        (r#"font-family="Lucida Grande, 'Lucida Sans Unicode', Arial""#, style(Family::Sans, false, false)),
        (r#"font-family="Arial Unicode MS""#, style(Family::Sans, false, false)),
        (r#"font-family="'Fira Code'""#, style(Family::Mono, false, false)),
        (r#"font="bold 1px Courier""#, style(Family::Serif, false, false)),
        (r#"font-weight="600""#, style(Family::Serif, true, false)),
        (r#"font-weight="500""#, style(Family::Serif, false, false)),
        (r#"style="font:italic bold 1px/2 Courier""#, style(Family::Mono, true, true)),
        (r#"font-style="oblique""#, style(Family::Serif, false, true)),
    ] {
        let recorder = RecordingFonts { styles: RefCell::new(Vec::new()) };
        let drawn = text_rows(&format!(r#"<text y="1" {attributes}>ab</text>"#), r#"viewBox="0 0 8 4" font-size="1""#, &recorder);
        assert_eq!(drawn[0], "KK......", "{attributes}");
        assert_eq!(*recorder.styles.borrow(), vec![expected], "{attributes}");
    }
    let slanted = text_rows(r#"<text y="4" font-size="4" font-style="italic">a</text>"#, r#"viewBox="0 0 8 4" font-size="1""#, &BlockFonts);
    assert_eq!(slanted, text_rows(r#"<path d="M0 4L1 0H5L4 4z"/>"#, r#"viewBox="0 0 8 4" font-size="1""#, &BlockFonts));
    assert_ne!(slanted, text_rows(r#"<rect width="4" height="4"/>"#, r#"viewBox="0 0 8 4" font-size="1""#, &BlockFonts));
    for (size, width) in [
        ("medium", 16),
        ("smaller", 8),
        ("200%", 19),
        ("1rem", 16),
        ("x-small", 10),
        ("2em", 19),
        ("bogus", 9),
    ] {
        let rows = text_rows(
            &format!(r#"<text y="20" font-size="{size}">a</text>"#),
            r#"viewBox="0 0 20 20" font-size="9.6""#,
            &BlockFonts,
        );
        let leading = rows.last().unwrap().bytes().take_while(|&b| b == b'K').count();
        assert_eq!(leading, width, "{size}");
    }
}

#[test]
fn text_that_cannot_be_drawn_is_left_out() {
    struct EmptyFonts;
    impl FontReader for EmptyFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            Vec::new()
        }
    }
    struct BlankGlyphFonts;
    impl FontReader for BlankGlyphFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            vec![Box::new(CustomBlockFont { is_italic: false, letters: "" })]
        }
    }

    check_first_row(
        r#"<rect width="1" height="1"/><text x="2" y="1">a&#x628;b</text><text x="4" y="1">a&#x5D0;</text><text x="2" y="2" writing-mode="tb">ab</text><text x="1" y="1">c</text>"#,
        "KK......",
    );
    check_first_row(r#"<text y="1">a&#x1F600;b&#x4E2D;c</text>"#, "K.K.K...");
    let expected = vec!["K.......", "........", "........", "........"];
    for reader in [&EmptyFonts as &dyn FontReader, &BlankGlyphFonts as &dyn FontReader] {
        assert_eq!(
            text_rows(r#"<rect width="1" height="1"/><text x="2" y="1">ab</text>"#, r#"viewBox="0 0 8 4" font-size="1""#, reader),
            expected
        );
    }
    for size in ["0", "-1", "nan", "1e38", "1e-38", "1e999"] {
        for name in ["font-size", "x", "dx", "rotate", "textLength", "letter-spacing", "baseline-shift", "stroke-width"] {
            let svg = format!(
                r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 4" font-size="1"><text y="1" stroke="red" {name}="{size}">abc</text></svg>"#
            );
            let picture = ColorPicture::read(svg.into_bytes()).unwrap();
            assert!(picture.with_font_reader(&BlockFonts).unwrap().image(1.0).is_ok(), "{name}{size}");
        }
    }
}

#[test]
fn text_and_markers_leave_the_work_of_the_shapes() {
    let shapes = r#"<path d="M0 0h8v4h-8z" fill="blue"/>"#.repeat(1 << 8);
    let work = draw_text_case(&shapes, 1 << 20, &BlockFonts).1.work;
    let text = format!(r#"<text y="2" opacity=".5" stroke="lime">{}</text>"#, "abc def ".repeat(1 << 11));
    let marker = format!(
        r#"<marker id="m" opacity=".5"><rect width="9" height="9"/><rect width="9" height="9"/></marker><path fill="none" style="marker:url(#m)" d="M0 0{}"/>"#,
        "h1v1h-1v-1".repeat(1 << 6)
    );
    for body in [text, marker] {
        let more = draw_text_case(&body.replace("url(#m)", "none"), 1 << 20, &BlockFonts).1.work;
        let (image, stats) = draw_text_case(&format!("{body}{shapes}{body}"), work + more * 2 + 16, &BlockFonts);
        assert!(!stats.has_room_aside);
        assert_eq!((&image.pixels[0..4], &image.pixels[28..32]), (&[255, 0, 0, 255][..], &[0, 0, 255, 255][..]));
    }
    let many_anchors = format!(
        r#"<svg width="8" height="4"><text>{}</text></svg>"#,
        "a<a/>".repeat((1 << 16) + (1 << 15))
    );
    assert!(ColorPicture::read(many_anchors.into_bytes()).is_ok());
}

#[test]
fn letters_are_made_when_they_are_painted() {
    struct LargeFont<'a> {
        outlines: &'a Cell<usize>,
    }
    impl FontFace for LargeFont<'_> {
        fn metrics(&self) -> FontMetrics {
            FontMetrics { is_italic: false, ascent: 1.0, descent: 0.0, x_height: 1.0 }
        }
        fn glyph(&self, scalar: char) -> Option<u32> {
            Some(u32::from(scalar))
        }
        fn advance(&self, _: u32) -> f32 {
            0.0
        }
        fn kerning(&self, _: u32, _: u32) -> f32 {
            0.0
        }
        fn outline(&self, _: u32) -> Vec<Vec<[f32; 2]>> {
            self.outlines.set(self.outlines.get() + 1);
            vec![vec![[1.0, 1.0]; 3001]]
        }
    }
    struct LargeFonts {
        outlines: Cell<usize>,
    }
    impl FontReader for LargeFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            vec![Box::new(LargeFont { outlines: &self.outlines })]
        }
    }

    let reader = LargeFonts { outlines: Cell::new(0) };
    let letters: String = (0x4E00u32..0x7E00u32).filter_map(char::from_u32).collect();
    let _ = draw_text_case(&format!(r#"<text y="2">{letters}</text>"#), 1 << 20, &reader);
    assert_eq!(reader.outlines.get(), 256);

    let spaces = format!(r#"<text id="t" y="2">{}a</text>"#, " ".repeat(1 << 16));
    assert!(draw_text_case(&format!(r##"{spaces}<use href="#t"/>"##), 1 << 20, &BlockFonts).1.has_room_aside);
    assert!(
        !draw_text_case(&format!("{spaces}{}", r##"<use href="#t"/>"##.repeat(200)), 1 << 20, &BlockFonts)
            .1
            .has_room_aside
    );
}

#[test]
fn large_text_stays_within_its_limits() {
    let long = "abc def ".repeat(1 << 11);
    let nested = format!("{}{}", r#"<tspan dy="0">a"#.repeat(200), "</tspan>".repeat(200));
    let cases = [
        (format!(r#"<text y="2">{long}</text>"#), true),
        (format!(r#"<text y="2">{}</text>"#, &long[..4000]).repeat(20), true),
        (format!(r#"<text y="2">{nested}</text>"#), false),
        (format!(r#"<text y="2" x="{}">ab</text>"#, "1 ".repeat(1 << 14)), true),
    ];
    for (body, is_drawn) in cases {
        let pixels = draw_text_case(&body, 1 << 20, &BlockFonts).0.pixels;
        assert_eq!(
            (&pixels[28..32], &pixels[36..40]),
            (&[0, 0, 255, 255][..], &[0, 0, 0, if is_drawn { 255 } else { 0 }][..]),
            "{}",
            &body[..body.len().min(60)]
        );
    }
}
