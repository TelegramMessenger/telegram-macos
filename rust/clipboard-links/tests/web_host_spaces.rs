#![forbid(unsafe_code)]

use telegram_clipboard_links::{links, web_url};

#[test]
fn every_escape_after_an_address_in_brackets_is_escaped_again() {
    for (uri, url) in [
        ("http://[::1%C2%A0]/p", "http://[::1%25C2%25A0]/p"),
        ("https://[::1%E3%80%80]:80/p?q#f", "https://[::1%25E3%2580%2580]:80/p?q#f"),
        ("http://[fe80::1%e2%80%83en0]/", "http://[fe80::1%25e2%2580%2583en0]/"),
        ("http://[::1%20%20]/p", "http://[::1%2520%2520]/p"),
        ("http://[::1%09%25]/p", "http://[::1%2509%2525]/p"),
    ] {
        assert_eq!(web_url(uri).as_deref(), Some(url), "{uri}");
        assert_eq!(links(format!("{uri}\r\n").as_bytes(), "text/uri-list").web, [url], "{uri}");
    }
}

#[test]
fn other_spaces_in_a_web_host_are_read_as_by_swift() {
    for (uri, url) in [
        ("http://[::1%20]/p", Some("http://[::1%2520]/p")),
        ("http://[::1%25%C2%A0]/p", Some("http://[::1%25%C2%A0]/p")),
        ("http://[::1%25e\u{a0}n]/p", Some("http://[::1%2525e%C2%A0n]/p")),
        ("http://[::1\u{a0}]/p", None),
        ("http://a%C2%A0b.com/p", Some("http://a%C2%A0b.com/p")),
        ("http://a\u{a0}b.com/p", Some("http://a b.com/p")),
        ("http://a\u{1680}b.com/p", None),
        ("http://a b.com/p", None),
    ] {
        assert_eq!(web_url(uri).as_deref(), url, "{uri}");
        assert_eq!(links(uri.as_bytes(), "text/uri-list").web, Vec::from_iter(url), "{uri}");
    }
}
