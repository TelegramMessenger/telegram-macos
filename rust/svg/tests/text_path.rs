use telegram_svg::color::{ColorPicture, FontFace, FontMetrics, FontReader, FontStyle};

struct PlanFont;

impl FontReader for PlanFont {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(Self)]
    }
}

impl FontFace for PlanFont {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 0.8, descent: 0.2, x_height: 0.5 }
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
        if glyph == u32::from(' ') {
            return Vec::new();
        }
        let corners = [[0.0, 0.0], [0.0, 0.6], [0.4, 0.6], [0.4, 0.0], [0.0, 0.0]];
        vec![std::iter::once(corners[0]).chain(corners.windows(2).flat_map(|p| [p[0], p[1], p[1]])).collect()]
    }
}

#[test]
fn inkscape_street_names_follow_their_paths() {
    let svg = include_bytes!("inkscape-labels.svg");
    let picture = ColorPicture::read(svg.to_vec()).unwrap();
    let image = picture.with_font_reader(&PlanFont).unwrap().image(1.0).unwrap();
    let measure = |from, to| {
        let mut bounds = None::<[usize; 4]>;
        let mut solid = 0_usize;
        for y in from..to {
            for x in 0..150 {
                let alpha = image.pixels[(y * image.width + x) * 4 + 3];
                if alpha > 127 {
                    let [left, top, right, bottom] = bounds.unwrap_or([x, y, x, y]);
                    bounds = Some([left.min(x), top.min(y), right.max(x), bottom.max(y)]);
                    solid += 1;
                }
            }
        }
        (bounds, solid)
    };
    let labels = [(300..430, [67, 321, 92, 381], 358), (490..620, [71, 519, 91, 579], 362)];
    for (rows, expected_bounds, expected_solid) in labels {
        let (bounds, solid) = measure(rows.start, rows.end);
        let bounds = bounds.expect("the street name appears along the path");
        assert!(
            bounds.into_iter().zip(expected_bounds).all(|(actual, expected)| actual.abs_diff(expected) <= 1),
            "curved glyph bounds {bounds:?}, expected {expected_bounds:?}"
        );
        assert!(solid.abs_diff(expected_solid) <= 5, "curved glyph coverage {solid}, expected {expected_solid}");
    }
}

#[test]
fn ordinary_text_after_a_path_starts_at_its_end() {
    let svg = br##"<svg viewBox="0 0 70 30"><defs><path id="line" d="M10 20h40"/></defs><text font-size="10"><textPath href="#line">A</textPath>B</text></svg>"##;
    let picture = ColorPicture::read(svg.to_vec()).unwrap();
    let image = picture.with_font_reader(&PlanFont).unwrap().image(1.0).unwrap();
    let alpha_at = |x, y| image.pixels[(y * image.width + x) * 4 + 3];
    assert!(alpha_at(11, 17) > 127);
    assert!(alpha_at(51, 17) > 127);
}

#[test]
fn a_linked_label_follows_its_path() {
    let draw = |label: &str| {
        let svg = format!(
            r##"<svg viewBox="0 0 70 30"><path id="line" d="M10 20h40" fill="none"/><text font-size="10">{label}</text></svg>"##
        );
        let picture = ColorPicture::read(svg.into_bytes()).unwrap();
        picture.with_font_reader(&PlanFont).unwrap().image(1.0).unwrap().pixels
    };
    let plain = draw(r##"<textPath href="#line">AB</textPath>"##);
    let linked = draw(r##"<a href="#line"><textPath href="#line">AB</textPath></a>"##);
    assert!(plain.iter().any(|&value| value != 0));
    assert!(linked == plain, "the label inside a link is not drawn on its path");
}
