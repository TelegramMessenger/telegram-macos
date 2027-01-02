use telegram_plugin_rules::context::{Context, Fields};
use telegram_plugin_rules::document::{self, Declarations, Denial, Profile};
use telegram_plugin_rules::overlay::{self, Emitter, Refusal, Value};
use telegram_plugin_rules::{links, payments, updates};

#[test]
fn payment_checks_in_order_without_converting_the_amount() {
    use payments::{Invoice, Refusal::*, verify};
    let mut invoice = Invoice { bot_id: -1, currency: "USD", amount: i64::MIN, recurring: true };
    assert_eq!(verify(None, None), Err(NoInvoice));
    assert_eq!(verify(Some(&invoice), None), Err(NoInvoice));
    invoice.amount = i64::MAX;
    assert_eq!(verify(Some(&invoice), Some(0)), Err(UnknownBot));
    assert_eq!(verify(Some(&invoice), Some(1)), Err(OtherBot));
    assert_eq!(verify(Some(&invoice), Some(-1)), Err(NotStars));
    invoice.currency = "XTR";
    assert_eq!(verify(Some(&invoice), Some(-1)), Err(Recurring));
    invoice.recurring = false;
    assert_eq!(verify(Some(&invoice), Some(-1)), Ok(()));
}

#[test]
fn only_invoice_destinations() {
    use payments::{LinkError::*, slug};
    for prefix in ["tg://invoice?slug=", "t.me/$", "https://TELEGRAM.me/invoice/", "telegram.dog/$"] {
        assert_eq!(slug(&format!("{prefix}a_B-0")), Ok("a_B-0"));
        assert_eq!(slug(&format!("{prefix}{}", "a".repeat(129))), Err(Invalid));
    }
    for link in [
        "https://t.me:443/$a",
        "tg://invoice/?slug=a",
        "https://t.me/$a#",
        "t.me/$a?",
        "user@t.me/$a",
        "t.me/$a/b",
        "tg://invoice?slug=a&slug=b",
    ] {
        assert_eq!(slug(link), Err(Invalid));
    }
    for link in ["tg://invoice?slug=a%2Db", "t.me/$x́", "t.me:/$a"] {
        assert_eq!(slug(link), Err(NeedsUrlComponents));
    }
}

#[test]
fn context_hides_message_fields_independently_of_peer() {
    let overlay = Context::Overlay { screen: true, payload: true };
    assert_eq!(overlay.fields(true, true, false), Fields { peer: true, screen: true, ..Fields::default() });
    assert!(overlay.fields(false, false, true).payload);
    let panel = Context::Panel { message: true, payload: true };
    assert_eq!(panel.fields(true, false, false), Fields { payload: true, ..Fields::default() });
    let event = |batch, authorized| Context::Event { message: true, new_message: true, batch, authorized };
    assert_eq!(event(17, true).fields(true, false, true).batch_count, 16);
    assert_eq!(event(0, true).fields(false, false, true).batch_count, 1);
    assert_eq!(event(1, false).fields(false, false, true), Fields { message: true, ..Fields::default() });
    assert_eq!(Context::NewMessage.fields(true, true, false).batch_count, 0);
    assert_eq!(Context::NewMessage.fields(true, false, true).batch_count, 1);
    let text = "a".repeat(1023) + "👩‍💻x";
    assert_eq!(Context::Link(&text).fields(false, false, false).text, Some(text.trim_end_matches('x')));
}

#[test]
fn document_profiles_and_permissions() {
    use Profile::*;
    assert_eq!(document::profiles(true, true, true), (Overlay, Some(Background)));
    assert_eq!(document::profiles(true, false, false), (Overlay, None));
    assert_eq!(document::profiles(false, false, false), (Plugin, None));
    assert_eq!(document::assets(true, true, &["audio"]), Err(Denial::Permission("assets.3d")));
    assert_eq!(document::assets(true, true, &["assets.3d"]), Err(Denial::Permission("audio")));
    let d = Declarations { bot: true, socket: true, page: true, ..Declarations::default() };
    let check = |name: &str, profile, grants: &[&str]| d.authorize(name, profile, grants, || Err(None));
    for (name, permission) in [
        ("plugin.copyText", "clipboard"),
        ("plugin.share", "share"),
        ("plugin.snapshot", "share"),
        ("plugin.scheduledNotifications", "notifications"),
        ("plugin.authorizeMuteSchedule", "chats.mute.scheduled"),
        ("store.get", "store"),
        ("plugin.openPage", "ui.page"),
        ("bot.call", "bot.call"),
        ("plugin.pay", "payments"),
        ("plugin.openChat", "messages.read"),
        ("plugin.currentChat", "chats.read"),
    ] {
        assert!(check(name, Plugin, &[]).is_err());
        assert_eq!(check(name, Plugin, &[permission]), Ok(()));
    }
    for (name, error) in [
        ("plugin.openURL", Denial::Link),
        ("network.get", Denial::Network),
        ("plugin.openModal", Denial::Extension("modal")),
        ("plugin.overlay", Denial::Extension("overlay")),
        ("plugin.setBadge", Denial::Extension("chatListBadge")),
        ("telegram.write", Denial::Write),
        ("store.́get", Denial::NotAscii),
    ] {
        assert_eq!(check(name, Plugin, &["ui.modal"]), Err(error));
    }
    assert_eq!(check("socket.send", Overlay, &[]), Err(Denial::Foreground));
    assert_eq!(check("socket.send", Plugin, &[]), Ok(()));
    assert_eq!(Declarations::default().authorize("socket.send", Background, &[], || Ok(())), Err(Denial::Socket));
    assert_eq!(
        Declarations::default().authorize("plugin.pay", Plugin, &["payments"], || Ok(())),
        Err(Denial::Bot("payments"))
    );
}

#[test]
fn overlay_order_and_inheritance() {
    use Value::*;
    assert_eq!(overlay::load(&[("birthRate", Number(-0.))]).unwrap().to_bits(), (-0.0f64).to_bits());
    let invalid = Emitter { fields: None, particle_image: Some(None), repeated: false };
    assert_eq!(overlay::validate(&[invalid], 0, 0), Err(Refusal::Literal));
    let image = Emitter { fields: Some(&[]), particle_image: Some(None), repeated: false };
    assert_eq!(overlay::validate(&[image], 0, 0), Err(Refusal::Image));
    let many = [const { Emitter { fields: Some(&[]), particle_image: None, repeated: false } }; 5];
    assert_eq!(overlay::validate(&many, 0, 0), Err(Refusal::Emitters));
    let bad = [None];
    assert_eq!(overlay::load(&[("cells", Cells(&bad))]), Err(Refusal::Cell));
    assert_eq!(overlay::load(&[("cells", Cells(&[]))]), Err(Refusal::Cells));
    assert_eq!(overlay::load(&[("size", Number(f64::NAN))]), Err(Refusal::Number("size", 48)));
    assert_eq!(overlay::load(&[("duration", Number(1.))]), Err(Refusal::Unsupported("duration")));
    assert_eq!(overlay::load(&[("image", Text("", None))]), Err(Refusal::Symbol));
    assert_eq!(overlay::load(&[("color", Other)]), Err(Refusal::Text("color")));
    assert_eq!(overlay::load(&[("x", Number(0.)), ("x", Number(1.))]), Err(Refusal::Malformed));
    let cell = [("birthRate", Text("20", Some(20.))), ("image", Text("star.fill", None))];
    let cells = [Some(cell.as_slice()), Some(&[])];
    let fields = [("cells", Cells(&cells)), ("lifetime", Number(10.)), ("birthRate", Number(30.))];
    assert_eq!(overlay::load(&fields), Ok(500.));
    let mut e = Emitter { fields: Some(&fields), particle_image: Some(Some("")), repeated: false };
    assert_eq!(overlay::validate(std::slice::from_ref(&e), 2, 1), Ok(()));
    e.repeated = true;
    assert_eq!(overlay::validate(std::slice::from_ref(&e), 2, 1), Err(Refusal::Repeated));
    assert_eq!(overlay::validate(std::slice::from_ref(&e), 2, 2), Err(Refusal::Scenes));
    assert_eq!(overlay::validate(std::slice::from_ref(&e), 3, 2), Err(Refusal::Shaders));
    let over = [("birthRate", Number(50.05)), ("lifetime", Number(10.))];
    e.fields = Some(&over);
    assert_eq!(overlay::validate(&[e], 3, 2), Err(Refusal::Particles(501)));
}

#[test]
fn root_walk_stops_at_repeats_and_bad_indices() {
    let node = |children| overlay::Node { wrapper_children: children };
    assert_eq!(overlay::roots(&[node(Some(&[1, 2])), node(None), node(Some(&[0]))], 0), [0, 2]);
    assert_eq!(overlay::roots(&[node(Some(&[1, -1])), node(None)], 0), [0]);
}

#[test]
fn links_and_update_hosts() {
    let grants = ["links:*", "links:t.me", "links:telegram"];
    assert_eq!(links::grant("https", Some("T.ME"), &grants), Ok(Some("links:telegram")));
    assert_eq!(links::grant("https", Some("T.ME"), &grants[..2]), Ok(Some("links:t.me")));
    assert_eq!(links::grant("tg", Some("resolve"), &grants[..2]), Ok(None));
    assert_eq!(links::grant("https", Some("x.com"), &grants), Ok(Some("links:*")));
    assert_eq!(links::grant("https", Some("é.org"), &grants), Err(links::NotAscii));
    for (host, ok) in [("test.org", true), ("a.local", false), ("a.123", false), ("a-.org", false)] {
        assert_eq!(links::external(&format!("https://{host}"), "https", host, false, false, false), Ok(ok));
    }
    assert_eq!(links::external("tg://plugin", "tg", "plugin", false, false, false), Ok(false));
    let host = "objects.githubusercontent.com";
    assert!(updates::allowed_host("https", host, host, Some(443), false, false));
    assert!(!updates::allowed_host("https", host, host, Some(444), false, false));
    assert!(!updates::allowed_host("https", host, "objects%2egithubusercontent.com", None, false, false));
}

#[test]
fn engine_limits_and_first_overrun() {
    use telegram_plugin_rules::limits::{Admission, Budget, Counts, overrun};
    let small = Budget::engine([1, 7, 99]);
    let large = Budget::engine([1, 8, 0]);
    assert_eq!(large.resources().model_clips, 64);
    let files = [("assets/movie", 1 << 20), ("signature.json", 100000), ("b", 70000), ("a", 90000)];
    assert_eq!(small.admit(&files), Err(Admission::Source { path: "a", bytes: 90000, fits_doubled: true }));
    assert_eq!(large.admit(&files), Ok(()));
    assert_eq!(small.admit(&[("a", 9 << 20)]), Err(Admission::Package { total: 9 << 20, fits_doubled: true }));
    assert_eq!(large.admit(&[("assets/🫠", 1)]), Err(Admission::NotAscii));
    assert_eq!(large.admit(&[("a", usize::MAX), ("b", 1)]), Err(Admission::Overflow));
    let counts = Counts { nodes: 1025, actions: 1025, ..Counts::default() };
    let error = overrun([1, 7, 0], &counts).unwrap();
    assert_eq!(error.resource, "nodes");
    assert!(!error.fits_doubled);
}

#[test]
fn link_and_command_prefixes_keep_the_last_character_whole() {
    fn check(text: &str, expected: &str) {
        for context in [Context::Link(text), Context::Command(text)] {
            assert_eq!(context.fields(false, false, false).text, Some(expected));
        }
    }

    check("", "");
    let short = "é".repeat(512);
    check(&short, &short);
    let ascii = "x".repeat(1024);
    check(&ascii, &ascii);
    check(&format!("{ascii}z"), &ascii);
    for last in ["e\u{301}", "1\u{fe0f}\u{20e3}", "\r\n", "🇳🇱"] {
        let prefix = "x".repeat(1023) + last;
        check(&format!("{prefix}z"), &prefix);
    }
    let prefix = String::from("\r\n") + &"x".repeat(1023);
    check(&format!("{prefix}z"), &prefix);
}

#[test]
fn update_source_repository_and_folder() {
    let repo = updates::repository("https://github.com/example/plugins").unwrap();
    assert_eq!(repo, updates::Repository { owner: "example", name: "plugins" });
    for invalid in [
        "http://github.com/example/plugins",
        "https://gitlab.com/example/plugins",
        "https://github.com/example",
        "https://github.com/example/plugins/",
        "https://github.com/example/plugins.git",
        "https://github.com/-example/plugins",
        "https://github.com/example/plugins?x=1",
        "https://github.com/example/../plugins",
        "https://user@github.com/example/plugins",
        "https://github.com:8443/example/plugins",
        "https://github.com/exa mple/plugins",
    ] {
        assert_eq!(updates::repository(invalid), None, "{invalid}");
    }
    assert!(updates::folder("plugins/terminal"));
    for path in ["../x", "a//b", "/a", "a/", "a/./b", "a b", "a/a/a/a/a/a/a/a/a"] {
        assert!(!updates::folder(path), "{path}");
    }
}

#[test]
fn update_source_release_assets_match_the_repository() {
    let repo = updates::repository("https://github.com/example/plugins").unwrap();
    for url in [
        "https://github.com/example/plugins/releases/download/v1.0.1/x-1.0.1.loomplugin",
        "https://github.com/Example/Plugins/releases/download/v1/x.loomplugin",
    ] {
        assert!(updates::release_asset(url, Some(&repo)), "{url}");
    }
    for url in [
        "https://github.com/other/plugins/releases/download/v1/x.loomplugin",
        "https://github.com/example/plugins/releases/download/v1/x.zip",
        "https://github.com/example/plugins/releases/download/v1/x.loomplugin?token=1",
        "https://github.com/example/plugins/releases/download/../x.loomplugin",
        "https://github.com/example/plugins/raw/main/x.loomplugin",
        "http://github.com/example/plugins/releases/download/v1/x.loomplugin",
        "https://evil.example/example/plugins/releases/download/v1/x.loomplugin",
        "file:///tmp/x.loomplugin",
    ] {
        assert!(!updates::release_asset(url, Some(&repo)), "{url}");
    }
}
