use std::fmt::Write;
use std::io::{BufRead, BufReader};
use telegram_message_preview::{Item, Mark, Part::*, coalesced, conceal, preview};

fn units(out: &mut String, text: &[u16]) {
    for (i, u) in text.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        write!(out, "{u}").unwrap();
    }
}

fn answer(seed: u32) -> String {
    let long = "x".repeat(140);
    let words = [
        "", " ", "\t", "\u{200b}", "A", "🙂", "é", "a\u{301}", " ✨ ", "𝑓𝑥", "\r\n", "\u{3000}", "\u{a0}", "文", "☐",
        &long,
    ];
    let numbers =
        [None, Some(""), Some("7"), Some("α"), Some("\u{1f}tg-md-task:checked"), Some("\u{1f}tg-md-task:unchecked")];
    let mut state = seed;
    let mut pick = |n: usize| {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state >> 8) as usize % n
    };
    let [a, b, c] = std::array::from_fn(|_| words[pick(words.len())]);
    let inner = Concat(&[Emoji(-5, b), Text(c)]);
    let parts = [Text(a), Spoiler(&inner), Formula];
    let mixed = Concat(&parts);
    let nested = [Text(c), Text(a)];
    let items: Vec<_> = (0..pick(8))
        .map(|i| Item {
            number: numbers[pick(6)],
            checked: [None, Some(true), Some(false)][pick(3)],
            body: if i % 2 == 1 {
                Blocks(&nested)
            } else if i == 0 {
                Text(a)
            } else {
                Emoji(-5, b)
            },
        })
        .collect();
    let ordered = pick(2) == 1;
    let list = || List { ordered, items: &items };
    let cells = [Emoji(-5, b), Text(c)];
    let table = [Text(a), Blocks(&cells)];
    let quote = [list(), Emoji(-5, b)];
    let content = [First(&table), list()];
    let details = [Text(c), Blocks(&content)];
    let pull = [Text(a), Emoji(-5, b)];
    let blocks: Vec<_> = (0..pick(9))
        .map(|_| match pick(12) {
            0 => Text(a),
            1 => Emoji(-5, b),
            2 => Text(c),
            3 => Concat(&parts),
            4 => list(),
            5 => First(&table),
            6 => First(&quote),
            7 => First(&details),
            8 => First(&pull),
            9 => Spoiler(&mixed),
            10 => Formula,
            _ => Text(""),
        })
        .collect();
    let r = preview(&blocks, pick(2) == 1, pick(2) == 1);
    let s = format!("{a}{b}{c}😀");
    let count = s.encode_utf16().count();
    let mut ranges = vec![];
    let mut marks = vec![];
    for i in 0..pick(12) {
        let start = pick(count + 4);
        let end = start + pick(8);
        let k = pick(4);
        ranges.push(start as i64 - 1..end as i64 - 1);
        marks.push(Mark { range: start..end, style: if k == 3 { 4 + i as u32 } else { k as u32 }, emoji: k == 3 });
    }
    let mut out = format!("{seed}|");
    units(&mut out, &r.text.encode_utf16().collect::<Vec<_>>());
    out.push('|');
    for e in r.emoji {
        write!(out, "{},{},{};", e.range.start, e.range.end, e.file).unwrap();
    }
    out.push('|');
    units(&mut out, &conceal(&s, &ranges));
    out.push('|');
    for m in coalesced(marks) {
        write!(out, "{},{},{};", m.range.start, m.range.end, m.style).unwrap();
    }
    out
}

#[test]
fn same_as_swift() {
    let check = |line: &str| {
        let seed = line.split_once('|').unwrap().0.parse().unwrap();
        assert_eq!(answer(seed), line);
    };
    for line in include_str!("swift.txt").lines() {
        check(line);
    }
    if let Some(path) = std::env::var_os("PREVIEW_CASES") {
        for line in BufReader::new(std::fs::File::open(path).unwrap()).lines() {
            check(&line.unwrap());
        }
    }
}

#[test]
fn a_blank_table_title_falls_back_to_the_cells() {
    let table = [Text("\u{a0}"), Blocks(&[Text("Name"), Emoji(7, "😀")])];
    let result = preview(&[First(&table)], true, true);
    assert_eq!(result.text, "Name 😀");
    assert_eq!(result.emoji[0].range, 5..7);
}

#[test]
fn first_skips_blank_bodies_and_captions() {
    let body = [Text(" "), Text("\u{a0}")];
    for blank in ["\t\r\n", "\u{200b}", "\u{200c}", "\u{200d}", "\u{2060}", "\u{feff}"] {
        let post = [Blocks(&body), Text(blank), Text("Alice")];
        assert_eq!(preview(&[First(&post)], true, false).text, "Alice");
    }
}

#[test]
fn first_keeps_whitespace_in_real_text_and_the_original_emoji_range() {
    let caption = [Text("  A\u{a0} "), Emoji(7, "🧑‍💻"), Text("  ")];
    let choices = [Emoji(1, "\u{200b}"), Concat(&caption), Text("unused")];
    let blocks = [Text("Go"), First(&choices), Text("End")];
    let result = preview(&blocks, false, true);
    assert_eq!(result.text, "Go A\u{a0} 🧑‍💻 End");
    assert_eq!(result.emoji.len(), 1);
    assert_eq!(result.emoji[0].file, 7);
    assert_eq!(result.emoji[0].range, 6..11);
}

#[test]
fn first_discards_the_last_blank_alternative_inside_a_list() {
    let blank = [Text(" "), Emoji(1, "\u{a0}")];
    let items = [
        Item { number: None, checked: None, body: First(&blank) },
        Item { number: None, checked: None, body: Emoji(2, "🚀") },
    ];
    let result = preview(&[List { ordered: true, items: &items }], false, true);
    assert_eq!(result.text, "1. 🚀");
    assert_eq!(result.emoji.len(), 1);
    assert_eq!(result.emoji[0].file, 2);
    assert_eq!(result.emoji[0].range, 3..5);
}

#[test]
fn keep_the_whole_crossing_block_without_counting_separators() {
    let line = "x".repeat(139);
    let r = preview(&[Text(&line), Text("y"), Emoji(9, "🙂"), Text("later")], false, true);
    assert_eq!(r.text, format!("{line} y 🙂"));
    assert_eq!(r.emoji[0].range, 142..144);
}

#[test]
fn empty_items_do_not_leave_numbers_or_separators() {
    let items = [
        Item { number: Some("12"), checked: None, body: Text("") },
        Item { number: None, checked: None, body: Text("first") },
        Item { number: None, checked: Some(false), body: Text("") },
        Item { number: None, checked: Some(true), body: Text("last") },
    ];
    let r = preview(&[List { ordered: true, items: &items }], true, true);
    assert_eq!(r.text, "first, ☑ last");
}

#[test]
fn invisible_paragraphs_do_not_hide_the_next_block() {
    for mark in ["\u{200c}", "\u{200d}", "\u{2060}", "\u{feff}"] {
        let title = "a".repeat(140);
        let page = [Text(&title), Text(mark), Text("Next")];
        assert_eq!(preview(&page, true, false).text, format!("{title} Next"));
        let blocks = [Text("Go"), Text(mark), Emoji(42, "🧑‍💻")];
        let result = preview(&blocks, true, true);
        assert_eq!(result.text, "Go 🧑‍💻");
        assert_eq!(result.emoji[0].range, 3..8);
        assert_eq!(preview(&[Text(mark)], false, false).text, "");
        let word = format!("a{mark}b");
        assert_eq!(preview(&[Text(&word)], false, false).text, word);
    }
}

#[test]
fn trim_the_single_paragraph_by_scalar_value() {
    let text = "\u{200b}\u{3000}\u{10020}🧑‍💻\u{202f}";
    let r = preview(&[Text(text)], true, true);
    assert_eq!(r.text, "\u{10020}🧑‍💻");
    assert!(r.emoji.is_empty());
}

#[test]
fn hidden_emoji_keep_both_units_and_leave_later_ranges_visible() {
    let hidden = Spoiler(&Spoiler(&Emoji(41, "🙂")));
    let parts = [Text("\u{200b}"), Text("字"), hidden, Text("α"), Emoji(42, "🧑‍💻"), Text("\u{3000}")];
    let blocks = [Text("語"), Concat(&parts)];
    let masked = preview(&blocks, true, true);
    assert_eq!(masked.text, "語 字⣄⢗α🧑‍💻");
    assert_eq!(masked.emoji.len(), 1);
    assert_eq!(masked.emoji[0].range, 6..11);
    assert_eq!(masked.emoji[0].file, 42);
    let shown = preview(&blocks, false, true);
    assert_eq!(shown.text, "語 字🙂α🧑‍💻");
    assert_eq!(shown.emoji[0].range, 3..5);
    assert_eq!(shown.emoji[1..], masked.emoji);
}

#[test]
fn empty_list_item_rolls_back_utf8_and_utf16_together() {
    let items = [
        Item { number: Some("α"), checked: None, body: Text("文") },
        Item { number: Some("😀"), checked: None, body: Text("") },
        Item { number: Some("Ⅱ"), checked: None, body: Emoji(7, "🎁") },
    ];
    let r = preview(&[List { ordered: true, items: &items }], true, true);
    assert_eq!(r.text, "α. 文, Ⅱ. 🎁");
    assert_eq!(r.emoji[0].range, 9..11);
}

#[test]
fn ordered_list_preview_keeps_explicit_item_numbers() {
    let explicit = [
        Item { number: Some("3"), checked: None, body: Text("Eggs") },
        Item { number: Some("4"), checked: None, body: Text("Milk") },
    ];
    assert_eq!(preview(&[List { ordered: true, items: &explicit }], false, false).text, "3. Eggs, 4. Milk");
    let implicit = [
        Item { number: None, checked: None, body: Text("Eggs") },
        Item { number: Some(""), checked: None, body: Text("Milk") },
    ];
    assert_eq!(preview(&[List { ordered: true, items: &implicit }], false, false).text, "1. Eggs, 2. Milk");
    let partly = [
        Item { number: Some("2"), checked: None, body: Text("") },
        Item { number: Some("3"), checked: None, body: Text("Eggs") },
        Item { number: None, checked: None, body: Text("Milk") },
    ];
    assert_eq!(preview(&[List { ordered: true, items: &partly }], false, false).text, "3. Eggs, Milk");
    let bullets = [Item { number: Some("3"), checked: None, body: Text("Eggs") }];
    assert_eq!(preview(&[List { ordered: false, items: &bullets }], false, false).text, "• Eggs");
}

#[test]
fn spoilers_are_concealed_on_request() {
    let parts = [Text("Code "), Spoiler(&Text("1234"))];
    let blocks = [Concat(&parts)];
    assert_eq!(preview(&blocks, false, false).text, "Code 1234");
    let concealed = preview(&blocks, true, true).text;
    assert!(concealed.starts_with("Code "));
    assert!(!concealed.contains("1234"));
    assert_eq!(concealed.encode_utf16().count(), 9);
}

#[test]
fn table_cells_and_buttons_have_separators_and_keep_emoji_ranges() {
    let cells = [Text("Name"), Text("Age"), Text("Alice"), Text("30")];
    let table = [Text(""), Blocks(&cells)];
    assert_eq!(preview(&[First(&table)], false, false).text, "Name Age Alice 30");
    let buttons = [Text("Yes"), Text(""), Text("No")];
    assert_eq!(preview(&[Blocks(&buttons)], false, false).text, "Yes No");
    let titled = [Text("Title"), Blocks(&[Text("Cell")])];
    assert_eq!(preview(&[First(&titled)], false, false).text, "Title");
    let emoji_cells = [Text("Name"), Emoji(42, "😀"), Text("Age")];
    let emoji_table = [Text(""), Blocks(&emoji_cells)];
    let result = preview(&[First(&emoji_table)], false, true);
    assert_eq!(result.text, "Name 😀 Age");
    assert_eq!(result.emoji.len(), 1);
    assert_eq!(result.emoji[0].range, 5..7);
    assert_eq!(result.emoji[0].file, 42);
}

#[test]
fn empty_blocks_and_nested_children_skip_empty_separators() {
    assert_eq!(preview(&[Text("First"), Text(""), Text("Last")], false, false).text, "First Last");
    assert_eq!(preview(&[Text("Covered")], false, false).text, "Covered");
    let table = [Text(""), Blocks(&[Text("Name"), Text("Alice")])];
    let children = [Text(""), First(&table), Text("Answer")];
    let quote = [Blocks(&children), Text("")];
    assert_eq!(preview(&[First(&quote)], false, false).text, "Name Alice Answer");
    let items = [Item { number: None, checked: None, body: Blocks(&children) }];
    assert_eq!(preview(&[List { ordered: false, items: &items }], false, false).text, "• Name Alice Answer");
}

#[test]
fn first_fallbacks_cover_embed_and_media_captions() {
    let body = [Text("Body")];
    let with_body = [Blocks(&body), Text("Caption"), Text("Author")];
    assert_eq!(preview(&[First(&with_body)], false, false).text, "Body");
    let with_caption = [Blocks(&[]), Text("Caption"), Text("Author")];
    assert_eq!(preview(&[First(&with_caption)], false, false).text, "Caption");
    let with_author = [Blocks(&[]), Text(""), Text("Author")];
    assert_eq!(preview(&[First(&with_author)], false, false).text, "Author");
    let collage = [Blocks(&[Text("Photo")]), Text("Collection")];
    assert_eq!(preview(&[First(&collage)], false, false).text, "Photo");
    let slideshow = [Blocks(&[]), Text("Slides")];
    assert_eq!(preview(&[First(&slideshow)], false, false).text, "Slides");
    assert_eq!(preview(&[Text(""), Text("")], false, false).text, "");
}

#[test]
fn trimmed_fragments_shift_emoji_ranges_and_handle_lists_and_budget() {
    let first = [Text("  \n\t "), Emoji(7, "🚀"), Text(" Launch \u{00A0} ")];
    let last = [Text("Go "), Emoji(8, "✨")];
    let trimmed = preview(&[Concat(&first), Text("   \n  "), Concat(&last)], false, true);
    assert_eq!(trimmed.text, "🚀 Launch Go ✨");
    assert_eq!(trimmed.emoji.iter().map(|e| e.range.clone()).collect::<Vec<_>>(), [0..2, 13..14]);
    assert_eq!(trimmed.emoji.iter().map(|e| e.file).collect::<Vec<_>>(), [7, 8]);

    let nested = [Text("Nested")];
    let list = [
        Item { number: Some("\u{1f}tg-md-task:checked"), checked: None, body: Text("Done") },
        Item { number: None, checked: None, body: Text("") },
        Item { number: Some("\u{1f}tg-md-task:unchecked"), checked: None, body: Text("Todo") },
        Item { number: None, checked: Some(true), body: Text("Explicit") },
        Item { number: None, checked: None, body: Blocks(&nested) },
    ];
    assert_eq!(
        preview(&[List { ordered: true, items: &list }], false, false).text,
        "☑ Done, ☐ Todo, ☑ Explicit, 4. Nested"
    );

    let pull = [Text(""), Text("Caption")];
    assert_eq!(preview(&[Formula, First(&pull)], false, false).text, "𝑓𝑥 Caption");

    let long_a = "a".repeat(145);
    assert_eq!(preview(&[Text(&long_a), Text("should-not-appear")], false, false).text, long_a);
}
