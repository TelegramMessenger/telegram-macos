use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

const KATEX: &str = r#"<span class="katex"><span class="katex-mathml"><math xmlns="http://www.w3.org/1998/Math/MathML"><semantics><mrow><mi>x</mi><mo>=</mo><mn>2</mn></mrow><annotation encoding="application/x-tex">x=2</annotation></semantics></math></span><span class="katex-html" aria-hidden="true"><span class="base"><span class="mord mathnormal">x</span><span class="mrel">=</span><span class="mord">2</span></span></span></span>"#;

#[test]
fn katex_formula_is_read_once() {
    assert_eq!(text(&format!("<p>Let {KATEX} hold.</p>")), "Let x=2 hold.\n");
    let display = format!(r#"<p>a</p><span class="katex-display">{KATEX}</span><p>b</p>"#);
    assert_eq!(text(&display), "a\nx=2\nb\n");
}

#[test]
fn mathjax_assistive_copy_is_not_read_twice() {
    let data = r#"<p>Let <span class="MathJax" id="MathJax-Element-1-Frame"><nobr><span class="math">x</span></nobr></span><span class="MJX_Assistive_MathML"><math><mi>x</mi></math></span> hold.</p>"#;
    assert_eq!(text(data), "Let x hold.\n");
}

#[test]
fn mathml_annotation_is_not_displayed() {
    let data = r#"<p>a <math><semantics><mrow><mi>y</mi></mrow><annotation encoding="application/x-tex">y</annotation><annotation-xml encoding="MathML-Content"><ci>y</ci></annotation-xml></semantics></math> b</p>"#;
    assert_eq!(text(data), "a y b\n");
}
