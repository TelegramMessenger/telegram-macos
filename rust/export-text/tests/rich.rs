#![forbid(unsafe_code)]

use telegram_export_text::{rich_bodies, single_rich_body};

fn decode(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn swift_rich_messages() {
    for (i, line) in include_str!("rich.txt").lines().enumerate() {
        let mut fields = line.split_whitespace().map(decode);
        let input = fields.next().unwrap();
        let page = rich_bodies(&input).unwrap();
        let ranges = page.messages[0].as_ref().unwrap();
        assert_eq!(&page.bytes[ranges.html.clone()], fields.next().unwrap(), "HTML line {}", i + 1);
        assert_eq!(&page.bytes[ranges.text.clone()], fields.next().unwrap(), "text line {}", i + 1);
        let (html, text) = single_rich_body(&input[4..]).unwrap();
        assert_eq!(html.as_bytes(), &page.bytes[ranges.html.clone()], "single HTML line {}", i + 1);
        assert_eq!(text.as_bytes(), &page.bytes[ranges.text.clone()], "single text line {}", i + 1);
        for caption in &page.captions[ranges.media.clone()] {
            let text = fields.next().unwrap();
            let credit = fields.next().unwrap();
            if text.is_empty() && credit.is_empty() {
                assert!(caption.is_none());
            } else {
                let c = caption.as_ref().unwrap();
                assert_eq!(&page.bytes[c.text.clone()], text);
                assert_eq!(&page.bytes[c.credit.clone()], credit);
            }
        }
        assert!(fields.next().is_none());
    }
}

fn record(data: &[u8]) -> Vec<u8> {
    let mut bytes = (data.len() as u32).to_le_bytes().to_vec();
    bytes.extend_from_slice(data);
    bytes
}

#[test]
fn a_named_link_in_a_rich_message_opens_the_website() {
    let mut body = vec![1, 1, 0, 0, 0, b'P', b'l', b't'];
    body.extend(record(b"Project notes"));
    body.extend(record(b"telegram.org/blog#news"));
    let (html, text) = single_rich_body(&body).unwrap();
    assert_eq!(html, "<p><a href=\"https://telegram.org/blog#news\">Project notes</a></p>\n");
    assert_eq!(text, "Project notes");
}

#[test]
fn whitespace_inside_a_cell_does_not_create_columns_or_rows() {
    for name in ["Ada", "Zoë", "李", "نور", "🚀"] {
        for separator in ["\t", "\r\n", "\r", "\n"] {
            let cell = format!("{name}{separator}Smith");
            let body = table(&[
                &[("Name", 1, 1), ("Date", 1, 1)],
                &[(&cell, 1, 1), ("2026-12-31", 1, 1)],
            ]);
            let (html, text) = single_rich_body(&body).unwrap();
            assert_eq!(text, format!("Name\tDate\n{name} Smith\t2026-12-31"));
            assert_eq!(html.matches("<td>").count(), 4);
        }
    }
}

#[test]
fn adjacent_spans_expire_independently_and_only_declared_cells_get_tabs() {
    let body = table(&[
        &[("A", 1, 1), ("B", 2, 3), ("C", 1, 2), ("D", 1, 1)],
        &[("E", 1, 1), ("F", 3, 1)],
        &[("G", 1, 1), ("", 1, 1)],
        &[("H", 0, 0), ("I", 4, 1)],
    ]);
    let (html, text) = single_rich_body(&body).unwrap();
    assert_eq!(text, "A\tB\t\tC\tD\nE\t\t\t\tF\nG\t\t\t\nH\tI");
    assert!(html.contains("<td colspan=\"2\" rowspan=\"3\">B</td>"));
    assert!(html.contains("<td>H</td>\n<td colspan=\"4\">I</td>"));
}

#[test]
fn large_spans_use_bounded_space_and_keep_the_html_attributes() {
    let body = table(&[&[("A", i32::MAX, i32::MAX)], &[("B", 1, 1)]]);
    let (html, text) = single_rich_body(&body).unwrap();
    assert_eq!(text, format!("A\n{}B", "\t".repeat(1000)));
    assert!(html.contains("<td colspan=\"2147483647\" rowspan=\"2147483647\">A</td>"));
    let page = rich_bodies(&record(&body)).unwrap();
    let ranges = page.messages[0].as_ref().unwrap();
    assert_eq!(&page.bytes[ranges.html.clone()], html.as_bytes());
    assert_eq!(&page.bytes[ranges.text.clone()], text.as_bytes());
}

#[test]
fn merged_columns_cannot_grow_past_the_message_budget() {
    let merged = [("A", 1000, 300); 256];
    let mut rows = vec![merged.as_slice()];
    rows.extend(std::iter::repeat_n([("B", 1, 1)].as_slice(), 32));
    let body = table(&rows);
    assert!(single_rich_body(&body).is_some());
    assert!(rich_bodies(&record(&body)).unwrap().messages[0].is_none());
    rows.extend(std::iter::repeat_n([("B", 1, 1)].as_slice(), 230));
    assert!(single_rich_body(&table(&rows)).is_none());
}

#[test]
fn merged_cells_keep_the_next_value_in_its_column() {
    let body = table(&[
        &[("Day", 1, 1), ("Name", 1, 1), ("Score", 1, 1)],
        &[("Monday", 1, 2), ("Alice", 1, 1), ("10", 1, 1)],
        &[("Bob", 1, 1), ("20", 1, 1)],
        &[("Total", 2, 1), ("30", 1, 1)],
    ]);
    let (html, text) = single_rich_body(&body).unwrap();
    let page = rich_bodies(&record(&body)).unwrap();
    let ranges = page.messages[0].as_ref().unwrap();
    assert_eq!(&page.bytes[ranges.html.clone()], html.as_bytes());
    let expected = b"Day\tName\tScore\nMonday\tAlice\t10\n\tBob\t20\nTotal\t\t30";
    assert_eq!([text.as_bytes(), &page.bytes[ranges.text.clone()]], [expected.as_slice(); 2]);
}

fn table(rows: &[&[(&str, i32, i32)]]) -> Vec<u8> {
    let mut body = vec![1, 1, 0, 0, 0, b'T', b'0'];
    body.extend((rows.len() as u32).to_le_bytes());
    for row in rows {
        body.extend((row.len() as u32).to_le_bytes());
        for &(text, width, height) in *row {
            body.push(0);
            body.extend(width.to_le_bytes());
            body.extend(height.to_le_bytes());
            body.push(b't');
            body.extend(record(text.as_bytes()));
        }
    }
    body
}

#[test]
fn every_cut_and_a_bad_middle_message() {
    let mut body = vec![1, 1, 0, 0, 0, b'M'];
    body.extend(record(b"file"));
    body.extend([b't', 1, 0, 0, 0, b'a', b'0']);
    let mut page = record(&body);
    for end in 0..body.len() {
        page.extend(record(&body[..end]));
    }
    page.extend(record(&body));
    let result = rich_bodies(&page).unwrap();
    assert_eq!(result.messages.len(), body.len() + 2);
    assert!(result.messages[1..=body.len()].iter().all(Option::is_none));
    assert_eq!(result.messages[0].as_ref().unwrap().media, 0..1);
    let last = result.messages.last().unwrap().as_ref().unwrap();
    assert_eq!(last.media, 1..2);
    assert_eq!(&result.bytes[last.text.clone()], b"a");
    assert_eq!(result.captions.len(), 2);
    assert!(rich_bodies(&page[..page.len() - 1]).is_none());
}

#[test]
fn limits_and_unknown_tags() {
    let mut body = vec![1, 1, 0, 0, 0, b'P'];
    body.extend([b'b'; 33]);
    body.push(b'0');
    let mut page = record(&body);
    body.remove(6);
    page.extend(record(&body));
    page.extend(record(&[1, 1, 0, 0, 0, b'?']));
    let mut large = vec![1];
    large.extend(32769u32.to_le_bytes());
    large.extend([b'-'; 32769]);
    page.extend(record(&large));
    let result = rich_bodies(&page).unwrap();
    assert!(result.messages[0].is_none());
    assert!(result.messages[1].is_some());
    assert!(result.messages[2].is_none());
    assert!(result.messages[3].is_none());
}

#[test]
fn nested_lists_keep_media_order_and_original_numbers() {
    let mut body = vec![1, 1, 0, 0, 0, b'L', 1, 3, 0, 0, 0, 0, 2];
    body.extend(record(b"007"));
    body.extend([2, 2, 0, 0, 0]);
    for label in [b"one", b"two"] {
        body.extend([b'M', 0, 0, 0, 0, b't']);
        body.extend(record(label));
        body.push(b'0');
    }
    body.extend([1, 0, 0, 0, 0, 0, b't']);
    body.extend(record(b"three"));
    let page = rich_bodies(&record(&body)).unwrap();
    let ranges = page.messages[0].as_ref().unwrap();
    assert_eq!(&page.bytes[ranges.text.clone()], "007. ☑ one\n  two\n3. three".as_bytes());
    assert!(page.bytes[ranges.html.clone()].starts_with(b"<ol>\n<li value=\"7\">&#9745; "));
    assert_eq!(ranges.media, 0..2);
    for (caption, value) in page.captions.iter().zip([b"one", b"two"]) {
        assert_eq!(&page.bytes[caption.as_ref().unwrap().text.clone()], value);
    }
}

fn concat(parts: &[Vec<u8>]) -> Vec<u8> {
    let mut body = vec![b'+'];
    body.extend((parts.len() as u32).to_le_bytes());
    for part in parts {
        body.extend(part);
    }
    body
}

fn plain(text: &str) -> Vec<u8> {
    let mut body = vec![b't'];
    body.extend(record(text.as_bytes()));
    body
}

fn wrapped(tag: u8, inner: Vec<u8>) -> Vec<u8> {
    let mut body = vec![tag];
    body.extend(inner);
    body
}

fn paragraph(inline: Vec<u8>) -> Vec<u8> {
    let mut body = vec![1, 1, 0, 0, 0, b'P'];
    body.extend(inline);
    body
}

#[test]
fn raised_and_lowered_digits_stay_raised_and_lowered_in_rich_text() {
    let cases = [
        (concat(&[plain("10"), wrapped(b'p', plain("6"))]), "<p>10<sup>6</sup></p>\n", "10⁶"),
        (
            concat(&[plain("H"), wrapped(b'd', plain("2")), plain("O")]),
            "<p>H<sub>2</sub>O</p>\n",
            "H₂O",
        ),
        (wrapped(b'p', plain("(n+1)")), "<p><sup>(n+1)</sup></p>\n", "⁽ⁿ⁺¹⁾"),
        (wrapped(b'd', plain("x1")), "<p><sub>x1</sub></p>\n", "x1"),
        (wrapped(b'p', plain("TM")), "<p><sup>TM</sup></p>\n", "TM"),
        (wrapped(b'p', wrapped(b'd', plain("2"))), "<p><sup><sub>2</sub></sup></p>\n", "₂"),
    ];
    for (inline, expected_html, expected_text) in cases {
        let body = paragraph(inline);
        let (html, text) = single_rich_body(&body).unwrap();
        assert_eq!(html, expected_html);
        assert_eq!(text, expected_text);
        let page = rich_bodies(&record(&body)).unwrap();
        let ranges = page.messages[0].as_ref().unwrap();
        assert_eq!(&page.bytes[ranges.html.clone()], expected_html.as_bytes());
        assert_eq!(&page.bytes[ranges.text.clone()], expected_text.as_bytes());
    }
}

#[test]
fn ordered_lists_keep_their_own_numbers() {
    let list = |is_ordered: bool, items: &[Vec<u8>]| {
        let mut body = vec![1, 1, 0, 0, 0, b'L', u8::from(is_ordered)];
        body.extend((items.len() as u32).to_le_bytes());
        body.extend(items.concat());
        single_rich_body(&body).unwrap().0
    };
    let item = |kind: u8, number: &str, mark: u8, content: Vec<u8>| {
        [vec![kind], record(number.as_bytes()), vec![mark], content].concat()
    };
    let blocks = item(2, "6", 0, paragraph(plain("B"))[1..].to_vec());
    assert_eq!(
        list(true, &[item(1, "5", 0, plain("A")), blocks]),
        "<ol>\n<li value=\"5\">A</li>\n<li value=\"6\"><p>B</p>\n</li>\n</ol>\n"
    );
    assert_eq!(
        list(true, &[item(1, "", 0, plain("A")), item(1, "b", 2, plain("B"))]),
        "<ol>\n<li>A</li>\n<li style=\"list-style-type: 'b. '\">&#9745; B</li>\n</ol>\n"
    );
    assert_eq!(list(false, &[item(1, "5", 0, plain("A"))]), "<ul>\n<li>A</li>\n</ul>\n");
}

#[test]
fn auto_detected_links_without_a_scheme_get_one() {
    for (text, target) in [
        ("example.com/x", "http://example.com/x"),
        ("example.com:8080/x", "http://example.com:8080/x"),
        ("https://t.me/a", "https://t.me/a"),
        ("MAILTO:ada@example.com", "MAILTO:ada@example.com"),
        ("Tel:+15550100", "Tel:+15550100"),
    ] {
        let (html, _) = single_rich_body(&paragraph(wrapped(b'L', plain(text)))).unwrap();
        assert_eq!(html, format!("<p><a href=\"{target}\">{text}</a></p>\n"));
    }
}

fn page_body(blocks: &[Vec<u8>]) -> Vec<u8> {
    let mut body = vec![1];
    body.extend((blocks.len() as u32).to_le_bytes());
    for block in blocks {
        body.extend(block);
    }
    body
}

fn heading(level: i32, inline: Vec<u8>) -> Vec<u8> {
    let mut body = vec![b'H'];
    body.extend(level.to_le_bytes());
    body.extend(inline);
    body
}

fn note(inline: Vec<u8>) -> Vec<u8> {
    let mut body = vec![b'N'];
    body.extend(inline);
    body
}

fn preformatted(text: &str) -> Vec<u8> {
    let mut body = vec![b'F'];
    body.extend(record(text.as_bytes()));
    body
}

fn link_inline(inner: Vec<u8>, url: &str) -> Vec<u8> {
    let mut body = vec![b'l'];
    body.extend(inner);
    body.extend(record(url.as_bytes()));
    body
}

fn block_quote(blocks: &[Vec<u8>], caption: Vec<u8>) -> Vec<u8> {
    let mut body = vec![b'Q'];
    body.extend((blocks.len() as u32).to_le_bytes());
    for block in blocks {
        body.extend(block);
    }
    body.extend(caption);
    body
}

fn pull_quote(text: Vec<u8>, caption: Vec<u8>) -> Vec<u8> {
    let mut body = vec![b'R'];
    body.extend(text);
    body.extend(caption);
    body
}

fn list_block(is_ordered: bool, items: &[Vec<u8>]) -> Vec<u8> {
    let mut body = vec![b'L', u8::from(is_ordered)];
    body.extend((items.len() as u32).to_le_bytes());
    for item in items {
        body.extend(item);
    }
    body
}

fn list_text_item(text: Vec<u8>, number: &str, checked: Option<bool>) -> Vec<u8> {
    let mut body = vec![1];
    body.extend(record(number.as_bytes()));
    body.push(match checked {
        None => 0,
        Some(false) => 1,
        Some(true) => 2,
    });
    body.extend(text);
    body
}

fn list_blocks_item(blocks: &[Vec<u8>], number: &str, checked: Option<bool>) -> Vec<u8> {
    let mut body = vec![2];
    body.extend(record(number.as_bytes()));
    body.push(match checked {
        None => 0,
        Some(false) => 1,
        Some(true) => 2,
    });
    body.extend((blocks.len() as u32).to_le_bytes());
    for block in blocks {
        body.extend(block);
    }
    body
}

fn table_block(title: Vec<u8>, rows: &[&[Option<&str>]]) -> Vec<u8> {
    let mut body = vec![b'T'];
    body.extend(title);
    body.extend((rows.len() as u32).to_le_bytes());
    for row in rows {
        body.extend((row.len() as u32).to_le_bytes());
        for cell in *row {
            body.push(0);
            body.extend(1i32.to_le_bytes());
            body.extend(1i32.to_le_bytes());
            match cell {
                Some(text) => body.extend(plain(text)),
                None => body.push(b'0'),
            }
        }
    }
    body
}

fn details_block(title: Vec<u8>, blocks: &[Vec<u8>], expanded: bool) -> Vec<u8> {
    let mut body = vec![b'D', u8::from(expanded)];
    body.extend(title);
    body.extend((blocks.len() as u32).to_le_bytes());
    for block in blocks {
        body.extend(block);
    }
    body
}

#[test]
fn instant_page_blocks_and_rich_text_html() {
    let blocks = [
        heading(1, plain("T & <1>")),
        heading(3, wrapped(b'b', plain("Sub"))),
        heading(3, wrapped(b'i', plain("Sub2"))),
        heading(9, plain("H")),
        note(plain("Think")),
        note(plain("Foot")),
        note(plain("Author")),
        note(vec![b'0']),
        preformatted("a < b"),
        preformatted("x > y"),
        vec![b'-'],
        paragraph(concat(&[
            link_inline(plain("ok"), "https://t.me/\"x"),
            link_inline(plain("bad"), "javascript:x"),
            plain("A"),
            plain("B"),
            plain("#h"),
            plain("M"),
            plain("D"),
            wrapped(b'L', plain("t.me")),
        ]))[5..].to_vec(),
    ];
    let (html, _) = single_rich_body(&page_body(&blocks)).unwrap();
    for part in [
        "<h1>T &amp; &lt;1&gt;</h1>\n",
        "<h3><strong>Sub</strong></h3>\n<h3><em>Sub2</em></h3>\n",
        "<h6>H</h6>\n",
        "<p class=\"details\">Think</p>\n<p class=\"details\">Foot</p>\n<p class=\"details\">Author</p>\n",
        "<pre>a &lt; b</pre>\n<pre>x &gt; y</pre>\n<hr>\n",
        "<a href=\"https://t.me/&quot;x\">ok</a>badAB#hMD<a href=\"http://t.me\">t.me</a>",
    ] {
        assert!(html.contains(part), "missing {part:?} in {html:?}");
    }
}

#[test]
fn instant_page_text_keeps_every_text_block() {
    let p = |inline: Vec<u8>| {
        let mut out = vec![b'P'];
        out.extend(inline);
        out
    };
    let text_of = |blocks: &[Vec<u8>]| single_rich_body(&page_body(blocks)).unwrap().1;

    assert_eq!(
        text_of(&[
            p(concat(&[plain("One "), wrapped(b'b', plain("two"))])),
            p(vec![b'0']),
            vec![b'-'],
            preformatted("a\n  b"),
            block_quote(&[p(plain("Q1")), p(plain("Q2"))], vec![b'0']),
        ]),
        "One two\na\n  b\nQ1\nQ2"
    );
    assert_eq!(
        text_of(&[
            heading(1, plain("Title")),
            heading(3, plain("Subtitle")),
            heading(2, plain("Header")),
            heading(3, plain("Subheader")),
            heading(4, plain("Kicker")),
            heading(2, plain("Heading")),
            note(plain("Thinking")),
            note(plain("Footer")),
            note(plain("Author")),
            preformatted("x^2"),
        ]),
        "Title\nSubtitle\nHeader\nSubheader\nKicker\nHeading\nThinking\nFooter\nAuthor\nx^2"
    );
    assert_eq!(
        text_of(&[list_block(
            false,
            &[
                list_text_item(plain("Milk"), "", Some(true)),
                list_text_item(plain("Eggs"), "", Some(false)),
                vec![0],
                list_blocks_item(
                    &[
                        p(plain("Plan")),
                        list_block(
                            true,
                            &[
                                list_text_item(plain("A"), "", None),
                                list_text_item(plain("B"), "7", None),
                            ],
                        ),
                    ],
                    "",
                    None,
                ),
            ],
        )]),
        "- ☑ Milk\n- ☐ Eggs\n- Plan\n  1. A\n  7. B"
    );
    assert_eq!(
        text_of(&[
            block_quote(&[p(plain("Quote"))], plain("Source")),
            pull_quote(plain("Pull"), plain("Editor")),
            table_block(
                plain("Prices"),
                &[
                    &[Some("Item"), Some("Cost\nEUR")],
                    &[None, Some("5")],
                ],
            ),
            details_block(plain("More"), &[p(plain("Hidden"))], false),
        ]),
        "Quote\nSource\nPull\nEditor\nPrices\nItem\tCost EUR\n\t5\nMore\nHidden"
    );
}

#[test]
fn list_markers_are_the_ones_of_the_message() {
    let html =
        |is_ordered, items: &[Vec<u8>]| single_rich_body(&page_body(&[list_block(is_ordered, items)])).unwrap().0;
    let lettered = [list_text_item(plain("A"), "a", None), list_text_item(plain("B"), "iv", None)];
    assert_eq!(
        html(true, &lettered),
        "<ol>\n<li style=\"list-style-type: 'a. '\">A</li>\n<li style=\"list-style-type: 'iv. '\">B</li>\n</ol>\n"
    );
    let tasks = [list_text_item(plain("Milk"), "", Some(true)), list_text_item(plain("Tea"), "", None)];
    assert_eq!(
        html(false, &tasks),
        "<ul>\n<li style=\"list-style-type: none\">&#9745; Milk</li>\n<li>Tea</li>\n</ul>\n"
    );
    let odd = [list_text_item(plain("C"), "'\";}", None)];
    assert_eq!(html(true, &odd), "<ol>\n<li>C</li>\n</ol>\n");
}
