use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn wikipedia_formula_pictures_keep_their_tex_source() {
    let data = concat!(
        r#"<p>Let <span class="mwe-math-element"><img src="https://wikimedia.org/api/rest_v1/media/math/render/svg/abc" "#,
        r#"class="mwe-math-fallback-image-inline mw-invert skin-invert" aria-hidden="true" style="vertical-align: -0.338ex;" "#,
        r#"alt="{\displaystyle x}"></span> be in <i>V</i>, and <img class="mwe-math-fallback-image-inline" alt="{&#92;displaystyle a^{2}+b^{2}}"> holds.</p>"#
    );
    assert_eq!(text(data), "Let x be in V, and a^{2}+b^{2} holds.\n");
    let block = r#"<dl><dd><img class="mwe-math-fallback-image-display" alt="{\displaystyle E=mc^{2}}"></dd></dl>"#;
    assert_eq!(text(block), "E=mc^{2}\n");
}

#[test]
fn other_pictures_still_drop_their_alt_text() {
    assert_eq!(text(r#"<p>a <img alt="{\displaystyle x}"> b <img class="logo" alt="Logo"> c</p>"#), "a b c\n");
    assert_eq!(text(r#"<p>a <img class="mwe-math-fallback-image-inline" alt=""> b</p>"#), "a b\n");
    assert_eq!(
        text(r#"<p>a <img class="mwe-math-fallback-image-inline" alt="{\displaystyle x}" hidden> b</p>"#),
        "a b\n"
    );
}
