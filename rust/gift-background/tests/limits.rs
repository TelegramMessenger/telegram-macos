use telegram_gift_background::{Background, Ellipse, Glyph, Pattern, Rect};

const PLAIN: Background =
    Background { width: 40.0, height: 30.0, scale: 2.0, corner_radius: 6.0, fill: Some([0.2, 0.4, 0.6]), gradient: None, pattern: None };

fn with_pattern<'a>(alpha: &'a [u8], frames: &'a [Rect]) -> Background<'a> {
    let pattern = Pattern {
        ellipse: Ellipse { center: [20.0, 15.0], radii: [40.0, 40.0] },
        clip: Rect { x: 0.0, y: 0.0, width: 40.0, height: 30.0 },
        color: [1.0, 1.0, 1.0],
        color_alpha: 1.0,
        glyph: Glyph { width: 2, height: 2, alpha },
        glyph_alpha: 1.0,
        frames,
    };
    Background { pattern: Some(pattern), ..PLAIN }
}

#[test]
fn a_size_that_is_not_a_picture_gives_nothing() {
    for size in [0.0, -1.0, f64::NAN, f64::INFINITY, 1e300] {
        assert_eq!(Background { width: size, ..PLAIN }.render(), None);
        assert_eq!(Background { height: size, ..PLAIN }.render(), None);
        assert_eq!(Background { scale: size, ..PLAIN }.render(), None);
    }
}

#[test]
fn a_glyph_that_cannot_be_seen_changes_nothing() {
    let frame = Rect { x: 10.0, y: 10.0, width: 8.0, height: 8.0 };
    let plain = PLAIN.render();
    assert_ne!(with_pattern(&[255; 4], &[frame]).render(), plain);
    assert_eq!(with_pattern(&[255; 3], &[frame]).render(), plain);
    for size in [1e-9, f64::MIN_POSITIVE, 0.0, -8.0, f64::NAN, f64::INFINITY] {
        assert_eq!(with_pattern(&[255; 4], &[Rect { width: size, ..frame }]).render(), plain);
        assert_eq!(with_pattern(&[255; 4], &[Rect { height: size, ..frame }]).render(), plain);
    }
}
