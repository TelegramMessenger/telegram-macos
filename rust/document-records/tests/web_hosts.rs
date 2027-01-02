use telegram_document_records::web_host;

fn hex(text: &str) -> String {
    let bytes = (0..text.len() / 2).map(|at| u8::from_str_radix(&text[2 * at..2 * at + 2], 16).unwrap()).collect();
    String::from_utf8(bytes).unwrap()
}

#[test]
fn a_web_host_is_the_one_foundation_names() {
    let mut differences = Vec::new();
    let mut named = 0;
    for line in include_str!("foundation-hosts.txt").lines() {
        let (written, answer) = line.split_once(' ').unwrap();
        let (written, foundation) = (hex(written), answer.strip_prefix('=').map(hex));
        let ours = web_host(&written);
        named += usize::from(ours.is_some());
        if ours != foundation {
            differences.push(format!("{written:?} {foundation:?} {ours:?}"));
        }
    }
    assert!(named > 60, "{named}");
    assert_eq!(differences, [""; 0], "{}", differences.join("\n"));
}

#[test]
fn the_cases_swift_checked() {
    for (link, host) in [
        ("https://www.example.org/a", Some("example.org")),
        ("https://WWW.example.org/a", Some("example.org")),
        ("HTTP://WwW.Example.Org/a", Some("Example.Org")),
        ("https://www2.example.org/a", Some("www2.example.org")),
        ("file:///tmp/a", None),
    ] {
        assert_eq!(web_host(link).as_deref(), host, "{link}");
    }
}
