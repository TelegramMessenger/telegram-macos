use telegram_svg::color::ColorPicture;

fn rendered(path: &str, orient: &str) -> Vec<u8> {
    let svg = format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><defs><marker id="m" markerUnits="userSpaceOnUse" markerWidth="12" markerHeight="12" refX="0" refY="3" viewBox="0 0 6 6" orient="{orient}"><path d="M0 0L6 3L0 6Z" fill="#ff0000"/></marker></defs><path d="{path}" fill="none" stroke="#000000" stroke-width="1" marker-start="url(#m)"/></svg>"##
    );
    let picture = ColorPicture::read(svg.into_bytes()).unwrap();
    picture.image(1.0).unwrap().pixels
}

#[test]
fn marker_orient_accepts_auto_keywords_regardless_of_case() {
    let auto_pixels = rendered("M16 4V28", "auto");
    assert_ne!(auto_pixels, rendered("M16 4V28", "0"));
    for orient in ["AUTO", "Auto"] {
        assert_eq!(rendered("M16 4V28", orient), auto_pixels, "{orient}");
    }

    let reversed_pixels = rendered("M10 16H22", "auto-start-reverse");
    assert_ne!(reversed_pixels, rendered("M10 16H22", "auto"));
    assert_ne!(reversed_pixels, rendered("M10 16H22", "0"));
    for orient in ["AUTO-START-REVERSE", "Auto-Start-Reverse"] {
        assert_eq!(rendered("M10 16H22", orient), reversed_pixels, "{orient}");
    }
}
