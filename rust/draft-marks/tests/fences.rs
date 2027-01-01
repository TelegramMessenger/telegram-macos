#![forbid(unsafe_code)]

use telegram_draft_marks::{
    Kind::{Bold, Code, Pre},
    scan,
};

#[test]
fn fence_ranges_match_swift() {
    for (input, expected) in [
        ("```x```", vec![(Pre, 0..7, 3..4)]),
        ("```ab````", vec![(Pre, 0..9, 3..6)]),
        ("```abc`````", vec![(Pre, 0..11, 3..8)]),
        ("```abcd```", vec![(Pre, 0..10, 3..7)]),
        ("```a`b``c```", vec![(Pre, 0..12, 3..9)]),
        ("```x``", vec![(Code, 0..6, 1..5)]),
        ("🙂```a\n😀b`````z", vec![(Pre, 2..15, 5..12)]),
        ("```x```\n````a```b````", vec![(Pre, 0..7, 3..4), (Pre, 8..21, 12..17)]),
        ("````a```b````\n```c```", vec![(Pre, 0..13, 4..9), (Pre, 14..21, 17..18)]),
        ("```one```\n```two```", vec![(Pre, 0..9, 3..6), (Pre, 10..19, 13..16)]),
        ("**a ``` b** ```c```", vec![(Bold, 0..11, 2..9), (Pre, 12..19, 15..16)]),
        ("```", vec![(Code, 0..3, 1..2)]),
        ("```\n```", vec![(Pre, 0..7, 3..4)]),
        ("```a```\n````x```\n", vec![(Pre, 0..7, 3..4), (Pre, 8..16, 11..13)]),
    ] {
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, expected, "{input:?}");
    }
}

#[test]
fn inline_code_inside_brackets() {
    for (input, body) in [
        ("🙂 Run (`curl --help`) for options.", 9..20),
        ("Run (`git --version` )", 6..19),
        ("Run ( `git --version`)", 7..20),
        ("Run [`git --version`]", 6..19),
        ("Run {`git --version`}", 6..19),
        ("输入「`ls`」命令", 4..6),
        ("输入（`ls`）命令", 4..6),
        ("输入【`ls`】命令", 4..6),
    ] {
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, [(Code, body.start - 1..body.end + 1, body)], "{input:?}");
    }
}

#[test]
fn bracket_delimiters_only_apply_to_inline_code() {
    for input in
        ["call(syntax`literal`)", "Run (**this**)", "Run [__this__]", "Run (||this||)", "输入「**ls**」", "）`ls`（"]
    {
        let text: Vec<_> = input.encode_utf16().collect();
        assert!(scan(&text).next().is_none(), "{input:?}");
    }
}

#[test]
fn inline_code_inside_quotes() {
    for (prefix, suffix) in [
        ("Type \"", "\" in the terminal."),
        ("Try “", "” for details."),
        ("Run '", "' again."),
        ("Check ‘", "’ now."),
        ("Введите «", "»."),
        ("Tippe „", "“ ein."),
        ("Tippe ‚", "‘ ein."),
        ("Tapez ‹", "› ici."),
        ("🧑🏽‍💻 Type \"", " again."),
        ("Type ", "\" in the terminal."),
    ] {
        let command = "git --version";
        let input = format!("{prefix}`{command}`{suffix}");
        let units: Vec<_> = input.encode_utf16().collect();
        let start = prefix.encode_utf16().count();
        let end = start + command.len() + 2;
        let actual: Vec<_> = scan(&units).map(|m| (m.kind, m.full, m.body)).collect();

        assert_eq!(actual, [(Code, start..end, start + 1..end - 1)], "{input:?}");
    }
}

#[test]
fn punctuation_after_inline_code() {
    for suffix in ["。", "，然后", "？", "！", "：查看文件", "；然后", "、然后", "؟", "،", "؛", "…", ".", ", then"]
    {
        let input = format!("`ls`{suffix}");
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, [(Code, 0..4, 1..3)], "{input:?}");
    }
    for input in ["**ls**。", "…`ls`", "`ls`然后", "name`ls`؟"] {
        let text: Vec<_> = input.encode_utf16().collect();
        assert!(scan(&text).next().is_none(), "{input:?}");
    }
}

#[test]
fn inline_code_after_east_asian_punctuation() {
    for mark in ["、", "。", "，", "！", "？", "：", "；"] {
        let input = format!("`ls`{mark}`pwd`");
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, [(Code, 0..4, 1..3), (Code, 5..10, 6..9)], "{input:?}");
    }
    for input in ["运行：**ls**", "运行`ls`", "name:`ls`"] {
        let text: Vec<_> = input.encode_utf16().collect();
        assert!(scan(&text).next().is_none(), "{input:?}");
    }
}

#[test]
fn quoted_style_markers_and_word_adjacent_backticks_stay_plain() {
    for input in [
        "Say \"**important**\".",
        "Say “__important__”.",
        "Say «||important||».",
        "Say ‘~~important~~’.",
        "Tippe „**wichtig**“ ein.",
        "Tapez ‹`ls`ici›.",
        "Type name`literal`\".",
        "Type \"`literal`name.",
    ] {
        let units: Vec<_> = input.encode_utf16().collect();
        assert!(scan(&units).next().is_none(), "{input:?}");
    }
}

#[test]
fn inline_code_inside_double_corner_brackets() {
    let text: Vec<_> = "『`ls`』".encode_utf16().collect();
    let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
    assert_eq!(actual, [(Code, 1..5, 2..4)]);
}

#[test]
fn inline_code_before_danda_and_urdu_full_stop() {
    for mark in ["।", "॥", "۔"] {
        let input = format!("`ls`{mark}");
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full, m.body)).collect();
        assert_eq!(actual, [(Code, 0..4, 1..3)], "{input:?}");
    }
}

#[test]
fn inline_code_beside_zero_width_word_breaks() {
    for (input, full) in [("`ls`\u{200b}แล้ว", 0..4), ("ใช้\u{200b}`ls`", 4..8)] {
        let text: Vec<_> = input.encode_utf16().collect();
        let actual: Vec<_> = scan(&text).map(|m| (m.kind, m.full)).collect();
        assert_eq!(actual, [(Code, full)], "{input:?}");
    }
}

#[test]
fn typing_inside_a_wider_fence_is_in_code() {
    for text in ["````md\n```\ncurl --", "````md\n```\n- demo"] {
        assert!(telegram_draft_marks::ends_in_code(text.encode_utf16().collect()), "{text}");
    }
    assert!(!telegram_draft_marks::ends_in_code("````\nx\n````\nafter".encode_utf16().collect()));
}

#[test]
fn inline_code_between_direction_controls() {
    for (left, right) in [("\u{200e}", "\u{200e}"), ("\u{200f}", "\u{200f}"), ("\u{2066}", "\u{2069}")] {
        let text: Vec<u16> = format!("اكتب {left}`ls`{right} الآن").encode_utf16().collect();
        let found: Vec<_> =
            telegram_draft_marks::scan(&text).map(|m| String::from_utf16_lossy(&text[m.body])).collect();
        assert_eq!(found, ["ls"], "{left:?}");
    }
    let joined: Vec<u16> = "a\u{200e}`ls` `ls`\u{200e}b".encode_utf16().collect();
    assert!(telegram_draft_marks::scan(&joined).next().is_none());
}

#[test]
fn typing_inside_any_unfinished_wide_fence_is_in_code() {
    let inside = |text: &str| telegram_draft_marks::ends_in_code(text.encode_utf16().collect());
    for text in [
        "````c++\n```\ncurl --",
        "Example: ````md\n```\ncurl --",
        "`````md\n````sh\ncurl --",
        "`````md\n````\ncurl --",
        "````md\n```\ncurl --`",
        "````x\n````\n`````\n````\ncurl --",
    ] {
        assert!(inside(text), "{text:?}");
    }
    for text in ["`````md\n````\n`````\ncurl --", "Example: ````md\n```\n````\ncurl --", "curl --"] {
        assert!(!inside(text), "{text:?}");
    }
}

#[test]
fn inline_code_between_any_unicode_brackets() {
    for pair in ["()", "[]", "{}", "［］", "｛｝", "〈〉", "《》", "〔〕", "〖〗", "⟨⟩", "⌈⌉", "｢｣", "⦅⦆", "﹙﹚"]
    {
        let mut sides = pair.chars();
        let (open, close) = (sides.next().unwrap(), sides.next().unwrap());
        let text: Vec<u16> = format!("{open}`ls`{close}").encode_utf16().collect();
        let found: Vec<_> =
            telegram_draft_marks::scan(&text).map(|m| String::from_utf16_lossy(&text[m.body])).collect();
        assert_eq!(found, ["ls"], "{pair}");
        for wrong in [
            format!("{close}`ls`{open}"),
            format!("{open}`ls`{open}"),
            format!("a`ls`{close}"),
            format!("{open}`ls`b"),
            format!("{open}`ls"),
        ] {
            let text: Vec<u16> = wrong.encode_utf16().collect();
            assert!(telegram_draft_marks::scan(&text).next().is_none(), "{wrong}");
        }
    }
}

#[test]
fn inline_code_between_invisible_marks() {
    for mark in ["\u{61c}", "\u{2060}", "\u{ad}", "\u{feff}", "\u{200c}", "\u{200d}", "\u{202b}", "\u{2063}"] {
        let text: Vec<u16> = format!("اكتب {mark}`ls`{mark} الآن {mark}`id`{mark}").encode_utf16().collect();
        let found: Vec<_> =
            telegram_draft_marks::scan(&text).map(|m| String::from_utf16_lossy(&text[m.body])).collect();
        assert_eq!(found, ["ls", "id"], "{mark:?}");
        for plain in
            [format!("a{mark}`ls`"), format!("`ls`{mark}b"), format!("$5{mark}`ls`"), format!("{mark}`ls{mark}")]
        {
            let text: Vec<u16> = plain.encode_utf16().collect();
            assert!(telegram_draft_marks::scan(&text).next().is_none(), "{plain:?}");
        }
    }
}

#[test]
fn inline_code_after_inverted_spanish_marks() {
    for input in ["¿`ls`?", "¡`ls`!"] {
        let text: Vec<u16> = input.encode_utf16().collect();
        let found: Vec<_> =
            telegram_draft_marks::scan(&text).map(|m| String::from_utf16_lossy(&text[m.body])).collect();
        assert_eq!(found, ["ls"], "{input}");
    }
    for input in ["`ls`¿", "`ls`¡", "¿a`ls`", "¿`ls"] {
        let text: Vec<u16> = input.encode_utf16().collect();
        assert!(telegram_draft_marks::scan(&text).next().is_none(), "{input}");
    }
}

#[test]
fn inline_code_before_more_sentence_closers_and_inside_more_brackets() {
    for input in [
        "Run `ls`‼",
        "Run `ls`⁇",
        "Run `ls`⁈",
        "Run `ls`⁉",
        "Run `ls`‥",
        "输入 `ls`．",
        "入力 `ls`｡",
        "入力 `ls`､",
        "Այս `ls`։",
        "ខ្ញុំ `ls`។",
        "ལ `ls`།",
        "ይህ `ls`።",
        "هذا (`ls`﴿",
        "Run (`ls`)",
        "输入﹁`ls`﹂",
        "输入︵`ls`︶",
        "输入︻`ls`︼",
        "输入〝`ls`〞",
        "输入﹇`ls`﹈",
        "﴾`ls`﴿",
    ] {
        let text: Vec<_> = input.encode_utf16().collect();
        let kinds: Vec<_> = scan(&text).map(|m| m.kind).collect();
        assert_eq!(kinds, [Code], "{input:?}");
    }
}
