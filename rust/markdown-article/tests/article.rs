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
}

#[test]
fn an_anchor_keeps_the_letters_of_its_heading() {
    let anchors = |headings: &[&str]| -> Vec<String> {
        let parts: Vec<_> = (1..).take(headings.len()).map(|identity| heading(identity, 1)).collect();
        let runs: Vec<Run> = headings.iter().zip(&parts).map(|(text, parts)| (*text, 0, &parts[..])).collect();
        blocks(&runs).lines().filter_map(|line| line.strip_prefix('#')).map(str::to_owned).collect()
    };
    let headings = ["Настройка", "Ёлка", "Café", "Über uns", "日本語", "हिन्दी", "ΟΔΟΣ"];
    assert_eq!(anchors(&headings), ["настройка", "ёлка", "café", "über-uns", "日本語", "हिन्दी", "οδοσ"]);
    let headings = ["Build & Run", "my_function()", "What's new?", "v1.2 — beta", "pre-release", "C++", "🚀 Start"];
    let expected = ["build--run", "my_function", "whats-new", "v12--beta", "pre-release", "c", "-start"];
    assert_eq!(anchors(&headings), expected);
    assert_eq!(anchors(&["🚀", "..."]), [""; 0]);
    assert_eq!(anchors(&["Step", "Step 1", "Step", "Step"]), ["step", "step-1", "step-2", "step-3"]);
    assert_eq!(anchors(&["Step", "Step", "Step 1"]), ["step", "step-1", "step-1-1"]);
    assert_eq!(anchors(&["\u{E9}", "e\u{301}"]), ["\u{E9}", "e\u{301}-1"]);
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
