#![forbid(unsafe_code)]

use telegram_message_parts::{Kind, Mark, split};

fn decode(hex: &str) -> String {
    if hex == "-" {
        return String::new();
    }
    let bytes = (0..hex.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap())
        .collect();
    String::from_utf8(bytes).unwrap()
}

fn parse(field: &str) -> (usize, String, Vec<Mark>, Vec<String>) {
    let mut languages = Vec::new();
    let (n, state) = field.split_once(' ').unwrap();
    let mut fields = state.split(',');
    let text = decode(fields.next().unwrap());
    let marks = fields
        .map(|part| {
            let mut f = part.split(':');
            let weight = f.next().unwrap();
            let start = f.next().unwrap().parse().unwrap();
            let end = f.next().unwrap().parse().unwrap();
            let payload = f.next().unwrap();
            use Kind::*;
            let kinds = [
                Bold,
                Italic,
                Pre,
                Code,
                Strike,
                Mention,
                Url,
                Spoiler,
                Underline,
                Animated,
                Date,
                Quote,
                AnalyticsExcluded,
            ];
            let kind = kinds[weight.parse::<usize>().unwrap()];
            let payload = match kind {
                Pre => {
                    languages.push(decode(payload));
                    languages.len() - 1
                }
                Mention | Url | Animated | Date | Quote => payload.parse().unwrap(),
                _ => 0,
            };
            Mark {
                kind,
                start,
                end,
                payload,
            }
        })
        .collect();
    (n.parse().unwrap(), text, marks, languages)
}

#[test]
fn same_parts_as_swift() {
    for (i, line) in include_str!("swift.txt").lines().enumerate() {
        let mut states = line.split('\t').map(parse);
        let (limit, draft, marks, languages) = states.next().unwrap();
        let languages: Vec<_> = languages.iter().map(String::as_str).collect();
        let result = split(&draft, &marks, &languages, limit);
        let mut offset = 0;
        for part in result.parts {
            let (end, text, expected, names) = states.next().unwrap();
            assert_eq!(part.source_end, end, "case {} {draft:?} at {offset}", i + 1);
            assert_eq!(
                String::from_utf16(&result.text[part.text]).unwrap(),
                text,
                "case {} {draft:?} at {offset}",
                i + 1
            );
            let actual = &result.marks[part.marks];
            assert_eq!(actual.len(), expected.len(), "case {}", i + 1);
            for (mark, want) in actual.iter().zip(expected) {
                assert_eq!(
                    (mark.kind, mark.start, mark.end),
                    (want.kind, want.start, want.end),
                    "case {} {draft:?} at {offset}",
                    i + 1
                );
                if want.kind == Kind::Pre {
                    assert_eq!(
                        result.languages[mark.payload],
                        names[want.payload],
                        "case {}",
                        i + 1
                    );
                } else {
                    assert_eq!(mark.payload, want.payload, "case {}", i + 1);
                }
            }
            offset = end;
        }
        assert!(states.next().is_none());
    }
}

#[test]
fn markdown_limit_in_utf16_units() {
    for size in [16_383, 16_384, 16_385] {
        let draft = format!("**😀** {}", "a".repeat(size - 7));
        let result = split(&draft, &[], &[], 0);
        if size <= 16_384 {
            assert_eq!(
                result.marks,
                [Mark {
                    start: 0,
                    end: 2,
                    kind: Kind::Bold,
                    payload: 0
                }]
            );
            assert_eq!(result.text.len(), size - 4);
        } else {
            assert!(result.marks.is_empty());
            assert!(result.text.iter().copied().eq(draft.encode_utf16()));
        }
    }
}

#[test]
fn code_and_link_across_the_sender_limit() {
    let draft = format!("{}👩‍🚀x", "a".repeat(4095));
    let marks = [
        Mark {
            start: isize::MIN,
            end: isize::MAX,
            kind: Kind::Code,
            payload: 0,
        },
        Mark {
            start: 4094,
            end: 4100,
            kind: Kind::Url,
            payload: 7,
        },
    ];
    let result = split(&draft, &marks, &[], 4096);
    assert_eq!(result.parts.len(), 2);
    assert_eq!(result.parts[0].source_end, 4095);
    assert_eq!(
        result.marks,
        [
            Mark {
                start: 0,
                end: 4095,
                kind: Kind::Code,
                payload: 0
            },
            Mark {
                start: 4094,
                end: 4095,
                kind: Kind::Url,
                payload: 7
            },
            Mark {
                start: 0,
                end: 6,
                kind: Kind::Code,
                payload: 0
            },
            Mark {
                start: 0,
                end: 5,
                kind: Kind::Url,
                payload: 7
            },
        ]
    );
}

#[test]
fn a_long_code_block_keeps_the_indentation_of_the_next_message() {
    for (newline, indent, argument) in [
        ("\r\n", "    ", "0123456789"),
        ("\n", "\t", "012日本語6789"),
    ] {
        let line = format!("{indent}print('{argument}')");
        let body = format!("{line}{newline}").repeat(220);
        let draft = format!("def report():{newline}{body}");
        let mark = Mark {
            kind: Kind::Pre,
            start: 0,
            end: draft.encode_utf16().count() as isize,
            payload: 0,
        };
        let result = split(&draft, &[mark], &["python"], 4096);
        assert_eq!(result.parts.len(), 2);
        let continuation = &result.parts[1];
        let text = String::from_utf16(&result.text[continuation.text.clone()]).unwrap();
        assert_eq!(text.lines().next(), Some(line.as_str()));
        let marks = &result.marks[continuation.marks.clone()];
        assert_eq!(
            marks,
            [Mark {
                start: 0,
                end: continuation.text.len() as isize,
                ..mark
            }]
        );

        let bold = Mark {
            kind: Kind::Bold,
            ..mark
        };
        let result = split(&draft, &[bold], &[], 4096);
        let text = String::from_utf16(&result.text[result.parts[1].text.clone()]).unwrap();
        assert_eq!(text.lines().next(), Some(line.trim_start()));
    }
}

#[test]
fn a_code_block_starting_at_the_split_keeps_its_first_indent() {
    let prefix = format!("{}\n", "a".repeat(4095));
    for (language, line) in [("python", "    print('😀')"), ("make", "\t@echo ready")] {
        let draft = format!("{prefix}{line}");
        let mark = Mark {
            kind: Kind::Pre,
            start: 4096,
            end: draft.encode_utf16().count() as isize,
            payload: 0,
        };
        let result = split(&draft, &[mark], &[language], 4096);
        assert_eq!(result.parts.len(), 2);
        assert_eq!(result.parts[0].source_end, 4096);
        assert!(result.parts[0].marks.is_empty());
        let code = &result.parts[1];
        assert_eq!(
            String::from_utf16(&result.text[code.text.clone()]).unwrap(),
            line
        );
        assert_eq!(
            result.marks[code.marks.clone()],
            [Mark {
                start: 0,
                end: line.encode_utf16().count() as isize,
                ..mark
            }]
        );

        let unindented = line.trim_start();
        let outside = Mark {
            start: mark.end - unindented.encode_utf16().count() as isize,
            ..mark
        };
        let result = split(&draft, &[outside], &[language], 4096);
        assert_eq!(
            String::from_utf16(&result.text[result.parts[1].text.clone()]).unwrap(),
            unindented
        );
    }
}

#[test]
fn missing_language_cannot_refer_to_a_typed_fence() {
    let mark = Mark {
        kind: Kind::Pre,
        start: 14,
        end: 15,
        payload: 0,
    };
    let result = split("```swift\nx``` y", &[mark], &[], 0);
    let names: Vec<_> = result
        .marks
        .iter()
        .map(|m| result.languages[m.payload].as_ref())
        .collect();
    assert_eq!(names, ["swift", ""]);
}

#[test]
fn plain_parts_between_formatted_parts() {
    let draft = "**bold**\nplain * _ | ~\n`code`";
    let messages = split(draft, &[], &[], 14);
    let ends: Vec<_> = messages.parts.iter().map(|p| p.source_end).collect();
    assert_eq!(ends, [9, 23, 29]);
    assert_eq!(messages.parts[1].marks, 1..1);
    assert_eq!(messages.marks[0].kind, Kind::Bold);
    assert_eq!(messages.marks[1].kind, Kind::Code);
    assert_eq!(
        String::from_utf16(&messages.text).unwrap(),
        "boldplain * _ | ~code"
    );
}

#[test]
fn a_leading_code_block_keeps_the_indentation_of_its_first_line() {
    for (draft, sent) in [
        ("```\n    a\n  b\n```", "    a\n  b\n"),
        ("```swift\n\tlet a\n```", "\tlet a\n"),
        ("```\n\n  a\n```", "  a\n"),
        ("  plain  ", "plain"),
    ] {
        let messages = split(draft, &[], &[], 4096);
        assert_eq!(
            String::from_utf16_lossy(&messages.text),
            sent.trim_end(),
            "{draft:?}"
        );
    }
}

#[test]
fn code_fence_headers_accept_crlf() {
    for language in ["python", "c++", ""] {
        let draft = format!("Example:\n```{language}\r\n    print(\"🚀\")``` done");
        let messages = split(&draft, &[], &[], 4096);
        assert_eq!(
            String::from_utf16_lossy(&messages.text),
            "Example:\n    print(\"🚀\") done"
        );
        assert_eq!(messages.languages, [language]);
        assert_eq!(
            messages.marks,
            [Mark {
                start: 9,
                end: 24,
                kind: Kind::Pre,
                payload: 0,
            }]
        );
    }

    let code = "print(1)\r\nprint(2)";
    let messages = split(&format!("```{code}```"), &[], &[], 4096);
    assert_eq!(String::from_utf16_lossy(&messages.text), code);
    assert_eq!(messages.languages, [""]);
}

#[test]
fn a_keycap_on_the_first_line_is_code_not_a_language() {
    for first in ["1️⃣", "#️⃣", "2\u{20e3}", "1️⃣2️⃣"] {
        let code = format!("{first}\nnext");
        let messages = split(&format!("```{code}```"), &[], &[], 4096);
        assert_eq!(String::from_utf16_lossy(&messages.text), code);
        assert_eq!(messages.languages, [""]);
        assert_eq!(messages.marks[0].kind, Kind::Pre);
        assert_eq!(messages.marks[0].end, code.encode_utf16().count() as isize);
    }
    for name in ["c#", "python3", "cafe\u{301}"] {
        let messages = split(&format!("```{name}\nnext```"), &[], &[], 4096);
        assert_eq!(messages.languages, [name]);
    }
}

#[test]
fn spaces_after_a_code_fence_language_are_not_code() {
    for (header, language) in [
        ("python ", "python"),
        ("c++\t", "c++"),
        ("swift  \r", "swift"),
        ("  ", ""),
    ] {
        let messages = split(&format!("```{header}\n    print(1)\n```"), &[], &[], 4096);
        assert_eq!(
            String::from_utf16_lossy(&messages.text),
            "    print(1)",
            "{header:?}"
        );
        assert_eq!(messages.languages, [language]);
    }

    for code in ["let a = 1 \nlet b = 2", " python\nprint(1)", "python \n"] {
        let messages = split(&format!("a ```{code}``` b"), &[], &[], 4096);
        assert_eq!(String::from_utf16_lossy(&messages.text), format!("a {code} b"));
        assert_eq!(messages.languages, [""]);
    }
}

#[test]
fn a_quoted_identifier_in_a_paragraph_without_spaces_stays_copyable() {
    let prefix = format!("{}（", "请检查配置。".repeat(681));
    for name in ["user_profile_id", "user_profile_id_2"] {
        let draft = format!("{prefix}`{name}`）");
        let sent = split(&draft, &[], &[], 4096);
        assert_eq!(sent.parts.len(), 2);
        assert_eq!(sent.parts[0].source_end, prefix.encode_utf16().count());
        let second = &sent.parts[1];
        assert_eq!(String::from_utf16(&sent.text[second.text.clone()]).unwrap(), format!("{name}）"));
        assert_eq!(sent.marks, [Mark { kind: Kind::Code, start: 0, end: name.len() as isize, payload: 0 }]);
    }
    let open = format!("{prefix}`user_profile_id");
    let sent = split(&open, &[], &[], 4096);
    assert!(sent.marks.is_empty());
    assert_eq!(String::from_utf16(&sent.text).unwrap(), open);
}

#[test]
fn a_command_across_the_sender_limit_keeps_its_literal_arguments() {
    let prefix = format!("{} ", "x".repeat(4079));
    for command in ["echo **draft** && ls", "echo 😀 **test** && ls"] {
        let draft = format!("{prefix}`{command}` next");
        let sent = split(&draft, &[], &[], 4096);
        assert_eq!(sent.parts.len(), 2);
        assert_eq!(
            String::from_utf16(&sent.text[sent.parts[1].text.clone()]).unwrap(),
            format!("{command} next")
        );
        assert_eq!(sent.parts[0].source_end, 4080);
        assert_eq!(
            sent.marks,
            [Mark {
                kind: Kind::Code,
                start: 0,
                end: command.encode_utf16().count() as isize,
                payload: 0,
            }]
        );
    }
    let open = format!("{prefix}`echo something && ls next");
    assert_eq!(split(&open, &[], &[], 4096).parts[0].source_end, 4096);
}

#[test]
fn a_typed_spoiler_is_not_exposed_across_the_sender_limit() {
    let intro = format!("Spoilers:\n\n{}", "A recap. ".repeat(453));
    for (body, length) in [("Alice wins", 10), ("Alice 😀", 8)] {
        let draft = format!("{intro}||{body}|| Next story.");
        let result = split(&draft, &[], &[], 4096);
        assert_eq!(result.parts.len(), 2);
        assert_eq!(result.parts[0].source_end, 4088);
        assert_eq!(
            String::from_utf16(&result.text[result.parts[1].text.clone()]).unwrap(),
            format!("{body} Next story.")
        );
        assert_eq!(
            result.marks[result.parts[1].marks.clone()],
            [Mark {
                kind: Kind::Spoiler,
                start: 0,
                end: length,
                payload: 0,
            }]
        );
    }
}

#[test]
fn a_spoiler_that_fits_can_finish_the_first_message() {
    let draft = format!("{} ||Alice wins||!{}", "x".repeat(4081), "y".repeat(50));
    let result = split(&draft, &[], &[], 4096);
    assert_eq!(result.parts.len(), 2);
    assert_eq!(result.parts[0].source_end, 4096);
    assert_eq!(
        result.marks,
        [Mark {
            kind: Kind::Spoiler,
            start: 4082,
            end: 4092,
            payload: 0,
        }]
    );
    let next = &result.text[result.parts[1].text.clone()];
    assert_eq!(
        String::from_utf16(next).unwrap(),
        format!("!{}", "y".repeat(50))
    );
}

#[test]
fn only_a_spoiler_the_sender_will_format_changes_the_cut() {
    let prefix = format!("{} ", "x".repeat(4087));
    let draft = format!("{prefix}||Alice wins||!");
    let mark = Mark {
        kind: Kind::Bold,
        start: 4090,
        end: 4095,
        payload: 0,
    };
    for kind in [Kind::Bold, Kind::Quote, Kind::Url] {
        let result = split(&draft, &[Mark { kind, ..mark }], &[], 4096);
        assert_eq!(result.parts[0].source_end, 4096);
        assert_eq!(result.marks, [Mark { kind, ..mark }]);
    }
    for text in ["||Alice wins", "||Alice wins||x", "||Alice\u{2028}wins||"] {
        let result = split(&format!("{prefix}{text}"), &[], &[], 4096);
        assert_eq!(result.parts[0].source_end, 4096);
        assert!(result.marks.is_empty());
    }
    let excluded = Mark {
        kind: Kind::AnalyticsExcluded,
        ..mark
    };
    let result = split(&draft, &[excluded], &[], 4096);
    assert_eq!(result.parts[0].source_end, 4088);
    assert_eq!(result.marks[0].kind, Kind::Spoiler);
    assert_eq!(result.marks[1].kind, Kind::AnalyticsExcluded);
}

#[test]
fn the_next_spoiler_still_starts_a_run_after_punctuation() {
    let result = split("xxx ||a ||b||!||c||", &[], &[], 13);
    assert_eq!(result.parts.len(), 3);
    assert_eq!(String::from_utf16(&result.text).unwrap(), "xxxa ||b!c");
    assert_eq!(result.marks.len(), 2);
    for (part, expected) in result.parts.iter().skip(1).zip(["a ||b", "c"]) {
        let [mark] = &result.marks[part.marks.clone()] else {
            panic!("expected one spoiler");
        };
        assert_eq!(mark.kind, Kind::Spoiler);
        let range = part.text.start + mark.start as usize..part.text.start + mark.end as usize;
        assert_eq!(String::from_utf16(&result.text[range]).unwrap(), expected);
    }
}

#[test]
fn a_space_after_a_spoiler_is_not_a_message_of_its_own() {
    let draft = format!("{} ||Alice wins|| {}", "x".repeat(4081), "y".repeat(4096));
    let result = split(&draft, &[], &[], 4096);
    assert_eq!(result.parts.len(), 2);
    assert_eq!(result.parts[0].text.len(), 4092);
    assert_eq!(result.parts[1].text.len(), 4096);
    assert_eq!(result.marks[0].kind, Kind::Spoiler);

    let bold = Mark {
        kind: Kind::Bold,
        start: 0,
        end: 1,
        payload: 0,
    };
    let styled = split(&draft, &[bold], &[], 4096);
    assert_eq!(styled.text, result.text);
    assert_eq!(styled.parts.len(), 2);
    assert_eq!(styled.marks, [bold, result.marks[0]]);
}

#[test]
fn closing_punctuation_does_not_expose_a_later_spoiler() {
    let draft = format!("{} ||a ||b||!**q**!||c||", "x".repeat(4086));
    let result = split(&draft, &[], &[], 4096);
    let kinds: Vec<_> = result.marks.iter().map(|m| m.kind).collect();
    assert_eq!(kinds, [Kind::Bold, Kind::Spoiler, Kind::Spoiler]);
    assert!(
        String::from_utf16(&result.text)
            .unwrap()
            .ends_with("a ||b!q!c")
    );

    let draft = format!("||{}||!||c||", "x".repeat(4092));
    let result = split(&draft, &[], &[], 4096);
    assert_eq!(result.marks.len(), 2);
    assert!(result.marks.iter().all(|m| m.kind == Kind::Spoiler));
    assert_eq!(result.parts[0].text.len(), 4093);
    assert_eq!(result.parts[1].text.len(), 1);
}

#[test]
fn an_indent_after_a_spoiler_goes_with_the_code() {
    let code = format!("    {}", "y".repeat(4092));
    let draft = format!("{} ||Alice wins||\n{code}\nend", "x".repeat(4081));
    let pre = Mark {
        kind: Kind::Pre,
        start: 4097,
        end: 8193,
        payload: 0,
    };
    let result = split(&draft, &[pre], &["python"], 4096);
    assert_eq!(result.parts.len(), 3);
    assert_eq!(
        String::from_utf16(&result.text[result.parts[1].text.clone()]).unwrap(),
        code
    );
    assert_eq!(
        result.marks[1],
        Mark {
            start: 0,
            end: 4096,
            ..pre
        }
    );
}

#[test]
fn a_note_on_the_same_line_keeps_the_shell_block_literal() {
    let prefix = format!("{} ", "x".repeat(4079));
    for suffix in [" then check the output", ".", "\nNext step"] {
        let code = "echo **draft** && ls";
        let draft = format!("{prefix}```bash\n{code}```{suffix}");
        let sent = split(&draft, &[], &[], 4096);
        assert_eq!(sent.parts.len(), 2);
        let second = &sent.parts[1];
        assert_eq!(String::from_utf16(&sent.text[second.text.clone()]).unwrap(), format!("{code}{suffix}"));
        let [mark] = &sent.marks[..] else { panic!("{:?}", sent.marks) };
        assert_eq!((mark.kind, mark.start, mark.end), (Kind::Pre, 0, code.len() as isize));
        assert_eq!(sent.languages[mark.payload], "bash");
    }
}

#[test]
fn pasted_shell_code_stays_in_one_message() {
    for (newline, prefix_length, blank_line, fits) in [
        ("\n", 4080, false, false),
        ("\r\n", 4080, false, false),
        ("\n", 4040, true, true),
    ] {
        let mut introduction = "Read the build instructions before starting. ".repeat(100);
        let heading = format!("To build Node.js:{newline}");
        introduction.truncate(prefix_length - heading.len());
        introduction.push_str(&heading);
        let blank = if blank_line { newline } else { "" };
        let code = format!("./configure{newline}{blank}make -j4");
        let fence = format!("```bash{newline}{code}{newline}```");
        let after = " Read the rest of the guide.".repeat(10);
        let draft = format!("{introduction}{fence}{newline}{after}");

        let messages = split(&draft, &[], &[], 4096);
        assert_eq!(messages.parts.len(), 2);
        assert_eq!(
            messages.parts[0].source_end,
            if fits {
                prefix_length + fence.len()
            } else {
                prefix_length
            },
            "{newline:?}, {prefix_length}"
        );
        let part = &messages.parts[usize::from(!fits)];
        let [mark] = &messages.marks[part.marks.clone()] else {
            panic!(
                "expected one code block at {prefix_length}, got {:?}",
                messages.marks
            );
        };
        assert_eq!(mark.kind, Kind::Pre);
        assert_eq!(messages.languages[mark.payload], "bash");
        let range = part.text.start + mark.start as usize..part.text.start + mark.end as usize;
        assert_eq!(
            String::from_utf16(&messages.text[range])
                .unwrap()
                .trim_end(),
            code
        );
    }
}

#[test]
fn blank_lines_before_a_full_code_block_make_no_empty_message() {
    let opening = "```bash\n";
    let code = "make -j4 test\n".repeat(300);
    let after = "Read the rest of the guide.";
    for (introduction, blank) in [("", "\n\n"), ("a", "\n")] {
        let introduction = format!("{}\n", introduction.repeat(4095));
        let introduction = if introduction.len() == 1 { "" } else { &introduction };
        let code = &code[..4096 - opening.len() - 4];
        let fence = format!("{opening}{code}\n```");
        assert_eq!(fence.len(), 4096);
        let draft = format!("{introduction}{blank}{fence}\n{after}");

        let messages = split(&draft, &[], &[], 4096);
        let texts: Vec<_> = messages
            .parts
            .iter()
            .map(|part| String::from_utf16(&messages.text[part.text.clone()]).unwrap())
            .collect();
        let mut expected = vec![code.trim_end(), after];
        if !introduction.is_empty() {
            expected.insert(0, introduction.trim_end());
        }
        assert_eq!(
            texts.iter().map(|text| text.trim_end()).collect::<Vec<_>>(),
            expected
        );
        let [mark] = &messages.marks[messages.parts[texts.len() - 2].marks.clone()] else {
            panic!("expected one code block, got {:?}", messages.marks);
        };
        assert_eq!(mark.kind, Kind::Pre);
        assert_eq!(messages.languages[mark.payload], "bash");
    }
}

#[test]
fn an_excerpt_can_start_after_the_opening_fence_of_another_block() {
    let mut partial_guide = "make build-ci -j12\n```\n\n".to_owned();
    partial_guide.push_str(&"Read the build instructions before starting. ".repeat(100));
    partial_guide.truncate(4094);
    partial_guide.push_str("\n\n```bash\nmake -j4 test\n```\n");

    let messages = split(&partial_guide, &[], &[], 4096);
    assert_eq!(messages.parts.len(), 2);
    assert_eq!(messages.parts[0].source_end, 4096);
    let second = &messages.parts[1];
    assert_eq!(
        String::from_utf16(&messages.text[second.text.clone()]).unwrap(),
        "make -j4 test"
    );
    let [mark] = &messages.marks[second.marks.clone()] else {
        panic!("expected one code block, got {:?}", messages.marks);
    };
    assert_eq!((mark.kind, mark.start, mark.end), (Kind::Pre, 0, 13));
    assert_eq!(messages.languages[mark.payload], "bash");
}

#[test]
fn a_mark_after_a_crlf_code_block_follows_the_utf16_text() {
    let draft = "```py\r\n😀\r\nx```y";
    let bold = Mark {
        start: 15,
        end: 16,
        kind: Kind::Bold,
        payload: 0,
    };
    let messages = split(draft, &[bold], &[], 4096);
    assert_eq!(String::from_utf16(&messages.text).unwrap(), "😀\r\nxy");
    assert_eq!(messages.languages, ["py"]);
    assert_eq!(
        messages.marks,
        [
            Mark {
                start: 5,
                end: 6,
                ..bold
            },
            Mark {
                start: 0,
                end: 5,
                kind: Kind::Pre,
                payload: 0,
            },
        ]
    );
}

fn prose(length: usize) -> String {
    let words = ["some ", "plain ", "English ", "words ", "here "];
    let mut text: String = words.iter().cycle().take(length).copied().collect();
    text.truncate(length);
    text
}

#[test]
fn a_long_text_is_cut_at_a_break_that_costs_little() {
    let log = format!("Log:\n\n{}", "line of the log.\n".repeat(470));
    let pair = |first: usize| format!("{}\n\n{}", prose(first), prose(3000));
    let table = [
        (format!("1. {}", "字".repeat(6000)), vec![4096, 6003]),
        (log, vec![4086, 7996]),
        (prose(8190), vec![4091, 8185, 8190]),
        (prose(8192), vec![4091, 8185, 8192]),
        (pair(3000), vec![3002, 6002]),
        (pair(1500), vec![1502, 4502]),
        (
            format!("{}https://{}", "word ".repeat(200), "a".repeat(3492)),
            vec![1000, 4500],
        ),
    ];
    for (draft, cuts) in table {
        let parts = split(&draft, &[], &[], 4096).parts;
        let ends: Vec<_> = parts.iter().map(|part| part.source_end).collect();
        assert_eq!(
            ends,
            cuts,
            "{:?}",
            draft.chars().take(12).collect::<String>()
        );
    }
}

#[test]
fn a_blank_line_with_windows_line_ends_is_a_paragraph_break() {
    let text = format!(
        "{}\r\n\r\n{}\r\n{}",
        "a".repeat(3000),
        "b".repeat(500),
        "c".repeat(2500)
    );
    let parts = split(&text, &[], &[], 4096).parts;
    let ends: Vec<_> = parts.iter().map(|part| part.source_end).collect();
    assert_eq!(ends, [3004, 6006]);
}

#[test]
fn adjacent_formatted_and_existing_marks_merge_into_one() {
    let draft = "**a** **c**";
    let existing = Mark {
        kind: Kind::Bold,
        start: 5,
        end: 6,
        payload: 0,
    };
    let result = split(draft, &[existing], &[], 4096);
    assert_eq!(String::from_utf16(&result.text).unwrap(), "a c");
    assert_eq!(
        result.marks,
        [Mark {
            kind: Kind::Bold,
            start: 0,
            end: 3,
            payload: 0,
        }]
    );
}
