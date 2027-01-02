use loom_mini_app_rules::{json, media, rules, security};

#[test]
fn a_name_in_another_script_is_written_in_its_network_form() {
    let origin = security::origin_of("https://ПРИМЕР.рф/path");
    assert_eq!(origin.as_deref(), Some("https://xn--e1afmkfd.xn--p1ai"));
    assert!(media::is_allowed("https://ПРИМЕР.рф/a b.jpg"));
}

#[test]
fn characters_outside_an_address_are_percent_encoded() {
    let link = rules::telegram_link("/a|b?c=[d]", "https://t.me/");
    assert_eq!(link.as_deref(), Some("https://t.me/a%7Cb?c=%5Bd%5D"));
}

#[test]
fn an_address_needs_https_and_a_public_host() {
    assert!(media::is_allowed("https://cdn.example.com/a.jpg"));
    assert!(!media::is_allowed("http://cdn.example.com/a.jpg"));
    assert!(!media::is_allowed("https://localhost/a.jpg"));
    assert!(!media::is_allowed("https://name:secret@example.com/a.jpg"));
}

#[test]
fn an_open_link_keeps_its_text_and_names_its_scheme() {
    let payload = json::object(br#"{"url":" HTTPS://Example.com/x ","try_instant_view":true}"#);
    let link = rules::open_link(payload.as_ref()).unwrap();
    assert_eq!((link.url, link.scheme.as_str(), link.try_instant_view), ("HTTPS://Example.com/x", "https", true));
}

#[test]
fn a_backslash_counts_whatever_follows_it() {
    for next in ['\u{200d}', '\u{93e}', 'a'] {
        assert!(!media::is_allowed(&format!("https://example.com/\\{next}")));
        assert_eq!(rules::telegram_link(&format!("/a\\{next}"), "https://t.me/"), None);
        assert_eq!(rules::sanitize_download_file_name(&format!("a\\{next}")), None);
        assert_eq!(rules::sanitize_download_file_name(&format!("a/{next}")), None);
    }
}

#[test]
fn a_zero_byte_in_a_host_stays_escaped() {
    let origin = security::origin_of("https://%00.com/a");
    assert_eq!(origin.as_deref(), Some("https://%00.com"));
}

#[test]
fn an_escape_stays_beside_a_sign_that_has_to_be_encoded() {
    let link = rules::telegram_link("/a%20[b]?c=%20d%", "https://t.me/");
    assert_eq!(link.as_deref(), Some("https://t.me/a%20%5Bb%5D?c=%20d%25"));
}

#[test]
fn only_the_www_counterpart_is_trusted() {
    let site = |scheme, host, port| security::Site { scheme: Some(scheme), host: Some(host), port };
    let same = security::is_www_counterpart;
    assert!(same(site("https", "bot.example", None), site("HTTPS", "WWW.Bot.example", Some(443))));
    assert!(same(site("http", "www.bot.example", Some(443)), site("https", "bot.example", None)));
    assert!(same(site("https", "bot.example", Some(8443)), site("https", "www.bot.example", Some(8443))));
    assert!(!same(site("http", "bot.example", None), site("https", "www.bot.example", None)));
    assert!(!same(site("https", "bot.example", None), site("http", "www.bot.example", None)));
    assert!(!same(site("https", "bot.example", None), site("https", "bot.example", None)));
    assert!(!same(site("https", "bot.example", None), site("https", "www.www.bot.example", None)));
    assert!(!same(site("https", "bot.example", None), site("https", "www.x@bot.example", None)));
    assert!(!same(site("https", "", None), site("https", "www.", None)));
    assert!(!same(
        site("https", "bot.example", None),
        security::Site { scheme: Some("https"), host: None, port: None }
    ));
    for (launch, target) in [
        ("https://bot.example/app", "http://bot.example/app"),
        ("https://bot.example/app", "http://www.bot.example/app"),
        ("https://bot.example/r?to=evil", "https://evil.example/"),
        ("https://bot.github.io/", "https://github.io/"),
        ("https://example.co.uk/", "https://co.uk/"),
        ("https://bucket.s3.amazonaws.com/", "https://s3.amazonaws.com/"),
        ("https://example.com/", "https://evil.example.com/"),
        ("https://app.example.com/", "https://login.example.com/"),
        ("https://example.com/", "https://www.example.com:8443/"),
        ("https://example.com/", "https://www.www.example.com/"),
        ("https://example.com/", "https://wwwexample.com/"),
        ("https://example.com/", "https://notexample.com/"),
        ("https://bot.example:8443/", "https://bot.example/"),
    ] {
        let parts = |address: &'static str| {
            let (scheme, rest) = address.split_once("://").unwrap();
            let authority = rest.split('/').next().unwrap();
            let (host, port) =
                authority.split_once(':').map_or((authority, None), |(host, port)| (host, port.parse().ok()));
            security::Site { scheme: Some(scheme), host: Some(host), port }
        };
        assert!(!same(parts(launch), parts(target)), "{launch} {target}");
    }
}

#[test]
fn public_https_media() {
    for url in [
        "https://cdn.example.com/file.png",
        "https://files.example.org:8443/My%20report.pdf?X-Amz-Credential=key%2F20260101%2Faws4_request&name=a%26b%3Dc",
        "https://files.example.org/hello world.png",
        "https://sub-1.cdn-2.example.co.uk/video.mp4",
        "https://8.8.8.8/image.jpg",
        "https://172.15.0.1/a",
        "https://172.32.0.1/a",
        "https://100.63.255.255/a",
        "https://100.128.0.1/a",
        "https://[2606:4700:4700::1111]/a",
        "https://[2001:4860:4860::8888]/a",
        "https://[::ffff:8.8.8.8]/a",
        "https://[64:ff9b::8.8.8.8]/a",
    ] {
        assert!(media::is_allowed(url), "{url:?}");
    }
}

#[test]
fn unsafe_or_private_media() {
    for url in [
        "",
        "http://cdn.example.com/a",
        "file:///etc/passwd",
        "javascript:alert(1)",
        "data:text/plain,a",
        "https://user:pass@cdn.example.com/a",
        "https://cdn.example.com/a\n",
        "https://cdn.example.com/a\u{00}",
        "https://evil.com\\@127.0.0.1/a",
        "https://intranet/a",
        "https://-bad.example.com/a",
        "https://bad-.example.com/a",
        "https://example.com../a",
        "https://example.123/a",
        "https://0.0.0.0/a",
        "https://10.0.0.1/a",
        "https://127.0.0.1/a",
        "https://169.254.169.254/a",
        "https://172.16.0.1/a",
        "https://172.31.255.255/a",
        "https://192.168.1.1/a",
        "https://100.64.0.1/a",
        "https://100.127.255.255/a",
        "https://224.0.0.1/a",
        "https://255.255.255.255/a",
        "https://0177.0.0.1/a",
        "https://2130706433/a",
        "https://0x7f.0.0.1/a",
        "https://0x7f000001/a",
        "https://127.1/a",
        "https://8.8.8.08/a",
        "https://localhost/a",
        "https://localhost./a",
        "https://api.localhost/a",
        "https://api.localhost./a",
        "https://printer.local/a",
        "https://printer.local./a",
        "https://[::]/a",
        "https://[::1]/a",
        "https://[0:0:0:0:0:0:0:1]/a",
        "https://[fe80::1]/a",
        "https://[fc00::1]/a",
        "https://[fd12:3456::1]/a",
        "https://[ff02::1]/a",
        "https://[::ffff:127.0.0.1]/a",
        "https://[::ffff:7f00:1]/a",
        "https://[::ffff:10.0.0.1]/a",
        "https://[::127.0.0.1]/a",
        "https://[::ffff:0:127.0.0.1]/a",
        "https://[64:ff9b::127.0.0.1]/a",
        "https://[64:ff9b::192.168.0.1]/a",
        "https://[fe80::1%25en0]/a",
        "https://[:::]/a",
        "https://[1::2::3]/a",
        "https://[2001:db8:1:2:3:4:5:6::]/a",
        "https://[127.0.0.1::]/a",
    ] {
        assert!(!media::is_allowed(url), "{url:?}");
    }
}

#[test]
fn ipv6_hosts_require_a_complete_address() {
    assert_eq!(
        media::parse_ipv6("2606:4700:4700::1111"),
        Some([0x26, 6, 0x47, 0, 0x47, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x11, 0x11])
    );
    assert_eq!(
        media::parse_ipv6("0:0:0:0:0:ffff:127.0.0.1"),
        Some([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 127, 0, 0, 1])
    );
    for host in [":1", "1:", "12345::1", "1:2:3:4:5:6:7:8:9"] {
        assert_eq!(media::parse_ipv6(host), None, "{host}");
    }
}
