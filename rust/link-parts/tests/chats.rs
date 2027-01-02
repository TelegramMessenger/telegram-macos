use telegram_link_parts::{
    Action, Address, Link, Named, Options, Query, scheme_link, telegram_address, web_link, without_subdomain,
};

const ALL: Options = Options { has_context: true, has_open_info: true, has_source: false };
const LIMITED: [Options; 3] = [
    Options { has_context: false, has_open_info: false, has_source: false },
    Options { has_context: true, has_open_info: false, has_source: false },
    Options { has_context: false, has_open_info: true, has_source: false },
];

fn web_with(path: &str, options: Options) -> Option<Link> {
    let whole = format!("https://t.me/{path}");
    web_link(&whole, whole.len() - path.len(), options)
}

fn web(path: &str) -> Option<Link> {
    web_with(path, ALL)
}

fn tg(address: &str) -> Option<Link> {
    scheme_link(&format!("tg://{address}"), ALL)
}

fn site(host: &str, rest: &str) -> Option<Link> {
    let link = format!("https://{host}{rest}");
    let moved = without_subdomain(&link, Some(host), true)?;
    web(moved.strip_prefix("https://t.me/")?)
}

fn resolved(name: &str, post: Option<i32>, opens_profile: bool, action: Option<Action>) -> Option<Link> {
    Some(Link::Resolved { name: name.into(), post, opens_profile, action })
}

fn chat(name: &str, action: Action) -> Option<Link> {
    resolved(name, None, false, Some(action))
}

fn peer(name: &str) -> Option<Link> {
    resolved(name, None, false, None)
}

fn post(name: &str, post: i32, action: Option<Action>) -> Option<Link> {
    resolved(name, Some(post), false, action)
}

fn profile(name: &str) -> Option<Link> {
    resolved(name, None, true, None)
}

fn named(kind: Named, value: &str) -> Option<Link> {
    Some(Link::Named(kind, value.into()))
}

fn comments(name: &str, thread: i32, comment: i32) -> Option<Link> {
    Some(Link::Comments { name: name.into(), thread, comment: Some(comment) })
}

fn topic(name: &str, thread: i32, comment: Option<i32>) -> Option<Link> {
    Some(Link::Topic { name: name.into(), thread, comment })
}

fn attach(bot: &str, start: Option<&str>, choices: Option<&str>) -> Action {
    Action::AttachBot { bot: bot.into(), start: start.map(Into::into), choices: choices.map(Into::into) }
}

fn app(name: &str, command: Option<&str>) -> Action {
    Action::WebApp { app: name.into(), command: command.map(Into::into) }
}

fn start(parameter: &str) -> Action {
    Action::Start { parameter: parameter.into(), is_automatic: false }
}

fn draft(text: &str) -> Action {
    Action::Draft(text.into())
}

fn album(number: i32, is_gifts: bool) -> Action {
    Action::Album { number, is_gifts }
}

fn paid(name: &str, token: &str) -> Option<Link> {
    Some(Link::PaidToken { name: name.into(), token: token.into() })
}

fn stickers(set: &str, is_emoji: bool) -> Option<Link> {
    Some(Link::Stickers { set: set.into(), is_emoji })
}

fn share(url: &str, text: Option<&str>) -> Option<Link> {
    Some(Link::Share { url: url.into(), text: text.map(Into::into) })
}

#[test]
fn a_trailing_slash_keeps_the_target() {
    assert_eq!(web("+AbCdEf/"), named(Named::JoinChat, "AbCdEf"));
    assert_eq!(web("+1112223333/"), peer("1112223333"));
    assert_eq!(web("alice/42/"), post("alice", 42, None));
    assert_eq!(web("c/123/45/"), post("_private_123", 45, None));
    assert_eq!(web("joinchat/abc/"), named(Named::JoinChat, "abc"));
    assert_eq!(web("$bill/"), named(Named::Invoice, "bill"));
    assert_eq!(web("invoice/bill/"), named(Named::Invoice, "bill"));
    for end in ["/", "/?utm_source=site"] {
        assert_eq!(web(&format!("addstickers/cats{end}")), stickers("cats", false), "{end}");
        assert_eq!(web(&format!("addemoji/cats{end}")), stickers("cats", true), "{end}");
        assert_eq!(web(&format!("setlanguage/en{end}")), named(Named::Localization, "en"), "{end}");
        assert_eq!(web(&format!("boost/alice{end}")), named(Named::Boost, "alice"), "{end}");
    }
}

#[test]
fn a_wallpaper_link_with_a_trailing_slash_keeps_its_slug() {
    let slug = "abcdefghijklmnopqrstuvwxyz1234";
    let link = web(&format!("bg/{slug}/?mode=blur"));
    let Some(Link::Wallpaper(wallpaper)) = link else { panic!("{link:?}") };
    assert_eq!(wallpaper.slug.as_deref(), Some(slug));
    assert!(wallpaper.is_blurred);
}

#[test]
fn a_bot_invitation_path_with_a_foreign_name_opens_nothing() {
    for path in ["/botinvite/a/b", "/botinvite/a%2Fb", "/botinvite/@Some_Bot"] {
        let address = Address { scheme: Some("https"), host: Some("t.me"), path, is_bare: true, items: Vec::new() };
        assert_eq!(address.link(ALL, true), Some(Link::Nothing), "{path}");
    }
}

#[test]
fn an_invoice_link_may_have_its_sign_encoded() {
    assert_eq!(web("%24abc"), named(Named::Invoice, "abc"));
    assert_eq!(web("%24abc/"), named(Named::Invoice, "abc"));
}

#[test]
fn a_subdomain_names_the_chat() {
    assert_eq!(site("alice.t.me", "/42"), post("alice", 42, None));
    assert_eq!(site("alice.t.me", ""), peer("alice"));
    assert_eq!(site("somebot.t.me", "?start=ref"), chat("somebot", start("ref")));
    assert_eq!(site("alice.t.me", "/?start=abc"), chat("alice", start("abc")));
    assert_eq!(site("alice.t.me", "/?album=4"), chat("alice", album(4, false)));
    assert_eq!(site("www.t.me", "/alice/42"), post("alice", 42, None));
    assert_eq!(site("www.t.me", "/alice?start=abc"), chat("alice", start("abc")));
    assert_eq!(site("webmaster.t.me", ""), peer("webmaster"));
    for (host, rest) in [("web.t.me", "/k/"), ("k.t.me", "/"), ("a.t.me", "?start=1"), ("auth.t.me", "/page")] {
        assert_eq!(without_subdomain(&format!("https://{host}{rest}"), Some(host), true), None, "{host}");
    }
}

#[test]
fn a_free_message_link_keeps_its_token() {
    for (token, text) in [("AAAA", "AAAA"), ("AbC_123-xy", "AbC_123-xy"), ("AbC%2B123%3D", "AbC+123=")] {
        assert_eq!(web(&format!("user?free={token}")), paid("user", text));
        assert_eq!(web(&format!("+1112223333?free={token}")), paid("1112223333", text));
        assert_eq!(tg(&format!("resolve?domain=user&free={token}")), paid("user", text));
        assert_eq!(tg(&format!("resolve?username=user&free={token}")), paid("user", text));
        assert_eq!(tg(&format!("resolve?phone=1112223333&free={token}")), paid("1112223333", text));
    }
}

#[test]
fn a_free_message_link_needs_a_token_a_name_and_navigation() {
    for query in ["free", "free="] {
        assert_eq!(web(&format!("user?{query}")), peer("user"));
        assert_eq!(web(&format!("+1112223333?{query}")), peer("1112223333"));
        assert_eq!(tg(&format!("resolve?domain=user&{query}")), peer("user"));
        assert_eq!(tg(&format!("resolve?phone=1112223333&{query}")), peer("1112223333"));
    }
    for options in LIMITED {
        assert_eq!(web_with("user?free=AAAA", options), None);
        assert_eq!(web_with("+1112223333?free=AAAA", options), None);
        for query in ["username=user", "domain=user", "phone=1112223333"] {
            let address = format!("tg://resolve?{query}&free=AAAA");
            assert_eq!(scheme_link(&address, options), Some(Link::Nothing), "{address}");
        }
    }
    assert_eq!(tg("resolve?free=AAAA"), Some(Link::Nothing));
}

#[test]
fn a_draft_that_starts_with_a_mention_gets_a_space() {
    for (text, sent) in
        [("@gif%20cat", " @gif cat"), ("%40gif%20cat", " @gif cat"), ("%20@gif", " @gif"), ("hi%20@bob", "hi @bob")]
    {
        assert_eq!(tg(&format!("resolve?domain=alice&text={text}")), chat("alice", draft(sent)));
        assert_eq!(tg(&format!("resolve?phone=1112223333&text={text}")), chat("1112223333", draft(sent)));
        assert_eq!(web(&format!("alice?text={text}")), chat("alice", draft(sent)));
        assert_eq!(web(&format!("+1112223333?text={text}")), chat("1112223333", draft(sent)));
    }
}

#[test]
fn a_contact_link_with_a_slash_after_its_token_is_not_a_mini_app() {
    let contact = |free: Option<&str>| Some(Link::Contact { token: "A_b-1".into(), free: free.map(str::to_owned) });
    assert_eq!(web("contact/A_b-1/"), contact(None));
    assert_eq!(web("contact/A_b-1/?free=1"), contact(Some("1")));
    assert_eq!(web("contact/A_b-1/?free="), contact(None));
}

#[test]
fn an_attach_link_opens_the_named_bot() {
    let with_foo = attach("bot", Some("foo"), Some("bot"));
    assert_eq!(web("alice?attach=bot&startattach=foo"), chat("alice", with_foo.clone()));
    assert_eq!(tg("resolve?domain=alice&attach=bot&startattach=foo"), chat("alice", with_foo.clone()));
    assert_eq!(web("+1112223333?attach=bot&startattach=foo"), chat("1112223333", with_foo));
    assert_eq!(web("alice?attach=bot&startattach"), chat("alice", attach("bot", None, Some("bot"))));
    for (query, start) in [("attach=bot&startattach=x", Some("x")), ("text=hi&attach=bot", None)] {
        let expected = chat("1112223333", attach("bot", start, Some("bot")));
        assert_eq!(web(&format!("+1112223333?{query}")), expected, "{query}");
        assert_eq!(tg(&format!("resolve?phone=+1112223333&{query}")), expected, "{query}");
    }
}

#[test]
fn a_chat_query_names_its_action() {
    let users = Some("users+bots");
    for (path, action) in [
        ("alice?album=4", album(4, false)),
        ("alice?collection=5", album(5, true)),
        ("alice/?start=abc", start("abc")),
        ("alice?startapp", app("", None)),
        ("alice?startapp=foo", app("", Some("foo"))),
        ("alice?startattach=foo&choose=users+bots", attach("alice", Some("foo"), users)),
        ("alice?startattach", attach("alice", None, None)),
        ("alice?text=hi%20there", draft("hi there")),
        ("alice?direct", Action::Direct),
        ("alice/app/extra?startapp=x", app("app", Some("x"))),
    ] {
        assert_eq!(web(path), chat("alice", action), "{path}");
    }
    for (query, action) in [
        ("album=3", album(3, false)),
        ("collection=4", album(4, true)),
        ("appname=my&startapp=cmd", app("my", Some("cmd"))),
        ("startattach=p", attach("alice", Some("p"), None)),
        ("startattach", attach("alice", None, None)),
        ("startattach&choose=users+bots", attach("alice", None, users)),
    ] {
        assert_eq!(tg(&format!("resolve?domain=alice&{query}")), chat("alice", action), "{query}");
    }
}

#[test]
fn a_message_share_link_shares_its_address() {
    for start in ["msg/url?", "msg/url/?"] {
        let path = format!("{start}url=https%3A%2F%2Fexample.com&text=two+words");
        assert_eq!(web(&path), share("https://example.com", Some("two words")), "{path}");
    }
    assert_eq!(web("share?url=https%3A%2F%2Fexample.com"), share("https://example.com", None));
    assert_eq!(web("msg"), peer("msg"));
    assert_eq!(web("msg/42"), post("msg", 42, None));
}

#[test]
fn a_share_link_may_carry_only_a_text() {
    for query in ["text=Hello+world%21", "url=&text=Hello+world%21"] {
        let expected = share("", Some("Hello world!"));
        assert_eq!(web(&format!("share/url?{query}")), expected, "{query}");
        assert_eq!(web(&format!("share?{query}")), expected, "{query}");
        assert_eq!(tg(&format!("msg_url?{query}")), expected, "{query}");
    }
    assert_eq!(web("share/url?text="), Some(Link::External { confirms: false }));
    assert_eq!(tg("msg_url?text="), Some(Link::Nothing));
}

#[test]
fn a_share_link_decodes_its_values_once() {
    let query = "url=https%3A%2F%2Fexample.org%2Fa%2Bb&text=C%2B%2B+100%25+%252B";
    let expected = share("https://example.org/a+b", Some("C++ 100% %2B"));
    let raw = share("example.org/100%", Some("100% sure"));
    assert_eq!(web(&format!("share/url?{query}")), expected);
    assert_eq!(tg(&format!("msg_url?{query}")), expected);
    assert_eq!(web("share/url?url=example.org/100%&text=100%+sure"), raw);
    assert_eq!(tg("msg_url?url=example.org/100%&text=100%+sure"), raw);
    assert_eq!(Query::read("tg://resolve?domain=a+b", false).values, [("domain".into(), "a+b".into())]);
}

#[test]
fn a_phone_link_may_have_its_plus_turned_into_an_encoded_space() {
    assert_eq!(web("%2012345678901"), peer("12345678901"));
    assert_eq!(web("%2012345678901/"), peer("12345678901"));
    assert_eq!(web("%20AbCdEf"), named(Named::JoinChat, "AbCdEf"));
}

#[test]
fn a_web_login_link_carries_its_code() {
    for path in ["login/12345", "login/12345/", "login/12345?a=b"] {
        assert_eq!(web(path), named(Named::LoginCode, "12345"), "{path}");
    }
    assert_eq!(web("login"), peer("login"));
}

#[test]
fn marks_in_a_query_do_not_change_the_target() {
    for text in ["24/7", "Why?"] {
        assert_eq!(web(&format!("alice?text={text}")), chat("alice", draft(text)));
    }
    assert_eq!(web("alice/42?x=a/b"), post("alice", 42, None));
    assert_eq!(web("c/123/42?x=a/b?"), post("_private_123", 42, None));
}

#[test]
fn other_parameters_do_not_change_the_target() {
    for query in ["", "?utm_source=site", "?fbclid=a/b", "?single&x=1#top", "#top"] {
        for (path, link) in [
            ("joinchat/abc", named(Named::JoinChat, "abc")),
            ("addstickers/cats", stickers("cats", false)),
            ("addemoji/cats", stickers("cats", true)),
            ("setlanguage/en", named(Named::Localization, "en")),
            ("boost/alice", named(Named::Boost, "alice")),
            ("alice", peer("alice")),
            ("alice/42", post("alice", 42, None)),
        ] {
            assert_eq!(web(&format!("{path}{query}")), link, "{path}{query}");
        }
    }
    for query in ["x=1", "x=a/b"] {
        assert_eq!(web(&format!("boost?c=123&{query}")), named(Named::Boost, "_private_123"), "{query}");
        assert_eq!(web(&format!("boost/?c=123&{query}")), named(Named::Boost, "_private_123"), "/?{query}");
    }
    assert_eq!(web("boost/?c=123"), named(Named::Boost, "_private_123"));
    assert_eq!(web("boost/"), peer("boost"));
    let shared = share("https://example.com/#part", Some("Hi"));
    assert_eq!(web("share/url?url=https://example.com/#part&text=Hi"), shared);
}

#[test]
fn flags_work_next_to_other_parameters() {
    for (path, action) in [
        ("alice?startapp&mode=compact", app("", None)),
        ("alice?mode=compact&startapp", app("", None)),
        ("alice?videochat&x=1", Action::VoiceChat(None)),
        ("alice?videochat&text=hi", draft("hi")),
        ("alice?direct&x=1", Action::Direct),
    ] {
        assert_eq!(web(path), chat("alice", action), "{path}");
    }
    let boost = named(Named::Boost, "alice");
    assert_eq!(web("alice?boost&x=1"), boost);
    assert_eq!(web("alice?x&boost"), boost);
    assert_eq!(tg("resolve?domain=alice&boost"), boost);
    for query in ["?boost&single", "?single&boost", "?x&y&boost"] {
        assert_eq!(web(&format!("c/123{query}")), named(Named::Boost, "_private_123"), "{query}");
    }
    let opened = resolved("alice", None, true, Some(draft("hi")));
    assert_eq!(web("alice?text=hi&profile"), opened);
    assert_eq!(web("alice?profile&text=hi"), opened);
    assert_eq!(web("alice?Profile"), profile("alice"));
    assert_eq!(web("profile"), peer("profile"));
    assert_eq!(web("profile/42"), post("profile", 42, None));
    for name in ["direct", "livestream", "startattach", "startapp"] {
        assert_eq!(web(name), peer(name), "{name}");
    }
}

#[test]
fn a_flag_with_an_empty_value_is_still_a_flag() {
    for rest in ["", "=", "=&utm_source=site"] {
        for (flag, expected) in [
            ("direct", chat("alice", Action::Direct)),
            ("profile", profile("alice")),
            ("boost", named(Named::Boost, "alice")),
        ] {
            assert_eq!(web(&format!("alice?{flag}{rest}")), expected, "{flag}{rest}");
            assert_eq!(tg(&format!("resolve?domain=alice&{flag}{rest}")), expected, "{flag}{rest}");
        }
        assert_eq!(web(&format!("c/123?boost{rest}")), named(Named::Boost, "_private_123"), "{rest}");
    }
    assert_eq!(web("alice?text=profile"), chat("alice", draft("profile")));
}

#[test]
fn starting_a_bot_comes_before_a_draft_in_any_order() {
    for index in 0..32 {
        for query in ["start=abc&text=hi", "text=hi&start=abc"] {
            assert_eq!(tg(&format!("resolve?domain=alice&{query}&x{index}=1")), chat("alice", start("abc")));
            assert_eq!(web(&format!("alice?{query}&x{index}=1")), chat("alice", start("abc")));
        }
    }
}

#[test]
fn a_message_link_keeps_its_poll_option() {
    for query in ["option=AQ", "option=AQ&t=90"] {
        let option = Some(Action::PollOption(vec![1]));
        assert_eq!(tg(&format!("resolve?domain=alice&post=42&{query}")), post("alice", 42, option.clone()));
        assert_eq!(tg(&format!("privatepost?channel=123&post=42&{query}")), post("_private_123", 42, option));
    }
    assert_eq!(tg("resolve?domain=alice&option=AQ"), peer("alice"));
    assert_eq!(web("c/123?option=AQ"), Some(Link::Resolved { name: "_private_123".into(), post: None, opens_profile: false, action: None }));
    assert_eq!(web("c/123/0?option=AQ"), post("_private_123", 0, None));
    let bytes = Some(Action::PollOption(vec![0xfb, 0xff, 0xbf]));
    assert_eq!(web("alice/42?option=-_-_"), post("alice", 42, bytes.clone()));
    assert_eq!(web("alice/42?option=%2B/%2B/"), post("alice", 42, bytes.clone()));
    assert_eq!(web("c/123/42?option=-_-_"), post("_private_123", 42, bytes.clone()));
    assert_eq!(tg("resolve?domain=alice&post=42&option=-_-_"), post("alice", 42, bytes));
    assert_eq!(web("c/123/42?option=AQ"), post("_private_123", 42, Some(Action::PollOption(vec![1]))));
}

#[test]
fn a_message_link_keeps_its_media_time() {
    let seek = |seconds| Some(Action::OpenMedia(seconds));
    assert_eq!(web("c/123/42?t=10%3A23"), post("_private_123", 42, seek(623)));
    assert_eq!(tg("privatepost?channel=123&post=42&t=90"), post("_private_123", 42, seek(90)));
    assert_eq!(tg("resolve?domain=alice&t=90"), peer("alice"));
    assert_eq!(web("c/123?t=30"), Some(Link::Resolved { name: "_private_123".into(), post: None, opens_profile: false, action: None }));
    assert_eq!(web("c/123/0?t=30"), post("_private_123", 0, None));
    assert_eq!(web("c/123/-5?t=30"), post("_private_123", -5, None));
    assert_eq!(tg("resolve?domain=alice&post=42&t=oops"), post("alice", 42, None));
    assert_eq!(tg("resolve?domain=alice&post=42&t=10:23&start=abc"), post("alice", 42, Some(start("abc"))));
    assert_eq!(web("alice/42?t=10:23"), post("alice", 42, seek(623)));
    assert_eq!(tg("resolve?domain=alice&post=42&t=10:23"), post("alice", 42, seek(623)));
    assert_eq!(tg("privatepost?channel=123&post=42&t=10m23s"), post("_private_123", 42, seek(623)));
    assert_eq!(web("alice/42?t=0:0"), post("alice", 42, seek(0)));
    assert_eq!(web("alice/42?t=35791394:07"), post("alice", 42, seek(i32::MAX)));
    assert_eq!(web("x/1?t=596523h14m7s"), post("x", 1, seek(i32::MAX)));
    assert_eq!(web("x/1?t=596523h"), post("x", 1, seek(2_147_482_800)));
}

#[test]
fn a_time_out_of_range_is_ignored() {
    for time in [
        "35791394:08",
        "1:234",
        "1:",
        ":10",
        "-1",
        "",
        "oops",
        "99999999999999999999",
        "3000000000000000h",
        "153722867280912931m",
        "9223372036854775807s",
        "2562047788015215h1000000m",
        "99999999999999999999h",
        "596524h",
        "596523h14m8s",
        "3000000000",
    ] {
        assert_eq!(web(&format!("x/1?t={time}")), post("x", 1, None), "{time}");
        assert_eq!(web(&format!("c/123/42?t={time}")), post("_private_123", 42, None), "{time}");
    }
}

#[test]
fn a_comment_link_to_a_private_channel_opens_the_comment() {
    assert_eq!(web("c/123/42?comment=7"), comments("_private_123", 42, 7));
    assert_eq!(tg("privatepost?channel=123&post=42&comment=7"), comments("_private_123", 42, 7));
    assert_eq!(web("c/123?comment=7"), peer("_private_123"));
}

#[test]
fn a_name_that_starts_with_a_command_is_a_name() {
    for command in [
        "addtheme",
        "invoice",
        "addlist",
        "giftcode",
        "m",
        "nft",
        "call",
        "auction",
        "addstyle",
        "joinchat",
        "addstickers",
        "addemoji",
        "setlanguage",
        "bg",
        "newbot",
        "confirmphone",
        "socks",
        "proxy",
        "boost",
        "sendgrams",
        "c",
        "s",
        "iv",
    ] {
        for name in [format!("{command}clicks"), format!("{command}_news")] {
            assert_eq!(web(&format!("{name}/734")), post(&name, 734, None));
            assert_eq!(web(&format!("{name}/734?single")), post(&name, 734, None));
            assert_eq!(web(&name), peer(&name));
        }
    }
    assert_eq!(web("boosty/123"), post("boosty", 123, None));
    assert_eq!(web("boostchannel/45"), post("boostchannel", 45, None));
    assert_eq!(web("boost_news/7?single"), post("boost_news", 7, None));
    let proxy = "?server=example.org&port=1080&secret=01010101010101010101010101010101";
    let phone = "?phone=123&hash=abc";
    for (name, query) in [("socks_news", proxy), ("proxy_news", proxy), ("confirmphone_news", phone)] {
        assert_eq!(web(&format!("{name}{query}")), peer(name));
        assert_eq!(web(&format!("{name}/42{query}")), post(name, 42, None));
    }
}

#[test]
fn a_scheme_link_ignores_its_fragment() {
    assert_eq!(tg("resolve?domain=alice#top"), peer("alice"));
    assert_eq!(tg("resolve?domain=alice&start=abc#top"), chat("alice", start("abc")));
    assert_eq!(tg("settings#top"), Some(Link::Settings(telegram_link_parts::Settings::General)));
    let shared = share("https://example.com/#part", Some("Hi"));
    assert_eq!(tg("msg_url?url=https://example.com/#part&text=Hi"), shared);
    assert_eq!(telegram_address("tg:resolve?domain=alice"), "tg://resolve?domain=alice");
}

#[test]
fn every_name_of_a_share_link_shares_its_address() {
    let shared = share("https://example.com/#part", Some("two words"));
    for name in ["msg_url", "msg", "share"] {
        let query = "url=https://example.com/#part&text=two+words";
        assert_eq!(tg(&format!("{name}?{query}")), shared, "{name}");
        assert_eq!(tg(&format!("{name}/?{query}")), shared, "{name}");
        assert_eq!(tg(name), Some(Link::Nothing), "{name}");
    }
    for name in ["msgs", "shared"] {
        assert_eq!(tg(&format!("{name}?url=a.example")), named(Named::UnsupportedScheme, name));
    }
}

#[test]
fn malformed_and_repeated_values_keep_their_answer() {
    assert_eq!(tg("resolve?domain=first&domain=last"), peer("last"));
    assert_eq!(tg("resolve?domain=alice&text=hello%2520world"), chat("alice", draft("hello world")));
    assert_eq!(tg("resolve?domain=alice&post=invalid"), post("alice", 0, None));
    assert_eq!(tg("stars_topup?balance=invalid&purpose=test"), Some(Link::Nothing));
}

#[test]
fn a_web_path_without_a_target_leaves_the_app() {
    let outside = |confirms| Some(Link::External { confirms });
    for path in ["bg/", "addtheme/a/b", "invoice/a/b", "addlist/a/b", "iv", "s/alice", "iv?url=https://example.com"] {
        assert_eq!(web(path), outside(false), "{path}");
    }
    assert_eq!(web(""), outside(true));
    assert_eq!(web_with("bg/ff0000", LIMITED[0]), outside(false));
}

#[test]
fn a_web_query_names_a_thread_a_story_or_an_invitation() {
    let invite = |start, rights: &str, is_channel| {
        Some(Link::InviteBot { name: "alice".into(), start, rights: Some(rights.into()), is_channel })
    };
    let added = Some(Action::Start { parameter: "p".into(), is_automatic: true });
    let private = "_private_123";
    let seek = Some(Action::OpenMedia(30));
    for (path, link) in [
        ("alice?startgroup=p&admin=ban", invite(added, "ban", false)),
        ("alice?startchannel&admin=post", invite(None, "post", true)),
        ("alice?profile", profile("alice")),
        ("+1234567890?profile", profile("1234567890")),
        ("%20abc", named(Named::JoinChat, "abc")),
        ("alice?boost", named(Named::Boost, "alice")),
        ("alice?story=7", Some(Link::Story { name: "alice".into(), story: 7 })),
        ("alice?topic=5", topic("alice", 5, None)),
        ("c/123?boost", named(Named::Boost, private)),
        ("c/123", peer(private)),
        ("c/123/42?thread=10", comments(private, 10, 42)),
        ("c/123/42?topic=10", topic(private, 10, Some(42))),
        ("alice/42?thread=10", comments("alice", 10, 42)),
        ("alice/42?topic=10", topic("alice", 10, Some(42))),
        ("alice/10/42", topic("alice", 10, Some(42))),
        ("alice/10/42?t=30", post("alice", 42, seek.clone())),
        ("c/123/42?topic=10&t=30", post(private, 42, seek)),
        ("alice/profile", resolved("alice", None, true, Some(app("profile", None)))),
    ] {
        assert_eq!(web(path), link, "{path}");
    }
}

#[test]
fn a_link_to_a_live_story_opens_its_chat() {
    for story in ["live", "Live", "", "0"] {
        assert_eq!(tg(&format!("resolve?domain=alice&story={story}")), peer("alice"), "{story}");
        assert_eq!(web(&format!("alice?story={story}")), peer("alice"), "{story}");
    }
    assert_eq!(web("alice/s/live"), peer("alice"));
}

#[test]
fn a_bare_plus_is_not_a_phone_number() {
    for path in ["+", "+/", "%2B", "%2b"] {
        assert_eq!(web(path), peer(path.trim_end_matches('/')), "{path}");
    }
    assert_eq!(web("+?free=TOKEN"), Some(Link::PaidToken { name: "+".into(), token: "TOKEN".into() }));
}

#[test]
fn a_scheme_query_names_a_thread_a_story_or_an_invitation() {
    let private = "_private_123";
    let invite = Some(Link::InviteBot {
        name: "alice".into(),
        start: Some(start("p")),
        rights: Some("r".into()),
        is_channel: false,
    });
    for (address, link) in [
        ("resolve?domain=alice&post=42&topic=10&t=30", post("alice", 42, Some(Action::OpenMedia(30)))),
        ("privatepost?channel=123&post=42&topic=10&option=AQ", post(private, 42, Some(Action::PollOption(vec![1])))),
        ("resolve?domain=oauth&startapp=tok", named(Named::OAuth, "tok")),
        ("resolve?domain=addtheme", named(Named::Theme, "")),
        ("resolve?domain=alice&post=42&comment=7", comments("alice", 42, 7)),
        ("resolve?domain=alice&post=42&thread=10", comments("alice", 10, 42)),
        ("resolve?domain=alice&topic=5&comment=7", comments("alice", 5, 7)),
        ("resolve?domain=alice&post=42&topic=10", topic("alice", 10, Some(42))),
        ("resolve?domain=alice&topic=5", topic("alice", 5, None)),
        ("resolve?domain=alice&story=9", Some(Link::Story { name: "alice".into(), story: 9 })),
        ("resolve?domain=alice&profile", profile("alice")),
        ("resolve?phone=12345&profile", profile("12345")),
        ("resolve?domain=alice&startgroup=p&admin=r", invite),
        ("privatepost?channel=123&post=42&thread=10", comments(private, 10, 42)),
        ("privatepost?channel=123&post=42&topic=10", topic(private, 10, Some(42))),
        ("privatepost?channel=123&profile", profile(private)),
        ("addtheme?slug=night", named(Named::Theme, "night")),
        ("boost?domain=alice", named(Named::Boost, "alice")),
        ("grams", Some(Link::Stars { is_ton: true })),
        ("addstyle?slug=s", named(Named::AddStyle, "s")),
        ("addstickers?set=s", stickers("s", false)),
    ] {
        assert_eq!(tg(address), link, "{address}");
    }
}
