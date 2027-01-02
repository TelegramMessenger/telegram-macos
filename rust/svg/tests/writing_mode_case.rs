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

fn rendered_style(mode: &str) -> Vec<u8> {
    let svg = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="8" viewBox="0 0 16 8"><text x="2" y="6" style="font-size:4px;fill:#000000;writing-mode:{mode}">a</text></svg>"#
    );
    let picture = ColorPicture::read(svg.into_bytes()).unwrap();
    picture.with_font_reader(&BlockFonts).unwrap().image(1.0).unwrap().pixels
}

fn rendered_attr(mode: &str) -> Vec<u8> {
    let svg = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="16" height="8" viewBox="0 0 16 8"><text x="2" y="6" font-size="4" fill="#000000" writing-mode="{mode}">a</text></svg>"##
    );
    let picture = ColorPicture::read(svg.into_bytes()).unwrap();
    picture.with_font_reader(&BlockFonts).unwrap().image(1.0).unwrap().pixels
}

#[test]
fn writing_mode_accepts_vertical_keywords_regardless_of_case() {
    let horizontal = rendered_style("horizontal-tb");
    let vertical = rendered_style("vertical-rl");
    assert_ne!(horizontal, vertical);
    assert_eq!(rendered_style("tb"), vertical);
    assert_eq!(rendered_style("tb-rl"), vertical);
    assert_eq!(rendered_style("HORIZONTAL-TB"), horizontal);
    assert_eq!(rendered_attr("horizontal-tb"), horizontal);

    for value in ["VERTICAL-RL", "Vertical-Rl", "VERTICAL-LR", "Vertical-Lr", "TB", "Tb", "TB-RL", "Tb-Rl"] {
        assert_eq!(rendered_style(value), vertical, "style {value}");
        assert_eq!(rendered_attr(value), vertical, "attr {value}");
    }
}
