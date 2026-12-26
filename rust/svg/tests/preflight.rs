use telegram_svg::is_acceptable;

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
