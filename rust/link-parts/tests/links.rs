use telegram_link_parts::{Action, Link, Named, Options, Query, SendGrams, scheme_link, web_link};

const ALL: Options = Options { has_context: true, has_open_info: true, has_source: false };

fn web(path: &str) -> Option<Link> {
    let whole = format!("https://t.me/{path}");
    web_link(&whole, whole.len() - path.len(), ALL)
}

fn chat(name: &str, post: Option<i32>, action: Option<Action>) -> Option<Link> {
    Some(Link::Resolved { name: name.into(), post, opens_profile: false, action })
}

#[test]
fn a_web_link_names_its_target() {
    let webapp = Action::WebApp { app: "app".into(), command: Some("a b".into()) };
    for (path, link) in [
        ("durov/12", chat("durov", Some(12), None)),
        ("durov/12?t=1m5s", chat("durov", Some(12), Some(Action::OpenMedia(65)))),
        ("durov/app?StartApp=a%20b", chat("durov", None, Some(webapp))),
        ("durov/5/12", Some(Link::Topic { name: "durov".into(), thread: 5, comment: Some(12) })),
        ("nft/Star-1", Some(Link::Named(Named::Nft, "Star-1".into()))),
        ("sendgrams/stake", Some(Link::SendGrams(SendGrams::Staking))),
    ] {
        assert_eq!(web(path), link, "{path}");
    }
}

#[test]
fn a_scheme_link_names_its_target() {
    for (address, link) in [
        ("tg://addemoji?set=Cats", Some(Link::Stickers { set: "Cats".into(), is_emoji: true })),
        ("tg://user?id=42", Some(Link::Peer { peer: 42, is_group: false, message: None, opens_chat: false })),
        ("tg://resolve?domain=durov&post=7", chat("durov", Some(7), None)),
        ("tg://ton", Some(Link::Stars { is_ton: true })),
    ] {
        assert_eq!(scheme_link(address, ALL), link, "{address}");
    }
}

#[test]
fn a_query_keeps_broken_percent_codes() {
    let query = Query::read("a?B=%zz+%20&c&d=%D0%BF+x", true);
    let pair = |name: &str, value: &str| (name.to_owned(), value.to_owned());
    assert_eq!(query.values, [pair("b", "%zz %20"), pair("d", "п x")]);
    assert_eq!(query.flags, ["c"]);
}
