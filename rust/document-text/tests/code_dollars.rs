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

#[test]
fn latex_quotes_of_one_formula_do_not_pair_with_those_of_the_next() {
    for (source, count) in [
        ("$\\text{``a''}$\n$\\text{``b''}$", 2),
        ("$\\text{`a'}$\n$\\text{`b'}$", 2),
        ("\\(\\text{``a''}\\)\n\\(\\text{``b''}\\)", 2),
        ("$$\\text{``a''}$$\n$$\\text{``b''}$$", 2),
        ("$$\n\\text{``a''}\n$$\n$$\n\\text{``b''}\n$$", 2),
        ("\\[\n\\text{``a''}\n\\]\n\\[\n\\text{``b''}\n\\]", 2),
        ("He said $\\text{`a'}$ and\nthen $\\text{`b'}$ too.", 2),
        ("> $\\text{``a''}$\n> $\\text{``b''}$", 2),
        ("> $$\n> \\text{``a''}\n> $$\n> $$\n> \\text{``b''}\n> $$", 2),
        ("- $\\text{``a''}$\n  $\\text{``b''}$", 2),
        ("| $\\text{``a''}$ |\n|---|\n| $\\text{``b''}$ |", 2),
        ("\"$\\text{``a''}$\"\n\"$\\text{``b''}$\"", 2),
        ("$\\text{`a'}$\nrun `x` now", 1),
        ("It costs $5.\n`a\n$x$\nb`", 0),
        ("It costs $5, run `a$\nb`", 0),
        ("An open $ before `a\n$x$\nb`", 0),
        ("`a$` then\n$x$", 1),
        ("a ` b\n$\\text{`x'}$", 0),
        ("`$\\text{``a''}$\n$\\text{``b''}$`", 0),
    ] {
        assert_eq!(prepared(source).1, count, "{source}");
    }
}
