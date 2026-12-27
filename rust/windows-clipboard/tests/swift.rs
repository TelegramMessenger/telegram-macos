use telegram_windows_clipboard::*;

#[test]
fn text_units_and_line_endings() {
    assert_eq!(
        encode_unicode("A\r\0\n🙂\rB\n"),
        [65, 0, 13, 0, 10, 0, 61, 216, 66, 222, 13, 0, 10, 0, 66, 0, 13, 0, 10, 0, 0, 0]
    );
    assert_eq!(decode_unicode(&[255, 254, 13, 0, 10, 0, 0, 216, 65, 0, 0, 0, 66, 0]).as_deref(), Some("\n�A"));
    assert_eq!(decode_unicode(&[65, 0, 66]).as_deref(), Some("A"));
    assert_eq!(decode_ansi(b"\xef\xbb\xbfA\r\nB\rC\0\xff").as_deref(), Some("A\nB\nC"));
    assert_eq!(decode_ansi(&[255]), None);
}

#[test]
fn fragment_offsets_count_bytes() {
    let html = "Version:0.9\r\nStartHTML:0000000105\r\nEndHTML:0000000177\r\nStartFragment:0000000139\r\nEndFragment:0000000143\r\n<html><body>\r\n<!--StartFragment-->🙂<!--EndFragment-->\r\n</body></html>";
    assert_eq!(encode_html("🙂\0"), html.as_bytes());
    assert_eq!(decode_html(html.as_bytes()), Some("🙂"));
    assert_eq!(decode_html(html.replace("StartFragment:", "OtherFragment:").as_bytes()), Some("🙂"));
    assert_eq!(decode_html(b"Version:0.9\nStartHTML:99999\nEndHTML:0"), None);
    assert_eq!(decode_html(b"<b>x</b>\0\0"), Some("<b>x</b>"));
    assert_eq!(decode_html(b"\xef\xbb\xbfA"), Some(if cfg!(target_vendor = "apple") { "\u{feff}A" } else { "A" }));
}

#[test]
fn local_and_shared_paths() {
    let paths = [r"C:\a", r"c:\A", r"\\server\share\b", r"D:\NUL.txt", r"\\s\pipe\a", "relative"];
    let data = encode_files(paths).unwrap();
    assert_eq!(decode_files(&data), [paths[0], paths[2]]);
    assert_eq!(normalize_path(r"\\?\UNC\s\share\a\", true).as_deref(), Some(r"\\s\share\a"));
    assert_eq!(normalize_path(r"C:\", true).as_deref(), Some(r"C:\"));
    let greek = encode_files([r"C:\ΣΣ", r"C:\Σσ", r"C:\Σς"]).unwrap();
    assert_eq!(decode_files(&greek), [r"C:\ΣΣ", r"C:\Σς"]);
    let mut narrow = vec![0; 20];
    narrow[0] = 20;
    narrow.extend_from_slice(b"C:\\a\0D:\\unfinished");
    assert_eq!(decode_files(&narrow), [r"C:\a"]);
}

#[test]
fn limits() {
    let text = vec![0; MAX_TEXT_BYTES + 1];
    for data in [&text[..MAX_TEXT_BYTES], &text[..]] {
        assert_eq!(decode_unicode(data).is_some(), data.len() == MAX_TEXT_BYTES);
        assert_eq!(decode_ansi(data).is_some(), data.len() == MAX_TEXT_BYTES);
    }
    let mut html = vec![b'a'; MAX_TEXT_BYTES + 1];
    assert!(decode_html(&html).is_none());
    html.pop();
    assert!(decode_html(&html).is_some());
    let paths: Vec<_> = (0..=MAX_FILES).map(|i| format!("C:\\{i}")).collect();
    let data = encode_files(paths.iter().map(String::as_str)).unwrap();
    assert_eq!(decode_files(&data), paths[..MAX_FILES]);
    let mut full = vec![0; MAX_PAYLOAD_BYTES + 1];
    full[..data.len()].copy_from_slice(&data);
    assert!(decode_files(&full).is_empty());
    assert_eq!(decode_files(&full[..MAX_PAYLOAD_BYTES]).len(), MAX_FILES);
    let path = format!("C:\\{}", "x".repeat(32765));
    assert!(!valid_path(&path));
    assert!(valid_path(&path[..32767]));
}

#[test]
fn text_across_blocks() {
    for n in 0..=32 {
        let start = "a".repeat(n);
        let text = format!("{start}🙂\r\0\n🙂{start}");
        let bytes = encode_unicode(&text);
        let expected =
            format!("{start}🙂\r\n🙂{start}\0").encode_utf16().flat_map(u16::to_le_bytes).collect::<Vec<_>>();
        assert_eq!(bytes, expected);
        assert_eq!(decode_unicode(&bytes), Some(format!("{start}🙂\n🙂{start}")));
    }
}
