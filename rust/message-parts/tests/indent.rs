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
