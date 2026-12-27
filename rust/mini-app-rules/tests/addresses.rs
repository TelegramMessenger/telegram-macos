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
}
