use telegram_document_text::{Address, Span, markdown};

fn address(written: &[u8]) -> Option<Address> {
    assert_eq!(written, "https://пример.рф/%D0%BF%D1%83%D1%82%D1%8C?q=%D1%91#%D1%8F".as_bytes());
    let text = b"https://xn--e1afmkfd.xn--p1ai/%D0%BF%D1%83%D1%82%D1%8C?q=%D1%91#%D1%8F";
    Some(Address { text: text.to_vec(), is_safe: true })
}

fn read(source: &str) -> Option<markdown::Markdown> {
    markdown::read(source.as_bytes(), address).0
}

fn text(page: &markdown::Markdown) -> &str {
    std::str::from_utf8(&page.text).unwrap()
}

fn path(page: &markdown::Markdown, run: &markdown::Run) -> Vec<u32> {
    let mut path = Vec::new();
    let mut component = run.component;
    while component > 0 {
        path.push(component);
        component = page.components[component as usize - 1].parent;
    }
    path
}

fn described(page: &markdown::Markdown) -> Vec<String> {
    const NAMES: [&str; 12] = ["p", "h", "ol", "ul", "li", "code", "quote", "rule", "table", "head", "row", "cell"];
    let units: Vec<u16> = text(page).encode_utf16().collect();
    let string = |span: Span| std::str::from_utf8(&page.strings[span.range()]).unwrap();
    let component = |id: u32| {
        let component = &page.components[id as usize - 1];
        let mut shown = NAMES[component.kind as usize].to_owned();
        if component.value > 0 {
            shown += &component.value.to_string();
        }
        if let Some(hint) = component.hint {
            shown += &format!("({})", string(hint));
        }
        let columns = &page.columns[component.columns.range()];
        if !columns.is_empty() {
            shown += &format!("{columns:?}");
        }
        format!("{shown}#{id}")
    };
    let run = |run: &markdown::Run| {
        let range = run.location as usize..(run.location + run.length) as usize;
        let mut shown = String::from_utf16(&units[range]).unwrap().replace('\n', "⏎");
        if run.style > 0 {
            shown += &format!(" +{}", run.style);
        }
        if let Some(link) = run.link {
            shown += &format!(" →{}", string(link));
        }
        if let Some(title) = run.title {
            shown += &format!(" «{}»", string(title));
        }
        let path: Vec<_> = path(page, run).into_iter().map(component).collect();
        format!("{shown} {}", path.join("/"))
    };
    page.runs.iter().map(run).collect()
}

#[test]
fn documents_read_as_on_the_mac() {
    let documents: &[(&str, &[&str])] = &[
        ("# One\nTwo\n===\n### Three ###\n####### Seven", &["One h1#1", "Two h1#2", "Three h3#3", "####### Seven p#4"]),
        (
            "one\ntwo  \nthree\\\nfour",
            &["one p#1", "  +64 p#1", "two p#1", "⏎ +128 p#1", "three p#1", "⏎ +128 p#1", "four p#1"],
        ),
        (
            "*a* **b** ***c*** ~~d~~ `e` _f_ __g__",
            &[
                "a +1 p#1",
                "  p#1",
                "b +2 p#1",
                "  p#1",
                "c +3 p#1",
                "  p#1",
                "d +32 p#1",
                "  p#1",
                "e +4 p#1",
                "  p#1",
                "f +1 p#1",
                "  p#1",
                "g +2 p#1",
            ],
        ),
        (
            "*a **b** c* **d *e* f**",
            &["a  +1 p#1", "b +3 p#1", " c +1 p#1", "  p#1", "d  +2 p#1", "e +3 p#1", " f +2 p#1"],
        ),
        ("a*b*c a_b_c 2*3*4 ** x **", &["a p#1", "b +1 p#1", "c a_b_c 2 p#1", "3 +1 p#1", "4 ** x ** p#1"]),
        (
            "`` a`b `` `one\ntwo` ``open `c` `d`",
            &["a`b +4 p#1", "  p#1", "one two +4 p#1", " ``open  p#1", "c +4 p#1", " `d` p#1"],
        ),
        (
            "- one\n- two\n\n  more\n  - deep\n    1. first\n    2. second\n- three",
            &[
                "one p#3/li1#2/ul#1",
                "two p#5/li2#4/ul#1",
                "more p#6/li2#4/ul#1",
                "deep p#9/li1#8/ul#7/li2#4/ul#1",
                "first p#12/li1#11/ol#10/li1#8/ul#7/li2#4/ul#1",
                "second p#14/li2#13/ol#10/li1#8/ul#7/li2#4/ul#1",
                "three p#16/li3#15/ul#1",
            ],
        ),
        (
            "7. seven\n8. eight\n9) other list",
            &["seven p#3/li7#2/ol#1", "eight p#5/li8#4/ol#1", "other list p#8/li9#7/ol#6"],
        ),
        ("- a\n+ b\n\n\n- [ ] task", &["a p#3/li1#2/ul#1", "b p#6/li1#5/ul#4", "[ ] task p#9/li1#8/ul#7"]),
        (
            "> quote\nlazy line\n> - item\n>\n> > deeper\n\nout",
            &[
                "quote p#2/quote#1",
                "  +64 p#2/quote#1",
                "lazy line p#2/quote#1",
                "item p#5/li1#4/ul#3/quote#1",
                "deeper p#7/quote#6/quote#1",
                "out p#8",
            ],
        ),
        (
            "    code\n\n      more\n\ntext\n```swift extra\nlet a = \"<b>\"\n```\n~~~\nopen fence",
            &["code⏎⏎  more⏎ code#1", "text p#2", "let a = \"<b>\"⏎ code(swift extra)#3", "open fence⏎ code#4"],
        ),
        ("***\ntext\n---\n___", &["⸻ rule#1", "text h2#2", "⸻ rule#3"]),
        (
            "| a | b | c |\n|:--|:-:|--:|\n| 1 | *2* | `x\\|y` |\n| only |\n\nafter",
            &[
                "a cell#3/head#2/table[0, 1, 2]#1",
                "b cell1#4/head#2/table[0, 1, 2]#1",
                "c cell2#5/head#2/table[0, 1, 2]#1",
                "1 cell#7/row1#6/table[0, 1, 2]#1",
                "2 +1 cell1#8/row1#6/table[0, 1, 2]#1",
                "x|y +4 cell2#9/row1#6/table[0, 1, 2]#1",
                "only cell#11/row2#10/table[0, 1, 2]#1",
                "after p#14",
            ],
        ),
        ("not | a\n| table\n-|-|-", &["not | a p#1", "  +64 p#1", "| table p#1", "  +64 p#1", "-|-|- p#1"]),
        (
            "text\n| a |\n|---|\n| 1 |\n> quote",
            &["text p#1", "a cell#4/head#3/table[0]#2", "1 cell#6/row1#5/table[0]#2", "quote p#8/quote#7"],
        ),
        (
            "[site](https://example.org/a \"Title\") [tag](tg://resolve?domain=test) [no](javascript:alert(1)) [file](file:///etc/passwd)",
            &[
                "site →https://example.org/a «Title» p#1",
                "  p#1",
                "tag →tg://resolve?domain=test p#1",
                "  p#1",
                "no p#1",
                "  p#1",
                "file p#1",
            ],
        ),
        (
            "[full][Ref] [ref][] [ref] [missing]\n\n[REF]: <https://example.org/x y> 'T'\n[ref]: https://second.example",
            &[
                "full →https://example.org/x%20y «T» p#1",
                "  p#1",
                "ref →https://example.org/x%20y «T» p#1",
                "  p#1",
                "ref →https://example.org/x%20y «T» p#1",
                " [missing] p#1",
            ],
        ),
        (
            "[ *a* `b`\nc ](https://example.org) ![alt *text*](https://example.org/p.png) ![](x)",
            &[" a bc  →https://example.org p#1", "  p#1", "alt text p#1", "  p#1", "\u{fffc} p#1"],
        ),
        (
            "[a [b](https://b.example) c](https://c.example) [x](https://example.org/(y)) [z](https://example.org/a\\)b)",
            &[
                "[a  p#1",
                "b →https://b.example p#1",
                " c]( p#1",
                "https://c.example →https://c.example p#1",
                ")  p#1",
                "x →https://example.org/(y) p#1",
                "  p#1",
                "z →https://example.org/a)b p#1",
            ],
        ),
        (
            "<https://example.org/?a=1&b=2> <me@example.org> https://example.org/a_b. www.example.org/x) (www.example.org)",
            &[
                "https://example.org/?a=1&b=2 →https://example.org/?a=1&b=2 p#1",
                "  p#1",
                "me@example.org p#1",
                "  p#1",
                "https://example.org/a_b →https://example.org/a_b p#1",
                ".  p#1",
                "www.example.org/x →http://www.example.org/x p#1",
                ") ( p#1",
                "www.example.org →http://www.example.org p#1",
                ") p#1",
            ],
        ),
        (
            "[пример](https://пример.рф/путь?q=ё#я) [space](<https://example.org/a b%20c%zz|d>)",
            &[
                "пример →https://xn--e1afmkfd.xn--p1ai/%D0%BF%D1%83%D1%82%D1%8C?q=%D1%91#%D1%8F p#1",
                "  p#1",
                "space →https://example.org/a%20b%20c%25zz%7Cd p#1",
            ],
        ),
        (
            "[spaces](< https://example.org/a >) [marks](https://exam\u{200e}ple.org/\u{202b}b)",
            &["spaces →https://example.org/a p#1", "  p#1", "marks →https://example.org/b p#1"],
        ),
        (
            "https://example.org/&amp; ftp://example.org x@example.org",
            &[
                "https://example.org/ →https://example.org/ p#1",
                "&  p#1",
                "ftp://example.org p#1",
                "  p#1",
                "x@example.org p#1",
            ],
        ),
        ("&amp; &copy; &#65; &#x42; &#0; &nosuch; \\* \\a \\&amp;", &["& © A B \u{fffd} &nosuch; * \\a &amp; p#1"]),
        (
            "a <b>bold</b> <!-- note --> <br/> c <1",
            &[
                "a  p#1",
                "<b> +256 p#1",
                "bold p#1",
                "</b> +256 p#1",
                "  p#1",
                "<!-- note --> +256 p#1",
                "  p#1",
                "<br/> +256 p#1",
                " c <1 p#1",
            ],
        ),
        (
            "<div>\n*raw*\n</div>\n\n<details>\n<summary>More</summary>\n\n**text**\n\n</details>\n<script>\nalert(1)\n\nx</script>\nend",
            &["*raw* p#3", "More p#4", "text +2 p#1", "x p#2", "</script> +256 p#2", "  +64 p#2", "end p#2"],
        ),
        (
            "\u{feff}мир 你好 🙂\r\n\r\nстрока\rещё\0",
            &["мир 你好 🙂 p#1", "строка p#2", "  +64 p#2", "ещё\u{fffd} p#2"],
        ),
        ("-\tone\n\n\ttwo\n1.\n\n   no", &["one p#3/li1#2/ul#1", "two p#4/li1#2/ul#1", "no p#7"]),
        ("^[plain](inflect: true) ^[kept] note^[1]", &["plain ^[kept] note^[1] p#1"]),
        ("[only]: https://example.org\n\n# \n\n>\n\n-", &[]),
        ("a\n-\n\n* * *\n- - x\n", &["a h2#1", "⸻ rule#2", "x p#7/li1#6/ul#5/li1#4/ul#3"]),
        (
            "\\# no\n#no\n # yes\n    # code\na\n    # text",
            &["# no p#1", "  +64 p#1", "#no p#1", "yes h1#2", "# code⏎ code#3", "a p#4", "  +64 p#4", "# text p#4"],
        ),
    ];
    for &(source, runs) in documents {
        assert_eq!(described(&read(source).unwrap()), runs, "{source:?}");
    }
}

#[test]
fn an_unknown_name_stays_as_written_and_deep_lists_keep_counting() {
    assert_eq!(text(&read("&HilbertSpaces; &amp &;").unwrap()), "&HilbertSpaces; &amp &;");
    let nested: String = (0..12).map(|depth| "  ".repeat(depth) + "- a\n").collect();
    let page = read(&(nested + "- b\n- c")).unwrap();
    let outer = |run: &markdown::Run| {
        let path = path(&page, run);
        page.components[path[path.len() - 2] as usize - 1].value
    };
    assert_eq!(page.runs.iter().map(outer).collect::<Vec<_>>()[page.runs.len() - 3..], [1, 2, 3]);
}

#[test]
fn deeply_nested_lists_keep_their_path() {
    let page = read(&("- ".repeat(40) + "a\n\nb")).unwrap();
    assert_eq!(page.runs.iter().map(|run| path(&page, run).len()).collect::<Vec<_>>(), [81, 1]);
}
