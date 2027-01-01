use telegram_svg::{color::ColorPicture, is_acceptable};

#[test]
fn utf8_passes_with_and_without_a_header() {
    for header in [
        "",
        "<?xml version=\"1.0\"?>",
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
        "\u{FEFF}<?xml version=\"1.0\" encoding='utf-8'?>",
        " \r\n<?xml version=\"1.0\" encoding = 'utf8'?>",
        "<?xml version=\"1.0\" encoding=\"US-ASCII\"?>",
    ] {
        assert!(is_acceptable(format!("{header}<svg/>").as_bytes(), false), "{header}");
    }
}

#[test]
fn ascii_artwork_with_illustrator_encoding_declarations_renders() {
    for encoding in ["windows-1252", "iso-8859-1"] {
        let header = format!(r#"<?xml version="1.0" encoding="{encoding}"?>"#);
        let artwork = r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 3 2">
            <rect width="3" height="2" fill="red"/>
            </svg>"#;
        let file = format!("{header}\n{artwork}").into_bytes();
        assert!(is_acceptable(&file, true), "{encoding}");
        let image = ColorPicture::read(file).unwrap().image(1.0).unwrap();
        assert_eq!((image.width, image.height), (3, 2));
        assert_eq!(image.pixels, [0, 0, 255, 255].repeat(6));

        let file = format!("{header}\n<!-- café -->\n{artwork}");
        assert!(!is_acceptable(file.as_bytes(), true), "{encoding}");
    }
}

#[test]
fn other_encodings_broken_headers_and_entities_are_refused() {
    for text in [
        "<?xml",
        "<?xml encoding='utf-16'?><svg/>",
        " \r\n<?xml version=\"1.0\" encoding=\"UTF-7\"?><svg/>",
        "<?xml encoding utf-8?><svg/>",
        "<?xml encoding='utf-8?><svg/>",
        "<!ENTITY x 'y'>",
        "<!DOCTYPE svg [<!ENTITY x 'y'>]><svg/>",
        "<sv\0g/>",
    ] {
        assert!(!is_acceptable(text.as_bytes(), false), "{text}");
        assert!(!is_acceptable(text.as_bytes(), true), "{text}");
    }
    assert!(!is_acceptable(&[0xFF], true));
}

#[test]
fn a_document_type_passes_only_where_it_is_allowed() {
    assert!(!is_acceptable(b"<!DOCTYPE svg><svg/>", false));
    assert!(is_acceptable(b"<!DOCTYPE svg><svg/>", true));
}
