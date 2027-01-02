use telegram_document_text::html::{self, Html, style};

const LARGEST: usize = 2_097_152;

fn read(source: &str) -> Html {
    let page = html::read(source.as_bytes(), true, |_| unreachable!()).expect(source);
    let end = page.runs.iter().fold(0, |end, run| {
        assert_eq!(run.location, end, "{source}");
        end + run.length
    });
    assert_eq!(end as usize, std::str::from_utf8(&page.text).unwrap().encode_utf16().count(), "{source}");
    page
}

fn text(source: &str) -> String {
    String::from_utf8(read(source).text).unwrap()
}

fn pieces(source: &str) -> Vec<(String, u8, Option<String>)> {
    let page = read(source);
    let units: Vec<u16> = std::str::from_utf8(&page.text).unwrap().encode_utf16().collect();
    let piece = |run: &html::Run| {
        let range = run.location as usize..(run.location + run.length) as usize;
        let link = run.link.map(|link| String::from_utf8(page.links[link.range()].to_vec()).unwrap());
        (String::from_utf16(&units[range]).unwrap(), run.style, link)
    };
    page.runs.iter().map(piece).collect()
}

fn links(source: &str) -> Vec<String> {
    pieces(source).into_iter().filter_map(|(_, _, link)| link).collect()
}

#[test]
fn inline_styles_decide_as_in_a_browser() {
    let styles = |source: &str| -> Vec<String> {
        let marks = [(style::BOLD, 'b'), (style::ITALIC, 'i'), (style::UNDERLINE, 'u'), (style::STRIKETHROUGH, 's')];
        let shown = |(text, style, _): (String, u8, Option<String>)| {
            let marks: String = marks.iter().filter(|(flag, _)| style & flag != 0).map(|(_, mark)| mark).collect();
            format!("{}:{marks}", text.trim())
        };
        pieces(source).into_iter().map(shown).filter(|piece| !piece.starts_with(':')).collect()
    };
    let document = "<meta charset='utf-8'><b style=\"font-weight:normal;\" id=\"docs-internal-guid-1\"><p dir=\"ltr\">\
        <span style=\"font-size:11pt;font-weight:400;font-style:normal;text-decoration:none;\">plain </span>\
        <span style=\"font-size:11pt;font-weight:700;\">bold </span>\
        <span style=\"font-weight:400;font-style:italic;\">italic </span>\
        <span style=\"text-decoration:underline;\">under </span>\
        <span style=\"text-decoration:line-through;\">struck</span></p></b>";
    assert_eq!(styles(document), ["plain:", "bold:b", "italic:i", "under:u", "struck:s"]);
}

#[test]
fn hidden_elements_stay_out_of_the_text() {
    for (source, expected) in [
        ("<ul><li>a<li style=\"display:none\">s<li>b</ul>", "• a\n• b\n"),
        ("<a style=\"color:red\" href=\"https://example.org\" hidden>s</a>b", "b"),
        ("<p style=\"visibility:hidden\">a</p>", ""),
        ("<ul><li hidden><i>s<li>b</ul>c", "• b\nc"),
        ("a<ul><li hidden><menu><li>s</li></menu></li></ul>b", "a\nb"),
        ("a<ul><li hidden><dir><li>s</li></dir></li></ul>b", "a\nb"),
    ] {
        assert_eq!(text(source), expected, "{source}");
    }
}

#[test]
fn closed_elements_take_their_link_and_style_with_them() {
    for (source, expected) in [
        ("<a hidden href=https://x.org><b>s<a>y</a>z", "y:b z:b"),
        ("<a hidden href=https://x.org><b>s<a href=https://y.org>y</a>z", "y:by z:b"),
        ("<a hidden href=https://x.org>s<li>s<a href=https://y.org>y</a></li>z", "y:y z:"),
        ("<a href=https://x.org>a<p hidden>s<p>b</a>c", "a:x b:x c:"),
        ("<p hidden><a href=https://x.org><b>s<p>a</a>b</b>c", "a:bx b:b c:"),
        ("<b>a<p hidden>s<b>s<p>b</b></b>c", "a:b b:b c:"),
        ("a<select><option hidden><b>s<option>y</select>z", "a: z:b"),
        ("<dl><dt hidden><i>s<dd>a</dl>b", "a:i b:i"),
        ("<table><tr><td hidden><a href=https://x.org><b>s<tr><td>b</table>c", "b: c:"),
        ("<table><tr hidden><td><a href=https://x.org>s<tr><td>b</table>c", "b: c:"),
        ("<table><tbody hidden><tr><td><a href=https://x.org>s<tbody><tr><td>b</table>c", "b: c:"),
        ("<table hidden><tr><td><a href=https://x.org>s</table>c", "c:"),
        ("<a href=https://x.org>a<table><tr><td>b</table>c</a>d", "a:x b:x c:x d:"),
        ("<div style=white-space:pre;font-weight:bold hidden>s<b>s</div>a  b", "a:b b:b"),
        ("<p style=white-space:pre;font-weight:bold hidden>s<p>a  b", "a: b:"),
    ] {
        let mut shown = Vec::new();
        for (text, style, link) in pieces(source) {
            let mut marks = String::new();
            marks.extend((style & style::BOLD != 0).then_some('b'));
            marks.extend((style & style::ITALIC != 0).then_some('i'));
            marks.extend(link.and_then(|link| link.chars().nth(8)));
            shown
                .extend(text.chars().filter(|letter| letter.is_alphabetic()).map(|letter| format!("{letter}:{marks}")));
        }
        assert_eq!(shown.join(" "), expected, "{source}");
    }
}

#[test]
fn quotes_inside_unquoted_attributes_are_ordinary() {
    assert_eq!(
        pieces("<a title=it's href=https://example.org>site</a>"),
        [("site".into(), 0, Some("https://example.org".into()))]
    );
}

#[test]
fn unclosed_tags_stay_as_text() {
    let source = "<a".repeat(200_000);
    assert_eq!(text(&source), source);
}

#[test]
fn a_slash_on_an_anchor_keeps_the_link() {
    let source = "<b><a href=\"https://example.org\"/>site</a></b>";
    assert_eq!(pieces(source), [("site".into(), style::BOLD, Some("https://example.org".into()))]);
}

#[test]
fn character_references_follow_the_html_standard() {
    let source = "<a href=\"https://example.org/?a=1&amp;b=2&copy=3&reg4&lt;\">x</a>";
    let page = html::read(source.as_bytes(), false, |_| unreachable!()).unwrap();
    let links: Vec<_> = page.runs.iter().map(|run| &page.links[run.link.unwrap().range()]).collect();
    assert_eq!(links, [b"https://example.org/?a=1&b=2&copy=3&reg4<"]);
}

#[test]
fn blank_lines_from_line_breaks_are_kept() {
    let page = read("a<br><br><b>b</b>");
    assert_eq!(page.runs.iter().find(|run| run.style & style::BOLD != 0).unwrap().location, 3);
}

#[test]
fn indented_markup_does_not_indent_the_text() {
    let source = "<ul>\n  <li>\n    <b> one</b>\n  </li>\n  <li> two </li>\n</ul>";
    assert_eq!(text(source), "• one\n• two\n");
}

#[test]
fn a_page_keeps_its_text_styles_and_safe_links() {
    let source = "<p>Hello <b>bold</b> <a href=\"https://example.org\">site</a> 😀 Привет</p>";
    assert_eq!(text(source), "Hello bold site 😀 Привет\n");
    let bold: Vec<_> = pieces(source).into_iter().filter(|(_, style, _)| style & style::BOLD != 0).collect();
    assert_eq!(bold, [("bold".into(), style::BOLD, None)]);
    assert_eq!(links(source), ["https://example.org"]);
}

#[test]
fn external_resources_and_embedded_content_are_dropped() {
    let source = "<p>Keep</p><img src=\"https://evil.example/x.png\"><script>alert(1)</script><iframe src=\"https://evil.example\"></iframe><object data=\"https://evil.example/a\"></object><p><a href=\"javascript:alert(1)\">bad</a> <a href=\"file:///etc/passwd\">file</a></p>";
    assert_eq!(text(source), "Keep\nbad file\n");
    assert!(links(source).is_empty());
    let slashed =
        "<p>Keep</p><script/>alert(1)</script><script src=\"https://evil.example\"/>alert(2)</script><p>End</p>";
    assert_eq!(text(slashed), "Keep\nEnd\n");
}

#[test]
fn empty_broken_and_oversized_pages_are_refused() {
    let largest = format!("<p>{}", "A".repeat(LARGEST));
    for source in [largest.as_bytes(), b"", &[0xff, 0xfe, 0]] {
        assert!(html::read(source, true, |_| unreachable!()).is_none());
    }
}

#[test]
fn attributes_that_are_too_long_end_the_reading_of_a_tag() {
    let skipped = |letter: &str| letter.repeat(8191);
    let source = format!(
        "<p><a data-a=\"{}\" data-b=\"{}\" href=\"https://example.org/p?x=1&amp;y=2\" style=\"font-weight:bold;font-style:italic\">ok</a></p>",
        skipped("a"),
        skipped("b")
    );
    assert_eq!(text(&source), "ok\n");
    assert_eq!(
        pieces(&source)[0],
        ("ok".into(), style::BOLD | style::ITALIC, Some("https://example.org/p?x=1&y=2".into()))
    );

    let style_first = "<p><a style=\"text-decoration:underline\" href=\"https://example.org/s\">link</a></p>";
    assert_eq!(pieces(style_first)[0], ("link".into(), style::UNDERLINE, Some("https://example.org/s".into())));

    let too_long = "z".repeat(8193);
    let long_key = "k".repeat(65);
    for (attributes, expected) in [
        (format!("data-huge=\"{too_long}\" href=\"https://example.org\" style=\"font-weight:bold\""), None),
        (
            format!("href=\"https://example.org\" data-huge=\"{too_long}\" style=\"font-weight:bold\""),
            Some("https://example.org"),
        ),
        (
            format!("href=\"https://example.org\" href=\"{too_long}\" style=\"font-weight:bold\""),
            Some("https://example.org"),
        ),
        (format!("data-huge={too_long} href=\"https://example.org\""), None),
        (format!("{long_key}=\"x\" href=\"https://example.org\""), None),
    ] {
        let pieces = pieces(&format!("<p><a {attributes}>no</a></p>"));
        assert_eq!(pieces[0].2.as_deref(), expected);
        assert!(pieces[1..].iter().all(|(_, _, link)| link.is_none()));
        assert!(pieces.iter().all(|(_, style, _)| style & style::BOLD == 0));
    }
}

#[test]
fn closing_tag_attributes_hidden_case_and_references_in_links() {
    let bold = |source: &str| -> Vec<(String, bool)> {
        pieces(source).into_iter().map(|(text, style, _)| (text, style & style::BOLD != 0)).collect()
    };
    assert_eq!(bold("<b>one</span style=\"font-weight:normal\">two</b>"), [("onetwo".into(), true)]);
    for source in ["<b>one</b style=\"font-weight:normal\">two</b>", "<b>one</b></b style=\"font-weight:bold\">two"] {
        assert_eq!(bold(source), [("one".into(), true), ("two".into(), false)], "{source}");
    }
    let hidden = "<p>a</p><SCRIPT>secret</scriptx>still</ScRiPt ><STYLE>body{}</STYLE/><p>b</p>";
    assert_eq!(text(hidden), "a\nb\n");
    let references =
        "<a href=\"https://plain.example.org/path\">p</a> <a href=\"https://enc.example.org/?a=1&amp;b=&#x32;\">e</a>";
    assert_eq!(links(references), ["https://plain.example.org/path", "https://enc.example.org/?a=1&b=2"]);
}
