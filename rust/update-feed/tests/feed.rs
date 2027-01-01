use telegram_update_feed::{Error, encode, parse};

fn text(text: &str) -> Result<Vec<telegram_update_feed::Item<'_>>, Error> {
    parse(text.as_bytes())
}

#[test]
fn returns_complete_enclosures_in_order_with_item_metadata() {
    let feed = concat!(
        "\u{feff}<?xml version='1.0'?><rss><!--a--><channel>",
        "<item><enclosure url='one&amp;two' weird='&#x1f642;'/>",
        "<description>Discarded <strong>Inner</strong> tail<![CDATA[<br> &nbsp;]]></description>",
        "<sparkle:minimumSystemVersion>\u{200b}\t11.0\n </sparkle:minimumSystemVersion>",
        "<enclosure url=\"three\">ignored</enclosure></item>",
        "<item><group><enclosure url='nested'/></group><enclosure url='four'/></item>",
        "<item><description>no enclosure</description></item></channel></rss>"
    );
    let items = text(feed).unwrap();
    assert_eq!(items.len(), 2);
    assert_eq!(items[0].notes, "Discarded Inner tail<br> &nbsp;");
    assert_eq!(items[0].minimum_system, "11.0");
    assert_eq!(
        items[0].enclosures[0],
        [("url", "one&two".into()), ("weird", "🙂".into())]
    );
    assert_eq!(items[0].enclosures[1], [("url", "three".into())]);
    assert_eq!(items[1].enclosures, [vec![("url", "four".into())]]);
    assert!(items[1].notes.is_empty());
    assert!(items[1].minimum_system.is_empty());
}

#[test]
fn bridge_keeps_text_around_nested_and_empty_tags_in_update_notes() {
    let feed = |notes: &str| {
        format!(
            "<rss><channel><item><description>{notes}</description>\
             <enclosure sparkle:version='105' sparkle:os='macos' url='app' length='42' sparkle:edSignature='sig'/>\
             </item></channel></rss>"
        )
    };
    let formatted = feed("Fix <b>voice <i>calls</i></b><br/> &amp; <b>video</b> today");
    let plain = feed("Fix voice calls &amp; video today");
    assert_eq!(
        telegram_update_feed::encode_feed(formatted.as_bytes()).unwrap(),
        encode(&text(&plain).unwrap()).unwrap()
    );
}

#[test]
fn matches_the_original_document_shape_and_refusals() {
    for input in [
        "",
        "\u{feff}",
        "\u{0085}\u{2000}\r\n",
        "before <a/> <b/>\n",
        "<1-._:/> ",
        "<a x='<'/>",
        "<!-- -- -- -->",
        "<a></ a\u{200b} >",
    ] {
        assert_eq!(text(input), Ok(Vec::new()), "{input:?}");
    }
    for input in [
        "nonwhite",
        "<a/>trailing",
        "<!DOCTYPE a><a/>",
        "<![CDATA[not terminated",
        "<?not terminated",
        "<a>",
        "<a></b>",
        "<a x =\"value\"/>",
        "<a x= value/>",
        "<a x='1' x='2'/>",
        "<a x='1/>",
        "<a><![CDATA[</a>",
        "< a/>",
    ] {
        assert_eq!(text(input), Err(Error::InvalidMarkup), "{input:?}");
    }
    for bytes in [
        &b"\xff"[..],
        &b"\xed\xa0\x80"[..],
        &b"\xef\xbb\xbf\xc0\xaf"[..],
        &b"\xff\xfe<\0"[..],
    ] {
        assert_eq!(parse(bytes), Err(Error::InvalidUtf8));
    }
}

#[test]
fn decodes_only_supported_entities_and_matches_number_conversion() {
    let input = concat!(
        "<rss><channel><item><enclosure ",
        "a='&lt;&gt;&quot;&apos;&amp;&#65;&#x41;&#x+41;&#-00;&#x-00;&#x10ffff;'",
        "/></item></channel></rss>"
    );
    let items = text(input).unwrap();
    assert_eq!(items[0].enclosures[0][0].1, "<>\"'&AAA\0\0\u{10ffff}");
    for bad in [
        "&unknown;",
        "&amp",
        "&#X41;",
        "&#-1;",
        "&#xD800;",
        "&#1114112;",
        "&#xFFFFFFFF;",
        "&#x100000000;",
        "&#٠;",
        "&#x 41;",
        "&amp;\u{fe0f}",
    ] {
        assert_eq!(
            text(&format!("<a x='{bad}'/>")),
            Err(Error::InvalidEntity),
            "{bad:?}"
        );
    }
}

#[test]
fn preserves_original_unicode_spelling_and_distinguishes_delimiter_modes() {
    assert!(text("<é\u{20e3} ²='yes'></e\u{301}\u{20e3}>").is_ok());
    assert!(text("<K\u{093e} Ⅻ='yes'></K\u{093e}>").is_ok());
    assert!(text("<a é='once' e\u{301}='twice'/>").is_err());
    assert!(text("<a K='once' K='twice'/>").is_err());
    assert_eq!(text("<!-- -->\u{200d}<a/>"), Ok(Vec::new()));
    assert_eq!(text("<!-- -->\u{0903}<a/>"), Ok(Vec::new()));
    assert_eq!(text("<!-- -->\u{0301}<a/>"), Err(Error::InvalidMarkup));
    assert_eq!(text("<!-- -->\u{0897}<a/>"), Ok(Vec::new()));
    assert_eq!(text("<!-- -->\u{1171e}<a/>"), Err(Error::InvalidMarkup));
    assert_eq!(text("<a>\u{0600}</a>"), Err(Error::InvalidMarkup));
    assert_eq!(text("<a x='one\u{0600}'/>"), Ok(Vec::new()));
    assert_eq!(text("<a/>\u{200b}"), Err(Error::InvalidMarkup));
}

#[test]
fn accepts_near_cap_comments_and_rejects_late_bad_markup_without_recursion() {
    let mut feed = String::with_capacity(8 << 20);
    feed.push_str("<!--");
    feed.extend(std::iter::repeat_n('x', (8 << 20) - 48));
    feed.push_str("--><a/>");
    assert_eq!(text(&feed), Ok(Vec::new()));
    feed.push_str("<x>");
    assert_eq!(text(&feed), Err(Error::InvalidMarkup));
    assert_eq!(
        text(&format!(
            "{}{}",
            "<a>".repeat(16_384),
            "</a>".repeat(16_384)
        )),
        Ok(Vec::new())
    );
}

#[test]
fn keeps_empty_and_refused_wire_results_separate() {
    assert_eq!(encode(&text("").unwrap()), Some(vec![0; 4]));
    assert!(text("<").is_err());
    let items =
        text("<rss><channel><item><enclosure foo='\u{feff}🙂'/></item></channel></rss>").unwrap();
    let mut expected = Vec::new();
    for n in [1u32, 0, 0, 1, 1, 3] {
        expected.extend(n.to_be_bytes());
    }
    expected.extend(b"foo");
    expected.extend(7u32.to_be_bytes());
    expected.extend("\u{feff}🙂".as_bytes());
    assert_eq!(encode(&items), Some(expected));
}

#[test]
fn bridge_omits_only_unconstructible_records_and_never_ignores_bad_markup() {
    use telegram_update_feed::encode_feed;

    let scaffold = |body: &str| format!("<rss><channel>{body}</channel></rss>");
    let every_required = "sparkle:version='bad' sparkle:os='' url='' length='not numeric' sparkle:edSignature='invalid signature text'";
    let with_extras = scaffold(&format!(
        "<item><enclosure unused='&#65;'/><enclosure {every_required} critical='yes' ignored='&#66;'/><description>x</description></item>"
    ));
    let only_needed = scaffold(&format!(
        "<item><enclosure {every_required} critical='yes'/><description>x</description></item>"
    ));
    assert_eq!(
        encode_feed(with_extras.as_bytes()).ok(),
        encode(&text(&only_needed).unwrap())
    );
    assert_eq!(text(&with_extras).unwrap()[0].enclosures.len(), 2);
    assert_eq!(
        encode_feed(scaffold("<item><enclosure unknown='&broken;'/></item>").as_bytes()),
        Err(Error::InvalidEntity)
    );
    assert_eq!(
        encode_feed(scaffold("<item><enclosure unused='1' unused='2'/></item>").as_bytes()),
        Err(Error::InvalidMarkup)
    );
}

#[test]
fn bridge_keeps_near_cap_unconstructible_feed_wire_at_four_bytes() {
    use telegram_update_feed::encode_feed;

    let body = "<item><enclosure/></item>";
    let mut input = format!(
        "<rss><channel>{}</channel></rss>",
        body.repeat(((8 << 20) - 48) / body.len())
    );
    assert!(input.len() < 8 << 20);
    assert_eq!(encode_feed(input.as_bytes()), Ok(vec![0; 4]));
    input.push_str("<broken");
    assert_eq!(encode_feed(input.as_bytes()), Err(Error::InvalidMarkup));
}
