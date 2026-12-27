use telegram_proxy_rules::*;

fn endpoint(host: &str, port: u16) -> Endpoint {
    Endpoint { host: host.to_owned(), port }
}

#[test]
fn a_list_of_the_environment_and_of_windows_is_read() {
    let target = Target { scheme: "https", host: "Api.Example.com.", port: Some(443) };
    assert_eq!(bypasses(target, "localhost, .example.com", Style::Environment), Ok(true));
    assert_eq!(bypasses(target, "example.com:80", Style::Environment), Ok(false));
    assert_eq!(bypasses(target, "*.example.com;<local>", Style::Windows), Ok(true));
    let inside = Target { scheme: "http", host: "10.1.2.3", port: Some(80) };
    assert_eq!(bypasses(inside, "10.0.0.0/8", Style::Environment), Ok(true));
}

#[test]
fn a_proxy_string_gives_the_first_usable_proxy() {
    let parsed = parse_proxy_string("http=a:8080;https=b", "https");
    assert_eq!(parsed, Ok(Resolution::Http(endpoint("b", 80))));
    assert_eq!(parse_proxy_string("socks=[::1]:9", "https"), Ok(Resolution::Socks5(endpoint("::1", 9))));
    assert_eq!(parse_proxy_string("SOCKS4 a:1", "https"), Ok(Resolution::Unavailable));
    assert_eq!(parse_proxy_string("DIRECT", "https"), Ok(Resolution::Direct));
}

#[test]
fn long_and_non_ascii_texts_are_refused() {
    let longest = "a".repeat(MAX_TEXT_BYTES);
    let longer = "a".repeat(MAX_TEXT_BYTES + 1);
    let host = "a".repeat(MAX_HOST_BYTES);
    let target = Target { scheme: "http", host: &host, port: None };
    assert_eq!(bypasses(target, &longest, Style::Windows), Ok(false));
    assert_eq!(bypasses(target, &longer, Style::Windows), Err(Refused));
    let too_long = format!("{host}a");
    assert_eq!(bypasses(Target { host: &too_long, ..target }, "a", Style::Windows), Err(Refused));
    assert_eq!(bypasses(Target { host: "пример.рф", ..target }, "a", Style::Environment), Err(Refused));
    assert!(parse_proxy_string(&longest, "http").is_ok());
    assert_eq!(parse_proxy_string(&longer, "http"), Err(Refused));
    assert_eq!(socks_endpoint("é", false), Err(Refused));
    assert_eq!(bypasses(Target { host: "a\r\nb", ..target }, "a?b", Style::Windows), Err(Refused));
    assert_eq!(http_endpoint(&longer, false), Err(Refused));
    assert_eq!(strip_user_info(&longer), Err(Refused));
}

#[test]
fn the_slowest_pattern_ends() {
    let host = "a".repeat(MAX_HOST_BYTES);
    let list = format!("*{}b;", "a".repeat(512)).repeat(60);
    let target = Target { scheme: "http", host: &host, port: None };
    assert_eq!(bypasses(target, &list, Style::Windows), Ok(false));
}
