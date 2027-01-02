use telegram_svg::color::{ColorPicture, FontFace, FontMetrics, FontReader, FontStyle};

struct BlockFont;

impl FontFace for BlockFont {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 1.0, descent: 0.0, x_height: 0.5 }
    }

    fn glyph(&self, s: char) -> Option<u32> {
        matches!(s, 'a' | ' ').then_some(u32::from(s))
    }

    fn advance(&self, _: u32) -> f32 {
        1.0
    }

    fn kerning(&self, _: u32, _: u32) -> f32 {
        0.0
    }

    fn outline(&self, g: u32) -> Vec<Vec<[f32; 2]>> {
        if g == 32 {
            return Vec::new();
        }
        let c = [[0.0, 0.0], [0.0, 1.0], [1.0, 1.0], [1.0, 0.0], [0.0, 0.0]];
        vec![std::iter::once(c[0]).chain(c.windows(2).flat_map(|p| [p[0], p[1], p[1]])).collect()]
    }
}

struct BlockFonts;

impl FontReader for BlockFonts {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(BlockFont)]
    }
}

fn rendered(parent: &str, child: &str) -> Vec<u8> {
    let svg = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="8" viewBox="0 0 16 8"><foreignObject width="16" height="8"><div xmlns="http://www.w3.org/1999/xhtml" style="font-size:4px;color:#000000;text-align:{parent}"><div style="text-align:{child}">a</div></div></foreignObject></svg>"#
    );
    let picture = ColorPicture::read(svg.into_bytes()).unwrap();
    picture.with_font_reader(&BlockFonts).unwrap().image(1.0).unwrap().pixels
}

#[test]
fn text_align_accepts_keywords_regardless_of_case() {
    let left = rendered("center", "left");
    let center = rendered("left", "center");
    let right = rendered("left", "right");
    assert_ne!(left, center);
    assert_ne!(left, right);
    assert_ne!(center, right);

    for value in ["CENTER", "Center"] {
        assert_eq!(rendered("left", value), center, "{value}");
    }
    for value in ["RIGHT", "Right", "END", "End"] {
        assert_eq!(rendered("left", value), right, "{value}");
    }
    for value in ["LEFT", "Left", "START", "Start"] {
        assert_eq!(rendered("center", value), left, "{value}");
    }
}
