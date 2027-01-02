use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn prettify_line_numbers_are_not_pasted_as_a_numbered_list() {
    let data = concat!(
        r#"<pre class="prettyprint linenums"><ol class="linenums">"#,
        r#"<li class="L0"><span class="kwd">int</span><span class="pln"> a</span><span class="pun">;</span></li>"#,
        r#"<li class="L1"><span class="kwd">int</span><span class="pln"> b</span><span class="pun">;</span></li></ol></pre>"#
    );
    assert_eq!(text(data), "int a;\nint b;\n");
}

#[test]
fn geshi_line_numbers_from_pastebin_are_not_pasted() {
    let data = r#"<div class="source"><ol class="php" style="font-family:monospace;"><li class="li1"><div class="de1">echo 1;</div></li><li class="li2"><div class="de2">echo 2;</div></li></ol></div>"#;
    assert_eq!(text(data), "echo 1;\necho 2;\n");
}

#[test]
fn ordinary_lists_keep_their_numbers() {
    assert_eq!(text("<ol><li>a<li class=item>b</ol>"), "1. a\n2. b\n");
    assert_eq!(text(r#"<ol class="steps"><li class="L">a</li><li class="li10">b</li></ol>"#), "1. a\n2. b\n");
}

#[test]
fn lists_copied_from_notes_and_pages_keep_their_markers() {
    let data = concat!(
        r#"<ul class="ul1">"#,
        "\n",
        r#"<li class="li1">milk</li>"#,
        "\n",
        r#"<li class="li2"><span class="s1">bread</span></li>"#,
        "\n</ul>\n",
        r#"<ol class="ol1">"#,
        "\n",
        r#"<li class="li1">first</li>"#,
        "\n",
        r#"<li class="li1">second</li>"#,
        "\n</ol>"
    );
    assert_eq!(text(data), "• milk\n• bread\n1. first\n2. second\n");
}
