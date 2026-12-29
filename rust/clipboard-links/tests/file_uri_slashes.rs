#![forbid(unsafe_code)]

use telegram_clipboard_links::{file_url, links};

#[test]
fn a_file_path_of_only_slashes_is_the_root() {
    for (uri, directory) in [
        ("file:/", "file:///"),
        ("file:////", "file:////"),
        ("file://///", "file://///"),
        ("file:////////", "file:////////"),
        ("FILE://LocalHost//", "file:////"),
    ] {
        assert_eq!(file_url(uri, false).as_deref(), Some("file:///"), "{uri}");
        assert_eq!(file_url(uri, true).as_deref(), Some(directory), "{uri}");
    }
}

#[test]
fn dot_folders_and_leading_slashes_stay_as_written() {
    for (uri, file, directory) in [
        ("file:///tmp/.", "file:///tmp/.", "file:///tmp/./"),
        ("file:///tmp/..", "file:///tmp/..", "file:///tmp/../"),
        ("file:///tmp/../", "file:///tmp/..", "file:///tmp/../"),
        ("file:////tmp/a", "file:////tmp/a", "file:////tmp/a/"),
        ("file://localhost//tmp/a//", "file:////tmp/a", "file:////tmp/a//"),
    ] {
        assert_eq!(file_url(uri, false).as_deref(), Some(file), "{uri}");
        assert_eq!(file_url(uri, true).as_deref(), Some(directory), "{uri}");
    }
    let list = "file:///tmp/.\nfile:///tmp/..\r\nfile:////tmp/a\nfile:////\n";
    let files = links(list.as_bytes(), "text/uri-list").files;
    assert_eq!(files, ["file:///tmp/.", "file:///tmp/..", "file:////tmp/a", "file:////"]);
}
