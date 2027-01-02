use telegram_message_parts::{Kind, Mark, split};

#[test]
fn a_note_after_a_code_block_does_not_remove_its_first_indent() {
    for (language, code) in [("make", "\t@echo ready"), ("python", "    print('🚀')\n    return")] {
        let draft = format!("{code}\nRun this inside the target.");
        let mark = Mark {
            kind: Kind::Pre,
            start: 0,
            end: code.encode_utf16().count() as isize,
            payload: 0,
        };
        let sent = split(&draft, &[mark], &[language], 4096);
        assert_eq!(String::from_utf16_lossy(&sent.text), draft);
        assert_eq!(sent.marks, [mark]);
        assert_eq!(sent.languages, [language]);
    }
}

#[test]
fn only_the_indent_inside_the_first_code_block_is_sent() {
    let mark = Mark {
        kind: Kind::Pre,
        start: 3,
        end: 14,
        payload: 0,
    };
    let sent = split("\n  \tmake test\nSee above.", &[mark], &["make"], 4096);
    assert_eq!(String::from_utf16_lossy(&sent.text), "\tmake test\nSee above.");
    assert_eq!(sent.marks, [Mark { start: 0, end: 11, ..mark }]);
}

#[test]
fn formatted_code_keeps_the_same_first_indent_as_pasted_code() {
    for indent in ["    ", "\t"] {
        for value in ["Ada", "2026-12-31", "42", "東京", "مرحبا", "🚀", "Zoë"] {
            let code = format!("{indent}print('{value}')\n    return");
            let mark = Mark {
                kind: Kind::Pre,
                start: 0,
                end: code.encode_utf16().count() as isize,
                payload: 0,
            };
            let pasted = split(&format!("```python\n{code}```"), &[], &[], 4096);
            let sent = split(&code, &[mark], &["python"], 4096);
            assert_eq!(String::from_utf16_lossy(&pasted.text), code);
            assert_eq!(String::from_utf16_lossy(&sent.text), code);
            assert_eq!(sent.marks, [mark]);
        }
    }
}

#[test]
fn inline_code_and_a_block_with_a_note_beside_it_keep_their_first_indent() {
    for indent in ["    ", "\t"] {
        for code in ["print('🚀')", "if ready:\n        return"] {
            let code = format!("{indent}{code}");
            for (kind, language) in [(Kind::Code, vec![]), (Kind::Pre, vec!["python"])] {
                for note in ["", " is the line", "\nRun this."] {
                    let draft = format!("{code}{note}");
                    let mark = Mark {
                        kind,
                        start: 0,
                        end: code.encode_utf16().count() as isize,
                        payload: 0,
                    };
                    let sent = split(&draft, &[mark], &language, 4096);
                    assert_eq!(String::from_utf16_lossy(&sent.text), draft);
                    assert_eq!(sent.marks, [mark]);
                }
            }
        }
    }
    let typed = split("  `    return x` ends it ", &[], &[], 4096);
    assert_eq!(String::from_utf16_lossy(&typed.text), "    return x ends it");
    let marks: Vec<_> = typed.marks.iter().map(|m| (m.kind, m.start, m.end)).collect();
    assert_eq!(marks, [(Kind::Code, 0, 12)]);
}

#[test]
fn an_indent_outside_code_is_removed_after_code_of_spaces_only() {
    for (draft, text, code) in [
        ("` `\n    hello", "hello", None),
        ("`  `  hello", "hello", None),
        ("```\n \n```\n    hello", "hello", None),
        ("` `\n  `  x` y", "  x y", Some((0, 3))),
    ] {
        let sent = split(draft, &[], &[], 4096);
        assert_eq!(String::from_utf16_lossy(&sent.text), text, "{draft:?}");
        let marks: Vec<_> = sent.marks.iter().map(|m| (m.start, m.end)).collect();
        assert_eq!(marks, Vec::from_iter(code), "{draft:?}");
    }
}

#[test]
fn code_of_spaces_after_a_split_makes_no_empty_message() {
    let mark = Mark {
        kind: Kind::Code,
        start: 12,
        end: 14,
        payload: 0,
    };
    let sent = split("`a b c d ef`  ", &[mark], &[], 12);
    assert_eq!(sent.parts.len(), 1);
    assert_eq!(String::from_utf16_lossy(&sent.text), "a b c d ef");
}
