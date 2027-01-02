use std::cell::RefCell;
use telegram_svg::color::{ColorPicture, FontFace, FontMetrics, FontReader, FontStyle};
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
    assert!(!is_acceptable(&[0xFF], false));
    assert!(!is_acceptable(&[0xFF], true));
}

#[test]
fn artwork_that_names_the_namespaces_of_illustrator_renders() {
    let artwork = |entities: &str| {
        format!(
            r##"<?xml version="1.0" encoding="utf-8"?>
            <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd" [
                {entities}
            ]>
            <svg xmlns:x="&ns_extend;" xmlns:i="&ns_ai;" xmlns="&ns_svg;" xmlns:xlink="&ns_xlink;" viewBox="0 0 3 2">
            <defs><rect id="a" width="3" height="2" fill="red"/></defs>
            <switch>
                <foreignObject requiredExtensions="&ns_ai;" width="1" height="1"/>
                <g i:extraneous="self"><use xlink:href="#a"/></g>
            </switch>
            </svg>"##
        )
    };
    let namespaces = r#"<!ENTITY ns_extend "http://ns.adobe.com/Extensibility/1.0/">
        <!ENTITY ns_ai "http://ns.adobe.com/AdobeIllustrator/10.0/">
        <!ENTITY ns_svg "http://www.w3.org/2000/svg">
        <!ENTITY ns_xlink "http://www.w3.org/1999/xlink">"#;
    let file = artwork(namespaces).into_bytes();
    assert!(!is_acceptable(&file, false));
    assert!(is_acceptable(&file, true));
    let image = ColorPicture::read(file).unwrap().image(1.0).unwrap();
    assert_eq!((image.width, image.height), (3, 2));
    assert_eq!(image.pixels, [0, 0, 255, 255].repeat(6));
    for other in [
        r#"<!ENTITY a "text">"#,
        r#"<!ENTITY a "&ns_ai;&ns_ai;">"#,
        r#"<!ENTITY a "http://ns.adobe.com/&ns_ai;">"#,
        r#"<!ENTITY % a "http://ns.adobe.com/">"#,
        r#"<!ENTITY a SYSTEM "http://ns.adobe.com/">"#,
        r#"<!ENTITY a "http://ns.adobe.com/"#,
    ] {
        let file = artwork(&format!("{namespaces}{other}"));
        assert!(!is_acceptable(file.as_bytes(), true), "{other}");
    }
}

#[test]
fn a_document_type_passes_only_where_it_is_allowed() {
    assert!(!is_acceptable(b"<!DOCTYPE svg><svg/>", false));
    assert!(is_acceptable(b"<!DOCTYPE svg><svg/>", true));
}

#[test]
fn xml_prefixed_processing_instruction_is_not_treated_as_xml_declaration() {
    let artwork = r#"<?xml-stylesheet type="text/css" href="encoding.css"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 2">
        <rect width="2" height="2" fill="red"/>
        </svg>"#;
    assert!(is_acceptable(artwork.as_bytes(), false));
    assert!(is_acceptable(artwork.as_bytes(), true));
    let image = ColorPicture::read(artwork.as_bytes().to_vec()).unwrap().image(1.0).unwrap();
    assert_eq!((image.width, image.height), (2, 2));

    let query = r#"<?xml-stylesheet type="text/xsl" href="style.xsl?encoding=utf-16"?><svg/>"#;
    assert!(is_acceptable(query.as_bytes(), false));
    assert!(is_acceptable(query.as_bytes(), true));

    let doctype = r#"<?xml-stylesheet type="text/css" href="encoding.css"?><!DOCTYPE svg><svg/>"#;
    assert!(!is_acceptable(doctype.as_bytes(), false));
    assert!(is_acceptable(doctype.as_bytes(), true));
}

struct AskedLetters(RefCell<String>);

impl FontFace for &AskedLetters {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
    }
    fn glyph(&self, scalar: char) -> Option<u32> {
        self.0.borrow_mut().push(scalar);
        Some(1)
    }
    fn advance(&self, _: u32) -> f32 {
        1.0
    }
    fn kerning(&self, _: u32, _: u32) -> f32 {
        0.0
    }
    fn outline(&self, _: u32) -> Vec<Vec<[f32; 2]>> {
        Vec::new()
    }
}

impl FontReader for AskedLetters {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(self)]
    }
}

#[test]
fn text_in_windows_1251_and_iso_8859_1_is_read_in_its_encoding() {
    let cases: [(&str, &[u8], &str); 3] = [
        ("Windows-1251", b"\xC4\xE0 \xB9\xB8", "\u{414}\u{430} \u{2116}\u{451}"),
        ("iso-8859-1", b"\xE9t\xE9 \xDF", "\u{E9}t\u{E9} \u{DF}"),
        ("windows-1252", b"\x80 \x93a\x94", "\u{20AC} \u{201C}a\u{201D}"),
    ];
    for (encoding, bytes, letters) in cases {
        let head = format!(
            r#"<?xml version="1.0" encoding="{encoding}"?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 2"><text y="1" font-size="1">"#
        );
        let file = [head.as_bytes(), bytes, b"</text></svg>"].concat();
        assert!(is_acceptable(&file, false), "{encoding}");
        let fonts = AskedLetters(RefCell::new(String::new()));
        let picture = ColorPicture::read(file).unwrap();
        picture.with_readers(Some(&fonts), None).unwrap().image(1.0).unwrap();
        let asked = fonts.0.borrow();
        assert!(letters.chars().all(|letter| asked.contains(letter)), "{encoding}: {asked}");
    }
}
