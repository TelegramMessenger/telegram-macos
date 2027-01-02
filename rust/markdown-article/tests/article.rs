#[allow(dead_code)]
mod corpus;

use corpus::message::*;
use telegram_markdown_article::*;

type Run<'a> = (&'a str, u32, &'a [Part]);

const TEXT: &[Part] = &[Part { identity: 1, kind: PARAGRAPH, value: 0, hint: None, columns: &[] }];

fn draft(runs: &[Run]) -> Draft {
    let mut draft = Draft::default();
    runs.iter().for_each(|&(text, style, parts)| draft.run(text, Look { style, ..Look::default() }, parts));
    draft
}

fn shown(message: &[u8]) -> Option<String> {
    let message = Message::read(message)?;
    let article = article(&message, |link| Some(link.into()))?;
    Some(article.blocks.iter().map(block).collect::<Vec<_>>().join("\n"))
}

fn blocks(runs: &[Run]) -> String {
    shown(&draft(runs).message()).unwrap()
}

fn text(text: &Text) -> String {
    let pieces = text.pieces.iter().map(|piece| {
        let words = match &piece.content {
            Content::Words(words) => words.to_string(),
            Content::Formula(picture) => format!("${picture}"),
        };
        let names = [
            (style::BOLD, "bold"),
            (style::ITALIC, "italic"),
            (style::STRIKETHROUGH, "strike"),
            (style::FIXED, "fixed"),
        ];
        let names = names.iter().filter(|(style, _)| piece.style & style != 0).map(|(_, name)| name.to_string());
        let link = piece.link.iter().map(|link| format!("link {link}"));
        let tags = piece.tags.iter().map(|tag| format!("{tag:?}").to_lowercase());
        let names: Vec<_> = names.chain(link).chain(tags).collect();
        if names.is_empty() { words } else { format!("{{{}: {words}}}", names.join(", ")) }
    });
    pieces.collect::<Vec<_>>().join("|")
}

fn block(block: &Block) -> String {
    match block {
        Block::Anchor(name) => format!("#{name}"),
        Block::Heading { level, text: heading } => format!("h{level} {}", text(heading)),
        Block::Paragraph(words) => format!("p {}", text(words)),
        Block::Code { language, text: code } => format!("code {language:?} {}", text(code)),
        Block::Divider => "divider".to_owned(),
        Block::Quote(blocks) => format!("quote[{}]", blocks.iter().map(self::block).collect::<Vec<_>>().join("; ")),
        Block::List { is_ordered, items } => {
            let items = items.iter().map(|item| {
                let label = match item.label {
                    Label::None => "-".to_owned(),
                    Label::Number(number) => format!("{number}."),
                    Label::Task { is_done } => format!("[{}]", if is_done { "x" } else { " " }),
                };
                match &item.entry {
                    Entry::Text(words) => format!("{label} {}", text(words)),
                    Entry::Blocks(blocks) => {
                        format!("{label} [{}]", blocks.iter().map(self::block).collect::<Vec<_>>().join("; "))
                    }
                }
            });
            format!("{}[{}]", if *is_ordered { "ol" } else { "ul" }, items.collect::<Vec<_>>().join("; "))
        }
        Block::Table(rows) => {
            let rows = rows.iter().map(|row| {
                let cells = row.cells.iter().map(|cell| format!("{:?} {}", cell.side, text(&cell.text)));
                format!("{}{}", if row.is_header { "header " } else { "" }, cells.collect::<Vec<_>>().join(" / "))
            });
            format!("table[{}]", rows.collect::<Vec<_>>().join("; "))
        }
        Block::Formula(picture) => format!("formula {picture}"),
    }
}

fn heading(identity: u32, level: u32) -> [Part; 1] {
    [Part { value: level, ..part(identity, HEADING) }]
}

fn item(list: u32, kind: u32, identity: u32, number: u32) -> [Part; 3] {
    [part(identity + 100, PARAGRAPH), Part { value: number, ..part(identity, ITEM) }, part(list, kind)]
}

#[test]
fn headings_keep_their_level_and_get_anchors() {
    let parts: Vec<_> = (1..=6).map(|level| heading(level, level)).collect();
    let runs: Vec<Run> = parts.iter().map(|parts| ("Part 1", 0, &parts[..])).collect();
    let expected = "#part-1\nh1 Part 1\n#part-1-1\nh2 Part 1\n#part-1-2\nh3 Part 1\n#part-1-3\nh4 Part 1\n\
                    #part-1-4\nh5 Part 1\n#part-1-5\nh6 Part 1";
    assert_eq!(blocks(&runs), expected);
    let titles: Vec<_> = (1..=6).map(|level| format!("Part {level}")).collect();
    let distinct: Vec<Run> = titles.iter().zip(&parts).map(|(title, parts)| (title.as_str(), 0, &parts[..])).collect();
    let distinct_expected = "#part-1\nh1 Part 1\n#part-2\nh2 Part 2\n#part-3\nh3 Part 3\n#part-4\nh4 Part 4\n\
                             #part-5\nh5 Part 5\n#part-6\nh6 Part 6";
    assert_eq!(blocks(&distinct), distinct_expected);
}

#[test]
fn an_anchor_keeps_the_letters_of_its_heading() {
    let at_level = |level, headings: &[&str]| -> Vec<String> {
        let parts: Vec<_> = (1..).take(headings.len()).map(|identity| heading(identity, level)).collect();
        let runs: Vec<Run> = headings.iter().zip(&parts).map(|(text, parts)| (*text, 0, &parts[..])).collect();
        blocks(&runs).lines().filter_map(|line| line.strip_prefix('#')).map(str::to_owned).collect()
    };
    let anchors = |headings: &[&str]| at_level(1, headings);
    let headings = ["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी", "ΟΔΟΣ"];
    assert_eq!(anchors(&headings), ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी", "οδοσ"]);
    let headings = ["Build & Run", "my_function()", "What's new?", "v1.2 — beta", "pre-release", "C++", "🚀 Start"];
    let expected = ["build--run", "my_function", "whats-new", "v12--beta", "pre-release", "c", "-start"];
    assert_eq!(anchors(&headings), expected);
    assert_eq!(anchors(&["🚀", "..."]), [""; 0]);
    assert_eq!(anchors(&["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"]);
    assert_eq!(anchors(&["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"]);
    assert_eq!(anchors(&["\u{E9}", "e\u{301}"]), ["\u{E9}", "e\u{301}-1"]);

    let headers = |headings: &[&str]| at_level(2, headings);
    let headings = ["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी"];
    assert_eq!(headers(&headings), ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी"]);
    let headings = ["Build & Run", "my_function()", "Q&A", "What's new?", "v1.2 — beta", "pre-release", "C++"];
    assert_eq!(headers(&headings), ["build--run", "my_function", "qa", "whats-new", "v12--beta", "pre-release", "c"]);
    assert_eq!(headers(&["🚀 Getting started", "🚀", "..."]), ["-getting-started"]);
    assert_eq!(headers(&["Usage", "Usage", "Usage"]), ["usage", "usage-1", "usage-2"]);
    assert_eq!(headers(&["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"]);
    assert_eq!(headers(&["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"]);
}

#[test]
fn styles_nest_and_plain_words_join() {
    let runs: [Run; 6] = [
        ("a", STRONG | EMPHASIS, TEXT),
        ("b", STRIKETHROUGH, TEXT),
        ("c", INLINE_CODE, TEXT),
        (" ", SOFT_BREAK, TEXT),
        ("x", HARD_BREAK, TEXT),
        ("d", 0, TEXT),
    ];
    assert_eq!(blocks(&runs), "p {bold, italic: a}|{strike: b}|{fixed: c}| \nd");
}

#[test]
fn allowed_tags_style_the_text_and_a_break_swallows_the_soft_one() {
    let runs: [Run; 11] = [
        ("<mark>", HTML, TEXT),
        ("a", 0, TEXT),
        ("<SUB>", HTML, TEXT),
        ("b", 0, TEXT),
        ("</mark>", HTML, TEXT),
        ("c", 0, TEXT),
        ("</sub>", HTML, TEXT),
        ("<br>", HTML, TEXT),
        (" ", SOFT_BREAK, TEXT),
        ("d", 0, TEXT),
        ("<i>", HTML, TEXT),
    ];
    assert_eq!(blocks(&runs), "p {marked: a}|{marked, subscript: b}|{subscript: c}|\nd<i>");
    for tag in ["<br>", "<br/>", "<br />", " <BR/> "] {
        assert_eq!(blocks(&[("a", 0, TEXT), (tag, HTML, TEXT), (" ", SOFT_BREAK, TEXT), ("b", 0, TEXT)]), "p a\nb");
    }
    assert_eq!(blocks(&[("<u>", 0, TEXT), ("a", 0, TEXT)]), "p <u>a");
}

#[test]
fn adjacent_html_breaks_keep_each_line_break() {
    let table = Part { columns: &[0, 0], ..part(1, TABLE) };
    let left = [part(3, CELL), part(2, ROW), table];
    let right = [Part { value: 1, ..part(4, CELL) }, part(2, ROW), table];
    let runs = [
        ("Удалить свойство", 0, &left[..]),
        ("Cmd+Backspace", INLINE_CODE, &right[..]),
        ("<br><br>", HTML, &right[..]),
        ("если выделены какие-либо свойства, будет удалено выделение.", 0, &right[..]),
    ];
    assert_eq!(
        blocks(&runs),
        "table[Left Удалить свойство / Left {fixed: Cmd+Backspace}|\n\nесли выделены какие-либо свойства, будет удалено выделение.]"
    );
    assert_eq!(
        blocks(&[("a", 0, TEXT), ("<BR/><br /><br>", HTML, TEXT), (" ", SOFT_BREAK, TEXT), ("b", 0, TEXT)]),
        "p a\n\n\nb"
    );
    assert_eq!(blocks(&[("<br><br>", INLINE_CODE, TEXT)]), "p {fixed: <br><br>}");
}

#[test]
fn adjacent_tags_in_one_run_each_style_the_text() {
    let ion = [
        ("SO", 0, TEXT),
        ("<sub>", HTML, TEXT),
        ("4", 0, TEXT),
        ("</sub><sup>", HTML, TEXT),
        ("2-", 0, TEXT),
        ("</sup>", HTML, TEXT),
        (" ion", 0, TEXT),
    ];
    assert_eq!(blocks(&ion), "p SO|{subscript: 4}|{superscript: 2-}| ion");
    let nested =
        [("<u><mark>", HTML, TEXT), ("both", 0, TEXT), ("</mark></u><br>", HTML, TEXT), (" ", SOFT_BREAK, TEXT), ("next", 0, TEXT)];
    assert_eq!(blocks(&nested), "p {underline, marked: both}|\nnext");
    let unknown = [("<sub>", HTML, TEXT), ("2", 0, TEXT), ("</sub></b>", HTML, TEXT), (" a", 0, TEXT)];
    assert_eq!(blocks(&unknown), "p {subscript: 2}|</b> a");
    assert_eq!(blocks(&[("<!-- <u><sub><mark> -->", HTML, TEXT), ("a", 0, TEXT)]), "p <!-- <u><sub><mark> -->a");
    assert_eq!(blocks(&[("<u><sub>", INLINE_CODE, TEXT)]), "p {fixed: <u><sub>}");
}

#[test]
fn only_tags_outside_literal_markup_change_the_line() {
    for note in [
        "<!--note-->",
        "<!-- <u><br><mark> -->",
        "<span title='><br><'>",
        "<![CDATA[<u><br><mark>]]>",
        "<?note <u><br><mark>?>",
    ] {
        let joined = format!("</sub>{note}<br>");
        let runs = [
            ("H", 0, TEXT),
            ("<sub>", HTML, TEXT),
            ("2", 0, TEXT),
            (&joined, HTML, TEXT),
            ("O", 0, TEXT),
        ];
        assert_eq!(blocks(&runs), format!("p H|{{subscript: 2}}|{note}\nO"));
    }
}

#[test]
fn the_last_newline_of_code_goes_even_when_two_runs_hold_it() {
    let code = [part(1, CODE)];
    let shown = |texts: [&str; 2]| {
        blocks(&[(texts[0], 0, &code), (texts[1], INLINE_CODE, &code), ("-", 0, &[part(2, DIVIDER)])])
    };
    assert_eq!(shown(["a\r", "\n"]), "code None a\ndivider");
    assert_eq!(shown(["a\r\r", "\n"]), "code None a\r\ndivider");
    assert_eq!(shown(["a", "\n"]), "code None a\ndivider");
    assert_eq!(shown(["a\r", "b\n"]), "code None a\r|{fixed: b}\ndivider");
    assert_eq!(shown(["\r", "\n"]), "divider");
    let followed_by_paragraph = |first, last| {
        blocks(&[(first, 0, &code), (last, INLINE_CODE, &code), ("end", 0, &[part(2, PARAGRAPH)])])
    };
    assert_eq!(followed_by_paragraph("a\r", "\n"), "code None a\np end");
    assert_eq!(followed_by_paragraph("a\r\r", "\n"), "code None a\r\np end");
    assert_eq!(followed_by_paragraph("a", "\n"), "code None a\np end");
    assert_eq!(followed_by_paragraph("a\r", "b\n"), "code None a\r|{fixed: b}\np end");
    assert_eq!(followed_by_paragraph("\r", "\n"), "p end");
    let swift = [Part { hint: Some(" Swift "), ..part(1, CODE) }];
    let empty = [Part { hint: Some(" "), ..part(2, CODE) }];
    assert_eq!(blocks(&[("a\r\n", 0, &swift), ("b\n\n", 0, &empty)]), "code Some(\"swift\") a\ncode None b\n");
}

#[test]
fn lists_keep_numbers_nesting_and_tasks() {
    let (third, fourth) = (item(1, NUMBERS, 2, 3), item(1, NUMBERS, 3, 4));
    let inner = [&item(20, BULLETS, 21, 1)[..], &fourth[1..]].concat();
    let shown = blocks(&[("three", 0, &third), ("four", 0, &fourth), ("inner", 0, &inner)]);
    assert_eq!(shown, "ol[3. three; 4. [p four; ul[- inner]]]");
    let task = |number| item(1, BULLETS, number, number);
    let runs: [Run; 5] = [
        ("[ ] open", 0, &task(2)),
        ("[X] done", 0, &task(3)),
        ("[ ]", 0, &task(4)),
        ("[]byte", 0, &task(5)),
        ("[ ] \u{301}", 0, &task(6)),
    ];
    assert_eq!(blocks(&runs), "ul[[ ] open; [x] done; [ ]  ; - []byte; - [ ] \u{301}]");
    let runs: [Run; 4] = [("[", 0, &task(2)), ("x", STRONG, &task(2)), ("] a", 0, &task(2)), ("b", STRONG, &task(2))];
    assert_eq!(blocks(&runs), "ul[[x] a|{bold: b}]");
    assert_eq!(runs_task_style(), "ul[[ ] {bold, link 0: one}]");
}

fn runs_task_style() -> String {
    let mut draft = Draft::default();
    draft.run(
        "[ ] one",
        Look { link: Some("https://example.com"), style: STRONG, ..Look::default() },
        &item(1, BULLETS, 2, 1),
    );
    let bytes = draft.message();
    let message = Message::read(&bytes).unwrap();
    article(&message, |link| Some(link.into())).unwrap().blocks.iter().map(block).collect::<Vec<_>>().join("\n")
}

#[test]
fn right_to_left_text_keeps_its_order_around_links_and_numbers() {
    let mut draft = Draft::default();
    draft.run("\u{645}\u{631}\u{62d}\u{628}\u{627} ", Look::default(), TEXT);
    draft.run(
        "\u{628}\u{643}",
        Look { link: Some("https://example.com/%D9%85"), style: STRONG, ..Look::default() },
        TEXT,
    );
    draft.run(" 42!", Look::default(), TEXT);
    draft.run("\u{5e9}\u{5dc}\u{5d5}\u{5dd} \u{5e2}\u{5d5}\u{5dc}\u{5dd}", Look::default(), &heading(2, 2));
    assert_eq!(
        shown(&draft.message()).unwrap(),
        "p \u{645}\u{631}\u{62d}\u{628}\u{627} |{bold, link 0: \u{628}\u{643}}| 42!\n#\u{5e9}\u{5dc}\u{5d5}\u{5dd}-\u{5e2}\u{5d5}\u{5dc}\u{5dd}\nh2 \u{5e9}\u{5dc}\u{5d5}\u{5dd} \u{5e2}\u{5d5}\u{5dc}\u{5dd}"
    );
}

#[test]
fn task_markers_accept_whitespace_across_styled_runs() {
    let parts = item(1, BULLETS, 2, 1);
    for (marker, label) in [("[x]", "[x]"), ("[X]", "[x]"), ("[ ]", "[ ]")] {
        for separator in ['\t', '\u{a0}', '\u{2003}', '\u{3000}'] {
            let line = format!("{marker}{separator}Review");
            assert_eq!(blocks(&[(&line, 0, &parts)]), format!("ul[{label} Review]"));
            let prefix = format!("{marker}{separator}");
            let styled = blocks(&[(&prefix, 0, &parts), ("Review", STRONG, &parts)]);
            assert_eq!(styled, format!("ul[{label} {{bold: Review}}]"));
        }
    }
    assert_eq!(blocks(&[("[x]", 0, &parts), ("\u{2003}Review", STRONG, &parts)]), "ul[[x] {bold: Review}]");
    assert_eq!(blocks(&[("[X]\r", 0, &parts), ("\nReview", STRONG, &parts)]), "ul[[x] {bold: Review}]");
    assert_eq!(blocks(&[("[x]\t\u{301}Review", 0, &parts)]), "ul[[x] \u{301}Review]");
    assert_eq!(blocks(&[("[ ]\u{2028}\u{301}Review", 0, &parts)]), "ul[[ ] \u{301}Review]");
    assert_eq!(blocks(&[("[x]\u{a0}\u{301}Review", 0, &parts)]), "ul[- [x]\u{a0}\u{301}Review]");
    assert_eq!(blocks(&[("[x]Review", 0, &parts)]), "ul[- [x]Review]");
}

#[test]
fn a_task_marker_cannot_skip_a_formula() {
    let parts = item(1, BULLETS, 2, 1);
    let render = |line: &str| {
        let mut page = draft(&[(line, 0, &parts)]);
        page.formula("TGMDMATH0TGMD", "x", false, Some((1, 1, [10.2, 5.0, 20.0, 4.0, 1.0])));
        shown(&page.message()).unwrap()
    };
    assert_eq!(render("TGMDMATH0TGMD[x] label"), "ul[- $0|[x] label]");
    assert_eq!(render("[TGMDMATH0TGMDx]\tlabel"), "ul[- [|$0|x]\tlabel]");
    assert_eq!(render("[x]TGMDMATH0TGMD\nlabel"), "ul[- [x]|$0|\nlabel]");
    assert_eq!(render("[x]TGMDMATH0TGMD"), "ul[- [x]|$0]");
    assert_eq!(render("[x] TGMDMATH0TGMD"), "ul[[x] $0]");
    assert_eq!(render("[ ]\nTGMDMATH0TGMD"), "ul[[ ] $0]");
}

#[test]
fn tables_fill_missing_cells_and_draw_boxes() {
    let table = Part { columns: &[0, 1, 2], ..part(1, TABLE) };
    let cell = |row: u32, column| {
        let kind = if row == 2 { HEADER_ROW } else { ROW };
        [Part { value: column, ..part(row * 10 + column, CELL) }, part(row, kind), table]
    };
    let shown = blocks(&[("h", 0, &cell(2, 0)), ("i", 0, &cell(2, 2)), ("[x] a", 0, &cell(3, 1))]);
    assert_eq!(shown, "table[header Left h / Center  / Right i; Left  / Center \u{2611} a / Right ]");
    let marked = |text| blocks(&[(text, 0, &cell(3, 0))]);
    assert_eq!(marked("[]"), "table[Left \u{2610} / Center  / Right ]");
    assert_eq!(marked("[ ]\tb"), "table[Left \u{2610}\tb / Center  / Right ]");
    assert_eq!(marked("[]byte"), "table[Left []byte / Center  / Right ]");
    assert_eq!(marked("[X]-axis"), "table[Left [X]-axis / Center  / Right ]");
    let split: [Run; 2] = [("[]", 0, &cell(3, 0)), ("Node", EMPHASIS, &cell(3, 0))];
    assert_eq!(blocks(&split), "table[Left []|{italic: Node} / Center  / Right ]");
    let cell_one = [part(3, CELL), Part { value: 1, ..part(2, ROW) }, Part { columns: &[0], ..part(1, TABLE) }];
    let mut blocked = Draft::default();
    blocked.run("[x] done", Look { link: Some("https://blocked.example"), ..Look::default() }, &cell_one);
    let bytes = blocked.message();
    let message = Message::read(&bytes).unwrap();
    assert_eq!(
        article(&message, |_| None).unwrap().blocks.iter().map(block).collect::<Vec<_>>(),
        ["table[Left \u{2611} done]"]
    );
    assert_eq!(blocks(&[("[ ] ", 0, &cell_one), ("todo", STRONG, &cell_one)]), "table[Left \u{2610} |{bold: todo}]");
    assert_eq!(blocks(&[("[]", 0, &cell_one), ("Node", EMPHASIS, &cell_one)]), "table[Left []|{italic: Node}]");
}

#[test]
fn a_single_cell_replaces_only_standalone_markers() {
    let table = Part { columns: &[0], ..part(1, TABLE) };
    let cell = [part(3, CELL), Part { value: 1, ..part(2, ROW) }, table];
    let marked = |text| blocks(&[(text, 0, &cell)]);
    assert_eq!(marked("[]"), "table[Left \u{2610}]");
    assert_eq!(marked("[x] done"), "table[Left \u{2611} done]");
    assert_eq!(marked("[]byte"), "table[Left []byte]");
    assert_eq!(marked("[X]-axis"), "table[Left [X]-axis]");
}

#[test]
fn a_table_checkbox_cannot_skip_a_formula() {
    let table = Part { columns: &[0], ..part(1, TABLE) };
    let cell = [part(3, CELL), part(2, ROW), table];
    let render = |line: &str| {
        let mut page = draft(&[(line, 0, &cell)]);
        page.formula("TGMDMATH0TGMD", "x", false, Some((1, 1, [10.2, 5.0, 20.0, 4.0, 1.0])));
        shown(&page.message()).unwrap()
    };
    assert_eq!(render("[x]TGMDMATH0TGMD"), "table[Left [x]|$0]");
    assert_eq!(render("[]TGMDMATH0TGMD label"), "table[Left []|$0| label]");
    assert_eq!(render("[ ]TGMDMATH0TGMD"), "table[Left [ ]|$0]");
    assert_eq!(render("[x] TGMDMATH0TGMD"), "table[Left \u{2611} |$0]");
    assert_eq!(render("[]\tTGMDMATH0TGMD"), "table[Left \u{2610}\t|$0]");
    assert_eq!(render("TGMDMATH0TGMD[x] label"), "table[Left $0|[x] label]");
}

#[test]
fn the_caller_decides_about_every_link() {
    let mut draft = Draft::default();
    for (text, link) in [("a", "https://example.com/a"), ("b", "https://blocked.example"), ("c", "tg://settings")] {
        draft.run(text, Look { link: Some(link), ..Look::default() }, TEXT);
        draft.run(".", Look { link: Some(link), style: STRONG, ..Look::default() }, TEXT);
    }
    let message = draft.message();
    let message = Message::read(&message).unwrap();
    let mut asked = Vec::new();
    let article = article(&message, |link| {
        asked.push(link);
        match link {
            "https://blocked.example" => None,
            "tg://settings" => Some("shown".into()),
            _ => Some(link.into()),
        }
    });
    let article = article.unwrap();
    let Block::Paragraph(paragraph) = &article.blocks[0] else { panic!() };
    assert_eq!(text(paragraph), "{link 0: a}|{bold, link 0: .}|b|{bold: .}|{link 1: c}|{bold, link 1: .}");
    assert_eq!(article.links, ["https://example.com/a", "shown"]);
    assert_eq!(asked, ["https://example.com/a", "https://blocked.example", "tg://settings"]);
    let mut mixed = Draft::default();
    for (word, link) in [
        ("a", Some("https://example.com/a")),
        ("b", Some("tg://resolve?domain=b")),
        ("c", Some("https://blocked.example")),
        ("d", None),
    ] {
        mixed.run(word, Look { link, ..Look::default() }, TEXT);
    }
    let bytes = mixed.message();
    let message = Message::read(&bytes).unwrap();
    assert_eq!(
        telegram_markdown_article::article(&message, |_| None).unwrap().blocks.iter().map(block).collect::<Vec<_>>(),
        ["p abcd"]
    );
}

#[test]
fn a_message_with_a_picture_or_an_unsafe_link_is_refused() {
    let accepts = |look| {
        let mut draft = Draft::default();
        draft.run("a", look, TEXT);
        shown(&draft.message()).is_some()
    };
    assert!(accepts(Look { link: Some("https://example.com"), title: Some("a"), ..Look::default() }));
    assert!(!accepts(Look { image: Some("https://example.com/a.png"), ..Look::default() }));
    for link in ["file:///tmp/guide.md#intro", "#intro", "", "javascript:a", "https://a b.org"] {
        assert!(!accepts(Look { link: Some(link), ..Look::default() }), "{link}");
    }
}

#[test]
fn formulas_are_drawn_once_and_fall_back_to_their_text() {
    let (second, third) = ([part(2, PARAGRAPH)], [part(3, PARAGRAPH)]);
    let mut draft = draft(&[
        ("🦆 TGMDMATH1TGMD, TGMDMATH1TGMD TGMDMATH9TGMD", 0, TEXT),
        (" ", STRONG, &second),
        ("TGMDMATH2TGMD", EMPHASIS, &second),
        ("TGMDMATH3TGMD", 0, &third),
    ]);
    let picture = Some((1, 1, [10.2, 5.0, 20.0, 4.0, 1.0]));
    draft.formula("TGMDMATH3TGMD", "x^3", true, None);
    draft.formula("TGMDMATH1TGMD", "x^1", false, picture);
    draft.formula("TGMDMATH2TGMD", "x^2", true, picture);
    let message = draft.message();
    assert_eq!(shown(&message).unwrap(), "p 🦆 |$0|, |$0| TGMDMATH9TGMD\nformula 1\np x^3");
    let message = Message::read(&message).unwrap();
    let formulas = article(&message, |_| None).unwrap().formulas;
    let latex = formulas.iter().map(|&formula| message.formulas()[formula as usize].latex);
    assert_eq!(latex.collect::<Vec<_>>(), ["x^1", "x^2"]);
}

#[test]
fn a_formula_repeated_by_the_text_does_not_grow_without_end() {
    let repeated = |count: usize, picture| {
        let mut draft = draft(&[(&"TGMDMATH0TGMD".repeat(count), 0, TEXT)]);
        draft.formula("TGMDMATH0TGMD", &"x".repeat(4_000), true, picture);
        shown(&draft.message()).is_some()
    };
    assert_eq!([100, 101].map(|count| repeated(count, None)), [true, false]);
    assert!(repeated(101, Some((1, 1, [10.0, 5.0, 20.0, 4.0, 1.0]))));
}

#[test]
fn the_title_and_the_first_words_are_found() {
    let found = |runs: &[Run]| {
        let message = draft(runs).message();
        let message = Message::read(&message).unwrap();
        let article = article(&message, |_| None).unwrap();
        (article.title().map(String::from), article.first_words().map(String::from))
    };
    let (title, listed) = (heading(1, 1), item(5, BULLETS, 6, 1));
    let quoted = [part(8, PARAGRAPH), part(9, QUOTE)];
    let both = found(&[("Title", 0, &title), ("quoted", 0, &quoted), ("item", 0, &listed)]);
    assert_eq!(both, (Some("Title".to_owned()), Some("item".to_owned())));
    assert_eq!(found(&[("quoted", 0, &quoted)]), (None, None));
}

#[test]
fn nothing_to_show_is_no_article() {
    assert_eq!(shown(&Draft::default().message()), None);
    assert_eq!(shown(&draft(&[("a", 0, &[])]).message()), None);
    assert_eq!(shown(&draft(&[("\n", 0, &[part(1, CODE)])]).message()), None);
}

#[test]
fn level_two_anchors_preserve_letters_spaces_and_unique_suffixes() {
    let anchors = |headings: &[&str]| {
        let mut draft = Draft::default();
        for (i, title) in headings.iter().enumerate() {
            draft.run(title, Look::default(), &heading(i as u32 + 1, 2));
        }
        let bytes = draft.message();
        let message = Message::read(&bytes).unwrap();
        article(&message, |_| None).unwrap().blocks.into_iter().filter_map(|block| match block {
            Block::Anchor(name) => Some(name),
            _ => None,
        }).collect::<Vec<_>>()
    };
    assert_eq!(anchors(&["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी"]),
               ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी"]);
    assert_eq!(anchors(&["Build & Run", "my_function()", "Q&A", "What's new?", "v1.2 — beta", "pre-release", "C++"]),
               ["build--run", "my_function", "qa", "whats-new", "v12--beta", "pre-release", "c"]);
    assert_eq!(anchors(&["🚀 Getting started", "🚀", "..."]), ["-getting-started"]);
    assert_eq!(anchors(&["Usage", "Usage", "Usage"]), ["usage", "usage-1", "usage-2"]);
    assert_eq!(anchors(&["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"]);
    assert_eq!(anchors(&["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"]);
}

#[test]
fn code_drops_one_final_newline_before_the_next_paragraph() {
    let code = [part(1, CODE)];
    let shown = |a, b| blocks(&[(a, 0, &code), (b, INLINE_CODE, &code), ("end", 0, &[part(2, PARAGRAPH)])]);
    assert_eq!(shown("a\r", "\n"), "code None a\np end");
    assert_eq!(shown("a\r\r", "\n"), "code None a\r\np end");
    assert_eq!(shown("a", "\n"), "code None a\np end");
    assert_eq!(shown("a\r", "b\n"), "code None a\r|{fixed: b}\np end");
    assert_eq!(shown("\r", "\n"), "p end");
    for tag in ["u", "sub", "sup", "mark"] {
        let (open, close) = (format!("<{tag}>"), format!("</{tag}>"));
        let name = match tag {
            "u" => "underline",
            "sub" => "subscript",
            "sup" => "superscript",
            _ => "marked",
        };
        assert_eq!(
            blocks(&[(&open, HTML, TEXT), ("a", 0, TEXT), (&close, HTML, TEXT), ("b", 0, TEXT)]),
            format!("p {{{name}: a}}|b")
        );
    }
    let quote = [part(2, PARAGRAPH), part(1, QUOTE)];
    let swift = [Part { hint: Some(" Swift "), ..part(4, CODE) }];
    let blank = [part(5, CODE)];
    let empty_hint = [Part { hint: Some(" "), ..part(6, CODE) }];
    assert_eq!(
        blocks(&[
            ("said", 0, &quote),
            ("-", 0, &[part(3, DIVIDER)]),
            ("let a\r\n", 0, &swift),
            ("\n", 0, &blank),
            ("b\n\n", 0, &empty_hint),
        ]),
        "quote[p said]\ndivider\ncode Some(\"swift\") let a\ncode None b\n"
    );
}

#[test]
fn inline_pictures_refuse_the_whole_paragraph() {
    for image in ["https://example.com/a.png", "data:image/png;base64,aGVsbG8="] {
        let mut draft = draft(&[("a", 0, TEXT)]);
        draft.run("\u{fffc}", Look { image: Some(image), ..Look::default() }, TEXT);
        assert_eq!(shown(&draft.message()), None);
    }
}

#[test]
fn table_cell_limits_keep_every_column_or_refuse_the_article() {
    for (rows, columns, accepted) in [(62, 32, true), (63, 32, false), (200, 10, true), (201, 10, false)] {
        let mut draft = Draft::default();
        let table = Part { columns: &[0; 32][..columns], ..part(1, TABLE) };
        for row in 0..rows {
            let kind = if row == 0 { HEADER_ROW } else { ROW };
            let line = Part { value: row, ..part(2 + row, kind) };
            for column in 0..columns as u32 {
                let id = 1000 + row * columns as u32 + column;
                draft.run("a", Look::default(), &[Part { value: column, ..part(id, CELL) }, line, table]);
            }
        }
        let bytes = draft.message();
        let message = Message::read(&bytes).unwrap();
        let page = article(&message, |_| None);
        assert_eq!(page.is_some(), accepted);
        if let Some(page) = page {
            let [Block::Table(lines)] = page.blocks.as_slice() else { panic!() };
            assert_eq!(lines.len(), rows as usize);
            assert!(lines.iter().all(|line| line.cells.len() == columns));
        }
    }
}

#[test]
fn article_limits_reject_the_entire_input() {
    let counts = |draft: Draft| {
        let bytes = draft.message();
        let message = Message::read(&bytes)?;
        let page = article(&message, |_| None)?;
        Some((page.blocks.len(), page.formulas.len()))
    };
    for depth in [42, 43] {
        let mut parts = TEXT.to_vec();
        for i in 0..depth {
            parts.push(Part { value: 1, ..part(2 * i + 2, ITEM) });
            parts.push(part(2 * i + 3, BULLETS));
        }
        assert_eq!(counts(draft(&[("a", 0, &parts)])).is_some(), depth == 42);
    }
    for n in [100, 101] {
        let mut input = Draft::default();
        for i in 1..=n {
            let name = format!("TGMDMATH{i}TGMD");
            input.run(&name, Look::default(), &[part(i, PARAGRAPH)]);
            input.formula(&name, &format!("x^{i}"), false, Some((2, i, [1.0, 5.0, 20.0, 3.0, 1.0])));
        }
        let mut bytes = input.message();
        let places: Vec<_> = Message::read(&bytes).unwrap().formulas().iter()
            .map(|f| f.picture.unwrap().place).collect();
        for (i, place) in (1..).zip(places) {
            bytes[place..place + 8 * i].fill(i as u8);
        }
        let message = Message::read(&bytes).unwrap();
        assert_eq!(article(&message, |_| None).map(|a| a.formulas.len()), (n == 100).then_some(100));
    }
    for n in [32, 33] {
        let mut runs = vec![("<u>", HTML, TEXT); n];
        runs.push(("a", 0, TEXT));
        assert_eq!(counts(draft(&runs)).is_some(), n == 32);
    }
    for n in [5000, 5001] {
        let mut input = Draft::default();
        for i in 1..=n {
            input.run("a", Look::default(), &[part(i, PARAGRAPH)]);
        }
        assert_eq!(counts(input), (n == 5000).then_some((5000, 0)));
    }
    assert_eq!(counts(Draft::default()), None);
    assert_eq!(counts(draft(&[("a", 0, &[part(1, 99)])])), None);
}
