use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Family, FontFace, FontMetrics, FontReader, FontStyle, Image, Limits};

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
