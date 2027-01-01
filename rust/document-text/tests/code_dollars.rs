use telegram_document_text::markdown;

fn prepared(source: &str) -> (String, usize) {
    let prepared = markdown::prepare(source.as_bytes()).unwrap();
    (String::from_utf8(prepared.text.into_owned()).unwrap(), prepared.formulas.len())
}

#[test]
fn dollars_of_code_and_comments_stay_text() {
    for source in [
        "`a\n$x$\nb`",
        "``a ` \n$x$\n``",
        "> `a\n> $x$\n> b`",
        "- `a\n  \\(x\\)\n  b`",
        "`a\n$$\nx\n$$\nb`",
        "<code>$x$</code>",
        "text <CODE class=\"a\">$x$</code> text",
        "<pre>\n$x$\n\n$y$\n</pre>",
        "<pre><code>\necho $A $B\n</code></pre>",
        "<!-- $x$ -->",
        "> <!--\n> $$\n> x\n> $$\n> -->",
        "<!--\n\n$x$\n\n-->",
    ] {
        assert_eq!(prepared(source), (source.to_owned(), 0), "{source}");
    }
}

#[test]
fn formulas_outside_code_are_still_read() {
    for source in [
        "<code>a</code> $x$",
        "<pre>\na\n</pre>\n\n$x$",
        "<!-- a --> $x$",
        "a <!-- b\n\n$x$\n\n-->",
        "use <code> here\n\n$x$\n\n</code>",
        "a ` b\n\n$x$ `",
        "- a ` b\n- $x$ `",
        "| a ` |\n|---|\n| $x$ ` |",
        "\\`\n$x$\n`",
        "`<code>`\n\n$x$\n\n</code>",
        "`<!--` $x$ -->",
        "<codex> $x$ </codex>",
    ] {
        assert_eq!(prepared(source).1, 1, "{source}");
    }
}
