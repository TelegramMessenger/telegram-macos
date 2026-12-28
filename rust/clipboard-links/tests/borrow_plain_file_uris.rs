#![forbid(unsafe_code)]

use telegram_clipboard_links::links;

#[test]
fn plain_and_escaped_paths_in_one_selection() {
    let list = "file:///tmp/one.txt\nfile:///tmp/a%20b\nfile:///tmp/50%25\nfile:///tmp/bad%";
    let paths = links(list.as_bytes(), "text/uri-list").files;
    assert_eq!(paths, ["file:///tmp/one.txt", "file:///tmp/a%20b", "file:///tmp/50%25"]);
}
