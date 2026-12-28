mod common;

fn bytes(hex: &str) -> Vec<u8> {
    let pair = |place| u8::from_str_radix(&hex[place..place + 2], 16).expect("hex");
    (0..hex.len()).step_by(2).map(pair).collect()
}

#[test]
fn answers_of_swift() {
    let recorded = include_str!("recorded.txt");
    assert!(recorded.lines().count() > 90);
    for line in recorded.lines() {
        let (input, answer) = line.split_once(' ').expect("an input and an answer");
        assert_eq!(common::answers(&bytes(input)).expect("framed"), format!("{answer}\n"), "{input}");
    }
}

#[test]
fn copied_files_do_not_change_directory_or_web_link_handling() {
    let data = b"copy\nfile:///tmp/a%20b\nfile:///tmp/dir/\nfile:///tmp/b%2Fc\nhttps://example.org/a";
    let links = telegram_clipboard_links::links(data, "x-special/gnome-copied-files");
    assert_eq!(links.files, ["file:///tmp/a%20b", "file:///tmp/dir/"]);
    assert_eq!(links.web, ["https://example.org/a"]);
}

#[test]
fn long_lines_and_lists() {
    let marks = "\u{301}".repeat(1_000_000);
    for start in ["file:///", "http://h.io/", "http://", "http://\u{e9}", "file:///a%2f"] {
        let line = format!("{start}{marks}");
        telegram_clipboard_links::links(line.as_bytes(), "text/uri-list");
    }
    let list = "file:///a\n".repeat(200_000);
    let found = telegram_clipboard_links::links(list.as_bytes(), "text/uri-list");
    assert_eq!(found.files.len(), 200_000);
    assert_eq!(telegram_clipboard_links::contents(&found).len(), 2);
}

#[test]
fn browser_titles_stay_out_of_the_list_but_must_be_valid_utf16() {
    let source = "\u{feff}\u{feff}https://a.org/1\r\nНазвание 😀\nhttps://b.org/2\n\nhttps://c.org/3\0ignored";
    let data: Vec<_> = source.encode_utf16().flat_map(u16::to_le_bytes).collect();
    let read = |bytes| telegram_clipboard_links::links(bytes, "text/x-moz-url").web;
    assert_eq!(read(&data), ["https://a.org/1", "https://b.org/2", "https://c.org/3"]);
    let mut bytes: Vec<_> = "https://a.org/1\n".encode_utf16().flat_map(u16::to_le_bytes).collect();
    bytes.extend_from_slice(&0xd800u16.to_le_bytes());
    assert!(read(&bytes).is_empty());
}

#[test]
fn gnome_copy_contains_only_files_with_no_trailing_newline() {
    use telegram_clipboard_links::{Links, contents};
    for paths in [vec!["file:///a"], vec!["file:///b", "file:///a%20b", "file:///я"]] {
        let selection = Links {
            files: paths.iter().map(|s| s.to_string()).collect(),
            web: vec!["https://example.org".into()],
        };
        let formats = contents(&selection);
        assert_eq!(formats[1].0, "x-special/gnome-copied-files");
        assert_eq!(formats[1].1, format!("copy\n{}", paths.join("\n")).as_bytes());
        assert!(formats[0].1.ends_with(b"https://example.org\r\n"));
    }
}
