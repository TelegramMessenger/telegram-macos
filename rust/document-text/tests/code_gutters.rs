use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn github_blob_lines_are_pasted_without_a_tab_for_the_number_cell() {
    let data = concat!(
        r#"<table class="highlight tab-size js-file-line-container"><tbody>"#,
        r#"<tr><td id="L1" class="blob-num js-line-number js-code-nav-line-number" data-line-number="1"></td>"#,
        r#"<td id="LC1" class="blob-code blob-code-inner js-file-line">let a = 1;</td></tr>"#,
        r#"<tr><td id="L2" class="blob-num js-line-number" data-line-number="2"></td>"#,
        r#"<td id="LC2" class="blob-code blob-code-inner js-file-line">let b = <span class="pl-c1">2</span>;</td></tr>"#,
        r#"</tbody></table>"#
    );
    assert_eq!(text(data), "let a = 1;\nlet b = 2;\n");
    let numbered = r#"<table><tr><td data-line-number="7">7</td><td>x</td><td>y</td></tr></table>"#;
    assert_eq!(text(numbered), "x\ty\n");
}

#[test]
fn gitlab_gitea_and_diff_number_cells_are_left_out() {
    let gitlab = r#"<table><tr><td class="line_num">1</td><td class="line_content">a</td></tr><tr><td class="line_num">2</td><td class="line_content">b</td></tr></table>"#;
    assert_eq!(text(gitlab), "a\nb\n");
    let gitea = r#"<table><tr><td class="lines-num"><span data-line-number="1"></span></td><td class="lines-code">a</td></tr></table>"#;
    assert_eq!(text(gitea), "a\n");
    let diff = r#"<table><tr><td class="diff-line-num old">3</td><td class="diff-line-num new">4</td><td>- x</td></tr></table>"#;
    assert_eq!(text(diff), "- x\n");
}

#[test]
fn highlighter_gutters_are_left_out() {
    let pygments = r#"<table class="highlighttable"><tr><td class="linenos"><div class="linenodiv"><pre>1
2</pre></div></td><td class="code"><div class="highlight"><pre>a
b</pre></div></td></tr></table>"#;
    assert_eq!(text(pygments), "a\nb\n");
    let rouge = r#"<table class="rouge-table"><tbody><tr><td class="rouge-gutter gl"><pre class="lineno">1
2</pre></td><td class="rouge-code"><pre>a
b</pre></td></tr></tbody></table>"#;
    assert_eq!(text(rouge), "a\nb\n");
    let prism = r#"<pre class="line-numbers"><code>a
b</code><span aria-hidden="true" class="line-numbers-rows"><span></span><span></span></span></pre>"#;
    assert_eq!(text(prism), "a\nb\n");
    let hljs = r#"<table><tr><td class="hljs-ln-line hljs-ln-numbers"><div class="hljs-ln-n" data-line-number="1"></div></td><td class="hljs-ln-line hljs-ln-code">a</td></tr></table>"#;
    assert_eq!(text(hljs), "a\n");
    let jupyter = r#"<div class="input"><div class="prompt input_prompt">In&nbsp;[1]:</div><div class="input_area"><pre>print(1)</pre></div></div>"#;
    assert_eq!(text(jupyter), "print(1)\n");
}

#[test]
fn cells_with_other_classes_and_other_columns_keep_their_tabs() {
    let data = r#"<table><tr><td class="numbers">1</td><td class="linenos-not">a</td></tr><tr><td></td><td>b</td></tr></table>"#;
    assert_eq!(text(data), "1\ta\n\tb\n");
}
