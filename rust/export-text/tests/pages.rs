use telegram_export_text::{
    Account, ChatEntry, Colors, IndexPage, InfoRow, ListEntry, Marks, MenuItem, Profile, Story, Template, chats_page,
    escape, index_page, is_allowed_href, list_page, profile_page, script, stories_page, style, userpic,
};

const COLORS: Colors = Colors {
    background: "#010101",
    text: "#020202",
    secondary_text: "#030303",
    accent: "#040404",
    link: "#050505",
    surface: "#060606",
    border: "#070707",
};

fn text(bytes: Vec<u8>) -> String {
    String::from_utf8(bytes).unwrap()
}

fn escaped(text: &str, marks: Marks) -> String {
    self::text(escape(text, marks).into_owned())
}

fn entry(title: &str) -> ListEntry<'_> {
    ListEntry { color_index: 2, initials: "A", title, subtitle: None, info: &[], href: None, photo: None }
}

fn assert_has(page: &str, parts: &[&str]) {
    for part in parts {
        assert!(page.contains(part), "{part} isn't in {page}");
    }
}

#[test]
fn only_the_marks_of_html_change() {
    for (text, html) in [
        ("", ""),
        ("Привет", "Привет"),
        ("a & b", "a &amp; b"),
        ("<й>", "&lt;й&gt;"),
        ("&amp;", "&amp;amp;"),
        ("\"\u{301}👨‍👩‍👧<", "&quot;\u{301}👨‍👩‍👧&lt;"),
        ("one\r\ntwo\nthree\rfour\r\r\n", "one<br>two<br>three\rfour\r<br>"),
    ] {
        assert_eq!(escaped(text, Marks::Lines), html);
    }
    assert_eq!(escaped("a\r\n<", Marks::Page), "a\r\n&lt;");
    assert_eq!(escaped("a\"'<", Marks::Rich), "a\"'&lt;");
    assert_eq!(escaped("a\"'<", Marks::Attribute), "a&quot;&#39;&lt;");
    assert_eq!(escaped("50% #1 &", Marks::Path), "50%25 %231 &amp;");
}

#[test]
fn chat_links_and_quotes_keep_their_context() {
    assert_eq!(escaped("a&\"'<", Marks::Attribute), "a&amp;&quot;&#39;&lt;");
    assert_eq!(escaped("\"\u{301}'\u{338}<\u{338}", Marks::Attribute), "&quot;\u{301}&#39;\u{338}&lt;\u{338}");
    assert_eq!(escaped("'\u{301}\r\n", Marks::Script), "\\'\u{301}\\r\\n");
    assert_eq!(escaped("a'\"\\\n\r<>\u{2028}\u{2029}", Marks::Script), "a\\'\\\"\\\\\\n\\r\\x3C\\x3E\\u2028\\u2029");
    assert!(!is_allowed_href("javascript:\u{E33}=1"));
    assert!(!is_allowed_href("javascript:alert(1)"));
    assert!(is_allowed_href("https://t.me/a"));
    assert!(is_allowed_href("relative/path.html"));
}

#[test]
fn marks_outside_ascii_are_told_from_their_neighbours() {
    let text = "—\u{2027}\u{2028}…\u{2029}\u{202A}'\\</script>";
    assert_eq!(escaped(text, Marks::Script), "—\u{2027}\\u2028…\\u2029\u{202A}\\'\\\\\\x3C/script\\x3E");
}

#[test]
fn a_mark_is_found_at_every_place_of_a_long_text() {
    for length in 0..100 {
        for place in 0..length {
            let text = |mark: &str| ["й".repeat(place), mark.into(), "x".repeat(length - place)].concat();
            assert_eq!(escaped(&text("<"), Marks::Page), text("&lt;"));
            assert_eq!(escaped(&text("\r\n"), Marks::Lines), text("<br>"));
            assert_eq!(escaped(&text("\u{2028}"), Marks::Script), text("\\u2028"));
        }
        assert_eq!(escaped(&"\"".repeat(length), Marks::Page), "&quot;".repeat(length));
    }
}

#[test]
fn a_page_loads_its_assets_and_escapes_every_text() {
    let page = text(index_page(&IndexPage {
        title: "Export <",
        account: Some(Account { name: "A & B", photo: None, color_index: 2, initials: "A &" }),
        menu: &[MenuItem { title: "Chats", counter: Some("1"), href: "chats.html?a=1&b=2" }],
        chats_header: Some("Recent <"),
        chats: &[ListEntry { subtitle: Some("Private"), info: &["1 message"], ..entry("{{body}}") }],
    }));
    let name = "<div class=\"name bold\">{{body}}</div>";
    assert_has(&page, &["<title>Export &lt;</title>", "chats.html?a=1&amp;b=2", name, "css/style.css", "js/script.js"]);

    let chat = ChatEntry {
        color_index: 1,
        initials: "C",
        title: "Chat & test",
        subtitle: None,
        href: "chat/messages.html",
        photo: None,
    };
    let page = text(chats_page("Chats <", &[chat]));
    let frame = "name=\"chat_frame\" src=\"chat/messages.html\"";
    assert_has(&page, &["class=\"dialog clearfix active\"", frame, "Chat &amp; test"]);
}

#[test]
fn the_styles_have_the_colors_of_the_theme() {
    let css = text(style(Some(&COLORS)));
    let preview = ".webpage_preview { border-left-color: #040404; }";
    assert_has(&css, &["html, body { background-color: #010101; }", preview]);
    assert_has(
        script(),
        &["function GoToMessage(", "a.photo_wrap, a.sticker_wrap, a.video_file_wrap, a.animated_wrap"],
    );
    let css = text(style(None));
    assert!(!css.contains('\r') && !script().contains('\r'));
    for selector in ["\n.text pre {", "\n.text code {"] {
        let rule = css.split_once(selector).and_then(|(_, rest)| rest.split_once('}')).unwrap().0;
        assert!(rule.contains("white-space: pre-wrap;"), "{selector}");
    }
}

#[test]
fn a_long_word_stays_inside_its_message() {
    let css = text(style(None));
    let body = "\n.default .body {\n    overflow-wrap: anywhere;\n}";
    let table = "\n.text table {\n    overflow-wrap: break-word;\n}";
    assert_has(&css, &[body, table]);
}

#[test]
fn names_of_files_become_addresses() {
    let (href, photo) = ("chats/Чат #️⃣/messages.html", "chats/Чат #️⃣/photos/avatar.jpg");
    let chat =
        ChatEntry { color_index: 0, initials: "C", title: "Чат #️⃣", subtitle: None, href, photo: Some(photo) };
    let folder = "chats/Чат %23\u{FE0F}\u{20E3}";
    let expected = [
        format!("data-src=\"{folder}/messages.html\""),
        format!("name=\"chat_frame\" src=\"{folder}/messages.html\""),
        format!("src=\"{folder}/photos/avatar.jpg\""),
    ];
    assert_has(&text(chats_page("Chats", &[chat])), &expected.each_ref().map(String::as_str));
    let page = list_page("Other", None, &[ListEntry { href: Some("other/1_#%\u{301}.mp4"), ..entry("GIF") }]);
    assert_has(&text(page), &["href=\"other/1_%23%25\u{301}.mp4\""]);
}

#[test]
fn a_profile_and_stories_escape_their_texts() {
    let rows = [InfoRow { label: "About", value: "A < B\nC & D\n\u{301}" }, InfoRow { label: "Empty", value: "" }];
    let profile = Profile { title: "Profile", color_index: 2, initials: "A&B", photos: &[], rows: &rows };
    let page = text(profile_page(&profile));
    assert_has(&page, &["A&amp;B", "A &lt; B<br>C &amp; D\n\u{301}</div>"]);
    assert!(!page.contains("Empty"));
    let story = Story {
        media: Some("story.mp4"),
        thumbnail: Some("cover.jpg"),
        is_video: true,
        caption: "A & \"B\"",
        date: "Today",
        color_index: 2,
    };
    assert_has(&text(stories_page("Stories", None, &[story])), &["data-caption=\"A &amp; &quot;B&quot;\""]);
}

#[test]
fn a_color_can_be_any_number() {
    for (index, bucket) in [(0, 1), (7, 8), (8, 1), (-1, 0), (-7, -6), (i64::MIN, 1), (i64::MAX, 8)] {
        assert_has(&text(userpic(index, "", None, 48)), &[&format!("userpic userpic{bucket}\"")]);
    }
}

#[test]
fn every_template_asks_for_its_fields() {
    let names = ["pagination", "photo", "links"];
    let fields = names.map(|name| (name, &b"{{title}}"[..]));
    assert_eq!(
        Template::Pagination.render(&fields).map(text),
        Some("<div class=\"pagination\">\n{{title}}\n</div>\n".into())
    );
    assert!(Template::ALL.iter().all(|template| template.render(&[]).is_none()));
}

fn pages(text: &str) -> Vec<String> {
    let some = Some(text);
    let entry = ListEntry { initials: text, subtitle: some, info: &[text], href: some, photo: some, ..entry(text) };
    let story = Story { media: some, thumbnail: some, is_video: true, caption: text, date: text, color_index: 0 };
    let index = IndexPage {
        title: text,
        account: Some(Account { name: text, photo: None, color_index: 0, initials: text }),
        menu: &[MenuItem { title: text, counter: some, href: text }],
        chats_header: some,
        chats: &[entry, ListEntry { photo: None, ..entry }],
    };
    let chat = ChatEntry { color_index: 0, initials: text, title: text, subtitle: some, href: text, photo: some };
    let rows = [InfoRow { label: text, value: text }];
    let profile = Profile { title: text, color_index: 0, initials: text, photos: &[text, text], rows: &rows };
    [
        index_page(&index),
        list_page(text, some, index.chats),
        stories_page(text, some, &[story, Story { media: None, ..story }]),
        chats_page(text, &[chat, ChatEntry { photo: None, ..chat }]),
        profile_page(&profile),
        profile_page(&Profile { photos: &[], ..profile }),
    ]
    .map(self::text)
    .into()
}

#[test]
fn no_text_becomes_markup() {
    let marks = |page: &str| page.chars().filter(|sign| "<>\"'".contains(*sign)).collect::<String>();
    let harmless: Vec<_> = pages("x").iter().map(|page| marks(page)).collect();
    for text in [
        "<script>alert(1)</script>",
        "\"><img src=x onerror=\"alert(1)",
        "\" onload=\"x",
        "</title></a></div>",
        "<!--",
        "-->]]>",
        "{{title}}{{body}}",
        "&lt;&#60;&quot;",
        "\u{0}<\u{301}\"\u{301}>\u{200D}",
        "＜script＞\u{2028}\"",
    ] {
        let written: Vec<_> = pages(text).iter().map(|page| marks(page)).collect();
        assert_eq!(written, harmless, "{text}");
        for page in pages(text) {
            assert!(!page.contains("&#60;"), "{page}");
        }
        let script = escaped(text, Marks::Script);
        assert!(!script.contains(['<', '>', '\n', '\u{2028}']) && !script.replace("\\\"", "").contains('"'));
    }
}

#[test]
fn the_code_of_a_block_has_no_look_of_its_own_line() {
    let reset = "\n.text pre code {\n    background: none;\n    padding: 0;\n    color: inherit;\n}";
    assert_has(&text(style(None)), &[reset]);
}

#[test]
fn a_long_word_stays_on_the_page_in_service_lines_and_tables() {
    let service = "\n.service .body {\n    overflow-wrap: anywhere;\n}";
    let table = "\n    display: block;\n    max-width: 100%;\n    overflow-x: auto;\n";
    assert_has(&text(style(None)), &[service, table]);
}

#[test]
fn the_text_of_a_link_preview_keeps_the_text_colour() {
    assert_has(&text(style(None)), &["\n.page_wrap a.webpage_preview {\n    color: inherit;\n}\n"]);
}
