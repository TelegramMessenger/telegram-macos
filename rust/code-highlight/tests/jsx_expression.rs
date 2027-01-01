mod support;

use code_highlight::{TokenKind, Tokenizer, decode};

#[test]
fn a_name_inside_jsx_braces_is_not_coloured_as_the_tag() {
    let mut tokenizer = Tokenizer::new(support::grammars()).unwrap();
    let code = "<div\n  className={clsx(\"a\", {\n    wide: isWide,\n  })}\n  onClick={() => open(item)}\n  {...rest}\n>\n  ok\n</div>\n";
    for language in ["jsx", "tsx"] {
        let spans = decode(&tokenizer.tokenize(language, code).unwrap(), code).unwrap();
        let tags: String = spans.iter().filter(|span| span.kind == TokenKind::Tag).map(|span| &code[span.range.clone()]).collect();
        for name in ["isWide", "item", "rest"] {
            assert!(!tags.contains(name), "{language} {name} {tags:?}");
        }
        assert!(tags.contains("div"), "{language} {tags:?}");
    }
}
