mod common;

fn bytes(hex: &str) -> Vec<u8> {
    let pair = |place| u8::from_str_radix(&hex[place..place + 2], 16).expect("hex");
    (0..hex.len()).step_by(2).map(pair).collect()
}

#[test]
fn directory_separator_is_kept_for_plain_and_unicode_paths() {
    use telegram_clipboard_links::links;
    let input = "file:///tmp/photos/\r\nfile:///tmp/one\nfile:///tmp/é/\r\n";
    assert_eq!(
        links(input.as_bytes(), "text/uri-list").files,
        ["file:///tmp/photos/", "file:///tmp/one", "file:///tmp/%C3%A9/"]
    );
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
fn a_quoted_browser_offer_reads_only_the_utf16_url() {
    use telegram_clipboard_links::links;

    let bytes: Vec<_> = "https://example.org/a\nTitle\n".encode_utf16().flat_map(u16::to_le_bytes).collect();
    for kind in [" \"Text/X-Moz-URL\"\t", "text/\u{b}x-moz-url", "text/\u{a0}x-moz-url"] {
        assert_eq!(links(&bytes, kind).web, ["https://example.org/a"]);
    }
    assert!(links(&bytes, "text/x-moz-url-data").web.is_empty());
}

#[test]
fn copied_files_do_not_change_directory_or_web_link_handling() {
    let data = b"copy\nfile:///tmp/a%20b\nfile:///tmp/dir/\nfile:///tmp/b%2Fc\nhttps://example.org/a";
    let links = telegram_clipboard_links::links(data, "x-special/gnome-copied-files");
    assert_eq!(links.files, ["file:///tmp/a%20b", "file:///tmp/dir/"]);
    assert_eq!(links.web, ["https://example.org/a"]);
}

#[test]
fn web_and_local_paths_escape_unicode_bytes_in_uppercase() {
    use telegram_clipboard_links::{file_url, web_url};

    let web = web_url("https://example.org/Я а%2f?x=é#ß").unwrap();
    assert_eq!(web, "https://example.org/%D0%AF%20%D0%B0%2f?x=%C3%A9#%C3%9F");
    assert_eq!(file_url("file:///tmp/Я%20а", false).unwrap(), "file:///tmp/%D0%AF%20%D0%B0");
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
