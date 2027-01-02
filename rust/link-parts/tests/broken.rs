use telegram_link_parts::{Options, Query, encode_link, encode_query, outside_address, scheme_link, web_link};

#[rustfmt::skip]
const PIECES: [&str; 72] = [
    "tg://", "tg:", "resolve", "bg", "passport", "proxy", "openmessage", "privatepost", "sendgrams", "stake", "settings",
    "login", "oauth", "stars_topup", "newbot", "msg_url", "joinchat", "durov", "share", "c", "s", "iv", "1", "-1",
    "2147483648", "99999999999999999999", "1h2m3s", "1:30", "domain", "phone", "option", "t", "slug", "bg_color",
    "rotation", "gradient", "color", "amount", "to", "text", "start", "startapp", "attach", "post", "thread", "secret",
    "ff00ff~00ff00", "?", "?", "&", "&", "=", "=", "=", "/", "/", "%", "%D0", "%BF", "%EF%BB%BF", "#", "+", "-", "_",
    "@", ".", "\u{301}", "\u{600}", "\u{FEFF}", "🇺🇦", "İ", "\0",
];

struct Random(u64);

impl Random {
    fn below(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        usize::try_from(self.0 % limit as u64).unwrap()
    }
}

fn read(whole: &str) {
    for bits in 0..8 {
        let options = Options { has_context: bits & 1 != 0, has_open_info: bits & 2 != 0, has_source: bits & 4 != 0 };
        for start in whole.char_indices().map(|(at, _)| at).take(3).chain([whole.len()]) {
            web_link(whole, start, options).as_ref().map(encode_link);
        }
        scheme_link(whole, options).as_ref().map(encode_link);
    }
    outside_address(whole);
    for is_form in [false, true] {
        encode_query(&Query::read(whole, is_form));
    }
}

#[test]
fn private_topic_links_keep_the_requested_comment() {
    use telegram_link_parts::Link;
    let options = Options { has_context: true, has_open_info: true, has_source: false };
    let web = "https://t.me/c/123?topic=5&comment=7";
    let scheme = "tg://privatepost?channel=123&topic=5&comment=7";
    let expected = Some(Link::Comments { name: "_private_123".into(), thread: 5, comment: Some(7) });
    assert_eq!(web_link(web, "https://t.me/".len(), options), expected);
    assert_eq!(scheme_link(scheme, options), expected);
}

#[test]
fn no_address_stops_the_reader() {
    let mut random = Random(7);
    for _ in 0..8_000 {
        let count = random.below(14);
        read(&(0..count).map(|_| PIECES[random.below(PIECES.len())]).collect::<String>());
    }
}

#[test]
fn a_very_long_address_is_read() {
    for piece in PIECES {
        read(&format!("tg://resolve?domain={}", piece.repeat(500)));
        read(&format!("durov/{}", piece.repeat(500)));
    }
}
