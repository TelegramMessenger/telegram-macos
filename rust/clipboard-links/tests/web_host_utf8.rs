#![forbid(unsafe_code)]

use telegram_clipboard_links::{links, web_url};

fn check(uri: &str, url: Option<&str>) {
    assert_eq!(web_url(uri).as_deref(), url, "{uri}");
    assert_eq!(links(format!("{uri}\r\n").as_bytes(), "text/uri-list").web, Vec::from_iter(url), "{uri}");
    let browser: Vec<_> = format!("{uri}\nTitle\n").encode_utf16().flat_map(u16::to_le_bytes).collect();
    assert_eq!(links(&browser, "text/x-moz-url").web, Vec::from_iter(url), "{uri}");
}

#[test]
fn a_web_host_written_in_utf8_is_kept() {
    for escapes in ["%EF%BF%BD", "%ef%bf%bd%C3%A9", "%C2%A0", "%ED%9F%BF", "%F4%8F%BF%BF", "%00", "%41"] {
        for uri in [
            format!("http://a{escapes}b.com/p"),
            format!("https://u:p@{escapes}:80/p?q#f"),
            format!("http://[::1%25{escapes}]/p"),
            format!("https://u:p@[fe80::1%25e{escapes}n]:80/p?q#f"),
        ] {
            check(&uri, Some(&uri));
        }
    }
}

#[test]
fn a_web_host_not_written_in_utf8_is_refused() {
    for escapes in ["%A0", "%a9", "%EF%BF%BD%A9", "%C3a%A9", "%EF%BF", "%C0%80", "%ED%A0%80", "%F4%90%80%80", "%FF"] {
        check(&format!("http://a{escapes}b.com/p"), None);
        check(&format!("https://u:p@{escapes}:80/p?q#f"), None);
        check(&format!("http://[::1%25{escapes}]/p"), None);
        check(&format!("https://u:p@[fe80::1%25e{escapes}n]:80/p?q#f"), None);
    }
}

#[test]
fn only_the_written_host_has_to_be_utf8() {
    for (uri, url) in [
        ("http://[::1%A0]/p", Some("http://[::1%25A0]/p")),
        ("http://[::1%25%A0!]/p", Some("http://[::1%2525%25A0%21]/p")),
        ("http://u%A0@h.io/%A0?%A0#%A0", Some("http://u%A0@h.io/%A0?%A0#%A0")),
        ("http://a\u{fffd}b.com/p", None),
    ] {
        check(uri, url);
    }
}
