#![forbid(unsafe_code)]

use telegram_clipboard_links::links;

#[test]
fn web_queries_and_file_restrictions_are_independent() {
    let data = b"https://example.org/a%2Fb?open=1#c\nfile:///tmp/a?b\nfile:///tmp/a%2Fb\nFiLe:///tmp/a";
    let found = links(data, "text/uri-list");
    assert_eq!(found.files, ["file:///tmp/a"]);
    assert_eq!(found.web, ["https://example.org/a%2Fb?open=1#c"]);
}
