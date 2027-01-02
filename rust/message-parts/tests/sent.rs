use std::ops::Range;
use telegram_message_parts::{Kind, Mark, split_range};

type Span<'a> = (Kind, Range<usize>, &'a str);

const URL: &str = "https://example.org";

fn units(text: &str) -> usize {
    text.encode_utf16().count()
}

fn sent_range(
    draft: &str,
    range: Range<usize>,
    spans: &[Span],
) -> (String, Vec<(Kind, Range<usize>, String)>) {
    let marks: Vec<_> = spans
        .iter()
        .enumerate()
        .map(|(payload, (kind, range, _))| Mark {
            kind: *kind,
            start: range.start as isize,
            end: range.end as isize,
            payload,
        })
        .collect();
    let values: Vec<_> = spans.iter().map(|span| span.2).collect();
    let sent = split_range(draft, range, &marks, &values).unwrap();
    assert_eq!(sent.parts.len(), 1);
    let text = String::from_utf16(&sent.text[sent.parts[0].text.clone()]).unwrap();
    let mut found: Vec<_> = sent.marks[sent.parts[0].marks.clone()]
        .iter()
        .map(|mark| {
            let value = match mark.kind {
                Kind::Pre => sent.languages[mark.payload].to_string(),
                Kind::Url | Kind::Quote => values[mark.payload].to_string(),
                _ => String::new(),
            };
            (mark.kind, mark.start as usize..mark.end as usize, value)
        })
        .collect();
    found.sort_by_key(|(kind, range, _)| (*kind, range.start));
    (text, found)
}

fn sent(draft: &str, spans: &[Span]) -> (String, Vec<(Kind, Range<usize>, String)>) {
    sent_range(draft, 0..units(draft), spans)
}

#[track_caller]
fn assert_sent(draft: &str, spans: &[Span], text: &str, expected: &[Span]) {
    let (found_text, found) = sent(draft, spans);
    assert_eq!(found_text, text);
    let found: Vec<_> = found
        .iter()
        .map(|(kind, range, value)| (*kind, range.clone(), value.as_str()))
        .collect();
    let mut expected = expected.to_vec();
    expected.sort_by_key(|(kind, range, _)| (*kind, range.start));
    assert_eq!(found, expected);
    assert!(found.iter().all(|(_, range, _)| range.end <= units(text)));
}

#[test]
fn a_typed_fence_on_its_own_line_sends_just_the_code() {
    assert_sent(
        "text\n```\nlet a = 1\nlet b = 2\n```",
        &[],
        "text\nlet a = 1\nlet b = 2",
        &[(Kind::Pre, 5..24, "")],
    );
}

#[test]
fn an_unclosed_inline_marker_stops_at_the_newline_before_the_next_pair() {
    assert_sent(
        "**first\n**second** and **third**",
        &[],
        "**first\nsecond and third",
        &[(Kind::Bold, 8..14, ""), (Kind::Bold, 19..24, "")],
    );
}

#[test]
fn a_typed_first_line_is_a_language_only_when_it_looks_like_one() {
    assert_sent(
        "```swift\nlet a = 1```",
        &[],
        "let a = 1",
        &[(Kind::Pre, 0..9, "swift")],
    );
    assert_sent(
        "```c++\nint a;```",
        &[],
        "int a;",
        &[(Kind::Pre, 0..6, "c++")],
    );
    assert_sent(
        "```hello world\nfoo\n```",
        &[],
        "hello world\nfoo",
        &[(Kind::Pre, 0..15, "")],
    );
    assert_sent("```abc\n```", &[], "abc", &[(Kind::Pre, 0..3, "")]);
    assert_eq!(sent("```print()\nx```", &[]).0, "print()\nx");
}

#[test]
fn typed_fences_next_to_letters_and_brackets() {
    assert_sent("hey```abc```", &[], "heyabc", &[(Kind::Pre, 3..6, "")]);
    assert_sent("(```abc```)", &[], "(abc)", &[(Kind::Pre, 1..4, "")]);
    assert_sent(
        "```a```b ```c```",
        &[],
        "ab c",
        &[(Kind::Pre, 0..1, ""), (Kind::Pre, 3..4, "")],
    );
}

#[test]
fn a_mark_immediately_after_a_typed_fence_uses_the_sent_range() {
    assert_sent(
        "```a```bold",
        &[(Kind::Bold, 7..11, "")],
        "abold",
        &[(Kind::Bold, 1..5, ""), (Kind::Pre, 0..1, "")],
    );
}

#[test]
fn a_link_after_two_typed_fences_uses_sent_utf16_offsets() {
    let prefix = "```swift\n😀``` and ```x```";
    let draft = format!("{prefix}link");
    assert_sent(
        &draft,
        &[(Kind::Url, units(prefix)..units(&draft), URL)],
        "😀 and xlink",
        &[
            (Kind::Pre, 0..2, "swift"),
            (Kind::Pre, 7..8, ""),
            (Kind::Url, 8..12, URL),
        ],
    );
}

#[test]
fn typed_fences_of_different_length_keep_the_extra_backticks() {
    assert_sent("```a````", &[], "a`", &[(Kind::Pre, 0..2, "")]);
    assert_sent(
        "`````\na ``` b\n`````",
        &[],
        "a ``` b",
        &[(Kind::Pre, 0..7, "")],
    );
}

#[test]
fn markdown_trims_formatting_to_the_remaining_text() {
    assert_sent("**   **", &[], "", &[]);
    assert_sent(
        "** \t ** __🚉__ ||  ||",
        &[],
        "🚉",
        &[(Kind::Italic, 0..2, "")],
    );
    assert_sent(
        "**\u{3000}Hi** __👩‍💻\u{a0}__",
        &[],
        "Hi 👩‍💻",
        &[(Kind::Bold, 0..2, ""), (Kind::Italic, 3..8, "")],
    );
    assert_sent("**\u{600} **", &[], "\u{600}", &[(Kind::Bold, 0..1, "")]);
}

#[test]
fn interleaved_markdown_keeps_links_and_enclosing_quotes_at_their_utf16_offsets() {
    let draft_row = "😀 **one** __two__ ```swift\nx``` end";
    let sent_row = "😀 one __two__ x end";
    let count = 24;
    let draft = vec![draft_row; count].join("\n");
    let text = vec![sent_row; count].join("\n");
    let urls: Vec<_> = (0..count)
        .map(|i| format!("https://example.org/{i}"))
        .collect();
    let span = |token: &str, row: &str, i: usize| {
        let start = i * (units(row) + 1) + units(&row[..row.find(token).unwrap()]);
        start..start + units(token)
    };
    for quoted in [false, true] {
        let mut input = Vec::new();
        let mut output = Vec::new();
        for (i, url) in urls.iter().enumerate() {
            input.push((Kind::Url, span("two", draft_row, i), url.as_str()));
            input.push((Kind::Underline, span("end", draft_row, i), ""));
            output.push((Kind::Bold, span("one", sent_row, i), ""));
            output.push((Kind::Url, span("two", sent_row, i), url.as_str()));
            output.push((Kind::Pre, span("x", sent_row, i), "swift"));
            output.push((Kind::Underline, span("end", sent_row, i), ""));
            if quoted {
                input.push((
                    Kind::Quote,
                    span("```swift\nx```", draft_row, i),
                    "collapsed",
                ));
                output.push((Kind::Quote, span("x", sent_row, i), "collapsed"));
            }
        }
        if quoted {
            input.push((Kind::AnalyticsExcluded, 0..2, ""));
            output.push((Kind::AnalyticsExcluded, 0..units(&text), ""));
        }
        assert_sent(&draft, &input, &text, &output);
    }
}

#[test]
fn an_explicit_link_inside_the_second_markdown_span_survives_sending() {
    assert_sent(
        "**one** __two__",
        &[(Kind::Url, 10..13, URL)],
        "one __two__",
        &[(Kind::Bold, 0..3, ""), (Kind::Url, 6..9, URL)],
    );
}

#[test]
fn only_the_linked_span_is_excluded_from_consecutive_markdown() {
    assert_sent(
        "**😀** __two__ ~~three~~",
        &[(Kind::Url, 17..22, URL)],
        "😀 two ~~three~~",
        &[
            (Kind::Bold, 0..2, ""),
            (Kind::Italic, 3..6, ""),
            (Kind::Url, 9..14, URL),
        ],
    );
}

#[test]
fn formatting_on_a_separator_does_not_cancel_neighboring_markdown() {
    assert_sent(
        "**😀** __two__",
        &[(Kind::Underline, 6..7, "")],
        "😀 two",
        &[
            (Kind::Bold, 0..2, ""),
            (Kind::Italic, 3..6, ""),
            (Kind::Underline, 2..3, ""),
        ],
    );
}

#[test]
fn a_link_on_punctuation_after_a_typed_fence_keeps_its_sent_position() {
    assert_sent(
        "```\nabc```. More",
        &[(Kind::Url, 10..16, URL)],
        "abc. More",
        &[(Kind::Pre, 0..3, ""), (Kind::Url, 3..9, URL)],
    );
}

#[test]
fn a_long_plain_text_keeps_formatting_and_finds_each_trailing_delimiter() {
    let prefix = "🌏 hello ".repeat(400);
    let start = units(&prefix);
    for (marker, kind) in [
        ("**", Kind::Bold),
        ("__", Kind::Italic),
        ("~~", Kind::Strike),
        ("||", Kind::Spoiler),
        ("`", Kind::Code),
    ] {
        assert_sent(
            &format!("{prefix}{marker}😀{marker}"),
            &[],
            &format!("{prefix}😀"),
            &[(kind, start..start + 2, "")],
        );
    }
    assert_sent(
        &format!(" {prefix}\u{2028}😀  "),
        &[(Kind::Underline, 1..3, "")],
        &format!("{prefix}\n😀"),
        &[(Kind::Underline, 0..2, "")],
    );
}

#[test]
fn unformatted_ascii_slices_trim_only_outer_whitespace() {
    let space = " \t\n\u{b}\u{c}\r\n";
    assert_eq!(
        sent(&format!("{space}a{space}b{space}"), &[]).0,
        format!("a{space}b")
    );
    assert_eq!(sent(space, &[]).0, "");
    assert_sent(
        &format!("{space}**abc**{space}"),
        &[],
        "abc",
        &[(Kind::Bold, 0..3, "")],
    );
}

#[test]
fn plain_and_formatted_drafts_send_the_same_utf16_selection() {
    let sample = "  🌎 **bold** \u{2028}Cafe\u{301}  ";
    let draft = format!("{sample}x");
    let end = units(sample);
    for start in 0..=end {
        for stop in start..=end {
            assert_eq!(
                sent_range(&draft, start..stop, &[]),
                sent_range(&draft, start..stop, &[(Kind::Bold, end..end + 1, "")]),
            );
        }
    }
}

#[test]
fn unformatted_unicode_matches_formatted_trimming_at_grapheme_edges() {
    for sample in [
        "  中文  ",
        "🌏\u{2028}東京\u{fffc}niño",
        " \u{301}a \u{301} ",
        " \u{fe0f}x\r\n",
        "\u{3000}☕️\u{a0}",
        "אבגד\u{200b}\u{205f}",
        " \u{301}**hi**\u{2009}",
        "x\u{fffc}\u{301}",
        "  👩‍💻\t",
        "\u{2028}\u{fffc}\u{2028}",
        "  \u{301} ",
        "𝄞\0text",
    ] {
        let end = units(sample);
        assert_eq!(
            sent(sample, &[]),
            sent_range(
                &format!("{sample}x"),
                0..end,
                &[(Kind::Bold, end..end + 1, "")]
            ),
            "{sample:?}",
        );
    }
}

#[test]
fn a_fence_around_pasted_formatting_sends_a_code_block() {
    assert_sent(
        "```\nbold text\n```",
        &[(Kind::Bold, 4..8, "")],
        "bold text",
        &[(Kind::Pre, 0..9, "")],
    );
    assert_sent(
        "```swift\nlet x = `1`\n```",
        &[
            (Kind::Italic, 9..12, ""),
            (Kind::Url, 13..14, "https://telegram.org"),
            (Kind::Code, 18..19, ""),
        ],
        "let x = `1`",
        &[(Kind::Pre, 0..11, "swift")],
    );
}

#[test]
fn backticks_around_pasted_formatting_send_inline_code() {
    assert_sent(
        "say `hello world` now",
        &[(Kind::Bold, 5..10, ""), (Kind::Code, 11..16, "")],
        "say hello world now",
        &[(Kind::Code, 4..15, "")],
    );
    assert_sent(
        "`docs`",
        &[(Kind::Url, 1..5, "https://telegram.org")],
        "docs",
        &[(Kind::Code, 0..4, "")],
    );
}

#[test]
fn a_quote_around_a_code_block_with_pasted_formatting_is_kept() {
    assert_sent(
        "quote\n```\nbold\n```",
        &[(Kind::Quote, 0..18, "open"), (Kind::Bold, 10..14, "")],
        "quote\nbold",
        &[(Kind::Pre, 6..10, ""), (Kind::Quote, 0..10, "open")],
    );
}

#[test]
fn inline_markdown_inside_a_quote_is_parsed() {
    assert_sent(
        "😀\n**bold** ||hidden|| `code`\n__after__",
        &[(Kind::Quote, 3..29, "open")],
        "😀\nbold hidden code\nafter",
        &[
            (Kind::Quote, 3..19, "open"),
            (Kind::Bold, 3..7, ""),
            (Kind::Spoiler, 8..14, ""),
            (Kind::Code, 15..19, ""),
            (Kind::Italic, 20..25, ""),
        ],
    );
}

#[test]
fn every_inline_code_span_drops_its_pasted_formatting() {
    assert_sent(
        "`a` `b`",
        &[(Kind::Bold, 1..2, ""), (Kind::Italic, 5..6, "")],
        "a b",
        &[(Kind::Code, 0..1, ""), (Kind::Code, 2..3, "")],
    );
}

#[test]
fn formatting_across_the_markers_keeps_them_literal() {
    assert_sent(
        "`hello` world",
        &[(Kind::Bold, 3..10, "")],
        "`hello` world",
        &[(Kind::Bold, 3..10, "")],
    );
    assert_sent(
        "**bold**",
        &[(Kind::Italic, 2..6, "")],
        "**bold**",
        &[(Kind::Italic, 2..6, "")],
    );
}

#[test]
fn a_style_typed_inside_another_one_is_sent_too() {
    use Kind::*;
    for (draft, text, expected) in [
        (
            "**__both__**",
            "both",
            &[(Bold, 0..4, ""), (Italic, 0..4, "")][..],
        ),
        (
            "a __**both**__!",
            "a both!",
            &[(Bold, 2..6, ""), (Italic, 2..6, "")],
        ),
        (
            "||the **end**||",
            "the end",
            &[(Spoiler, 0..7, ""), (Bold, 4..7, "")],
        ),
        (
            "**😀 __one__ and ~~two~~** x",
            "😀 one and two x",
            &[(Bold, 0..14, ""), (Italic, 3..6, ""), (Strike, 11..14, "")],
        ),
        (
            "**__~~||all||~~__** ~~x~~",
            "all x",
            &[
                (Bold, 0..3, ""),
                (Italic, 0..3, ""),
                (Strike, 0..3, ""),
                (Spoiler, 0..3, ""),
                (Strike, 4..5, ""),
            ],
        ),
    ] {
        assert_sent(draft, &[], text, expected);
    }
}

#[test]
fn marks_inside_a_style_that_are_not_a_style_stay_as_typed() {
    use Kind::*;
    for (draft, text, expected) in [
        ("**a __b**", "a __b", &[(Bold, 0..5, "")][..]),
        ("**my__init__name**", "my__init__name", &[(Bold, 0..14, "")]),
        ("**____**", "____", &[(Bold, 0..4, "")]),
        ("****x****", "**x**", &[(Bold, 0..5, "")]),
        (
            "**__**x**__**",
            "**x**",
            &[(Bold, 0..5, ""), (Italic, 0..5, "")],
        ),
        (
            "**run `__init__` now**",
            "run `__init__` now",
            &[(Bold, 0..18, "")],
        ),
        ("`**__a__**`", "**__a__**", &[(Code, 0..9, "")]),
    ] {
        assert_sent(draft, &[], text, expected);
    }
}

#[test]
fn a_link_after_two_styles_keeps_its_place() {
    assert_sent(
        "> **__both__** link",
        &[(Kind::Quote, 0..19, "0"), (Kind::Url, 15..19, URL)],
        "> both link",
        &[
            (Kind::Quote, 0..11, "0"),
            (Kind::Bold, 2..6, ""),
            (Kind::Italic, 2..6, ""),
            (Kind::Url, 7..11, URL),
        ],
    );
}

#[test]
fn styles_inside_each_other_keep_their_place_in_every_part() {
    let draft = "**__one__** **__two__**";
    let sent = telegram_message_parts::split(draft, &[], &[], 12);
    assert_eq!(sent.parts.len(), 2);
    for part in &sent.parts {
        let found: Vec<_> = sent.marks[part.marks.clone()]
            .iter()
            .map(|m| (m.kind, m.start..m.end))
            .collect();
        assert_eq!(part.text.len(), 3);
        assert_eq!(found, [(Kind::Bold, 0..3), (Kind::Italic, 0..3)]);
    }
}
