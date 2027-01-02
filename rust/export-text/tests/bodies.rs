#![forbid(unsafe_code)]

use telegram_export_text::{BodyFormat, Marks, escape, message_bodies, single_message_html, single_message_runs};

fn decode(hex: &str) -> Vec<u8> {
    if hex == "-" {
        return Vec::new();
    }
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn recorded_messages() {
    for (i, line) in include_str!("bodies.txt").lines().enumerate() {
        let mut fields = line.split_whitespace();
        let data = decode(fields.next().unwrap());
        let html = decode(fields.next().unwrap());
        let json = fields.next().unwrap();
        let result = message_bodies(&data, BodyFormat::Both).unwrap();
        if json == "!" {
            assert!(result.messages[0].is_none());
            assert!(result.bytes.is_empty());
            assert_eq!(message_bodies(&data, BodyFormat::Html).unwrap().bytes, html, "HTML line {}", i + 1);
        } else {
            let item = result.messages[0].as_ref().unwrap();
            assert_eq!(&result.bytes[item.html.clone()], html, "HTML line {}", i + 1);
            assert_eq!(&result.bytes[item.json.clone()], decode(json), "JSON line {}", i + 1);
        }
    }
}

fn record(data: &[u8]) -> Vec<u8> {
    let mut bytes = (data.len() as u32).to_le_bytes().to_vec();
    bytes.extend_from_slice(data);
    bytes
}

#[test]
fn formatting_a_custom_emoji_keeps_its_document_in_json() {
    for styles in [&[0][..], &[1], &[2], &[3], &[4], &[5], &[0, 1, 4]] {
        for index in 0..=styles.len() {
            let mut order = styles.to_vec();
            order.insert(index, 17);
            let mut body = record("is 🧪!".as_bytes());
            for tag in order {
                body.extend(3i32.to_le_bytes());
                body.extend(5i32.to_le_bytes());
                body.push(tag);
                if tag == 17 {
                    body.extend(77i64.to_le_bytes());
                }
            }
            let mut row = 1i32.to_le_bytes().to_vec();
            row.extend(0i32.to_le_bytes());
            row.extend(record(b"1970-01-01T00:00:00"));
            row.push(0);
            row.extend(record(b"Ada"));
            row.extend([0; 7]);
            row.extend(record(&body));
            row.extend([0; 9]);
            let mut writer = telegram_export_text::JsonText::new("");
            writer.clear();
            writer.packed_message(&row).unwrap();
            let page = message_bodies(&record(&body), BodyFormat::Json).unwrap();
            for output in [writer.bytes(), &page.bytes] {
                let json = std::str::from_utf8(output).unwrap();
                let mut documents = json.split('}').filter(|part| part.contains("\"document_id\""));
                let emoji = documents.next().expect("missing custom emoji document");
                assert!(emoji.contains("\"document_id\" : 77"));
                assert!(emoji.contains("\"text\" : \"🧪\""));
                assert!(emoji.contains("\"type\" : \"custom_emoji\""));
                assert!(documents.next().is_none());
            }
        }
    }
}

fn named_link(target: &str) -> Vec<u8> {
    let label = b"Open the agenda";
    let mut row = record(label);
    row.extend(0_i32.to_le_bytes());
    row.extend((label.len() as i32).to_le_bytes());
    row.push(8);
    row.extend(record(target.as_bytes()));
    row
}

#[test]
fn named_links_without_a_scheme_open_the_website() {
    for target in ["t.me/telegram/123", "telegram.org", "www.wikipedia.org/?search=Telegram&lang=en#top"] {
        let row = named_link(target);
        let escaped = target.replace('&', "&amp;");
        let expected = format!(r#"<a href="https://{escaped}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&row).unwrap()).unwrap(), expected);
        let batch = message_bodies(&record(&row), BodyFormat::Html).unwrap();
        assert_eq!(String::from_utf8(batch.bytes).unwrap(), expected);
    }
}

#[test]
fn named_links_to_a_host_with_a_port_open_the_website() {
    for target in ["example.com:8080/wiki", "nas.example.org:5001", "192.168.1.20:8123?view=home"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["example.com:", "example.com:80a", "example.com:javascript", "javascript:1", "java.script:alert(1)"] {
        let html = String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap();
        assert_eq!(html, "Open the agenda", "{target}");
    }
}

#[test]
fn named_links_to_a_host_with_combining_signs_or_an_underscore_open_the_website() {
    for target in ["हिन्दी.भारत/समाचार", "ผู้ซื้อ.ไทย", "cafe\u{301}.example", "my_shop.example.com/sale", "हिन्दी.भारत:8080"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["हिन्दी/समाचार.html", "../agenda.html", "./agenda.html"] {
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
}

#[test]
fn named_links_recognize_the_domain_separators_of_east_asian_keyboards() {
    for target in ["例え。テスト/記事", "example．com:8443/news", "example｡com?q=1"] {
        let expected = format!(r#"<a href="https://{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
    for target in ["docs/例え。テスト", "example。。com", "。/index.html"] {
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&named_link(target)).unwrap()).unwrap(), expected);
    }
}

#[test]
fn named_links_keep_explicit_schemes_and_relative_targets() {
    for target in [
        "http://telegram.org/blog",
        "tg://resolve?domain=telegram",
        "mailto:info@example.org",
        "docs/agenda.html",
        "#agenda",
    ] {
        let row = named_link(target);
        let expected = format!(r#"<a href="{target}">Open the agenda</a>"#);
        assert_eq!(String::from_utf8(single_message_html(&row).unwrap()).unwrap(), expected);
    }
}

#[test]
fn html_keeps_tabs_in_a_pasted_spreadsheet_row() {
    let row = record(b"Item\tOwner\nBudget\tMaya & Sam");
    let html = single_message_html(&row).unwrap();
    assert_eq!(
        std::str::from_utf8(&html).unwrap(),
        "<span style=\"white-space: break-spaces\">Item\tOwner<br>Budget\tMaya &amp; Sam</span>"
    );
    assert_eq!(message_bodies(&record(&row), BodyFormat::Html).unwrap().bytes, html);
}

#[test]
fn html_keeps_agenda_indentation_across_a_style_boundary() {
    let mut row = record(b"Planning\n  Owner: Maya");
    row.extend(10i32.to_le_bytes());
    row.extend(17i32.to_le_bytes());
    row.push(0);
    let html = single_message_html(&row).unwrap();
    assert_eq!(
        std::str::from_utf8(&html).unwrap(),
        concat!(
            "<span style=\"white-space: break-spaces\">Planning<br> </span>",
            "<strong><span style=\"white-space: break-spaces\"> Owner:</span></strong>",
            "<span style=\"white-space: break-spaces\"> Maya</span>"
        )
    );
    assert_eq!(message_bodies(&record(&row), BodyFormat::Html).unwrap().bytes, html);
}

#[test]
fn refusal_does_not_remove_other_messages() {
    let first = record(&record(b"a&b"));
    let last = record(&record(b"tag"));
    let mut damaged = record(b"ABC");
    damaged.extend([0; 8]);
    damaged.push(255);
    let input = [first, record(&damaged), record(&record(&[255])), last].concat();
    let result = message_bodies(&input, BodyFormat::Both).unwrap();
    assert_eq!(result.messages.len(), 4);
    assert_eq!(result.messages[0].as_ref().unwrap().html, 0..7);
    assert!(result.messages[1].is_none());
    assert!(result.messages[2].is_none());
    assert_eq!(result.messages[3].as_ref().unwrap().html, 7..10);
    assert_eq!(result.bytes, b"a&amp;btag");
    assert!(message_bodies(&input[..input.len() - 1], BodyFormat::Both).is_none());
}

#[test]
fn page_and_record_limits() {
    let frame = record(&record(b"&"));
    let mut page = frame.repeat(5000);
    assert_eq!(message_bodies(&page, BodyFormat::Html).unwrap().bytes, b"&amp;".repeat(5000));
    page.extend(frame);
    assert!(message_bodies(&page, BodyFormat::Html).is_none());
    let mut row = record(b"hi");
    row.extend([0; 9].repeat(4097));
    assert!(message_bodies(&record(&row), BodyFormat::Json).unwrap().messages[0].is_none());
    let huge = record(&record(&vec![0; 1 << 20]));
    assert!(message_bodies(&huge, BodyFormat::Html).unwrap().messages[0].is_none());
}

#[test]
fn rejects_a_repeated_long_link_without_leaking_partial_output() {
    let mut row = record(&[b'a'; 64]);
    row.extend(0_i32.to_le_bytes());
    row.extend(64_i32.to_le_bytes());
    row.push(8);
    row.extend(record(&vec![b'a'; 80_000]));
    for i in 1_i32..64 {
        row.extend(i.to_le_bytes());
        row.extend(64_i32.to_le_bytes());
        row.push(0);
    }
    let input = [record(&row), record(&record(b"next"))].concat();
    let result = message_bodies(&input, BodyFormat::Both).unwrap();
    assert!(result.messages[0].is_none());
    assert_eq!(result.messages[1].as_ref().unwrap().html, 0..4);
    assert_eq!(result.bytes, b"next");
}

fn marked(text: &str, entities: &[(i32, i32, u8)]) -> Vec<u8> {
    let mut row = record(text.as_bytes());
    for (start, end, kind) in entities {
        row.extend(start.to_le_bytes());
        row.extend(end.to_le_bytes());
        row.push(*kind);
    }
    row
}

fn marked_html(text: &str, entities: &[(i32, i32, u8)]) -> String {
    String::from_utf8(single_message_html(&marked(text, entities)).unwrap()).unwrap()
}

fn targets(html: &str) -> Vec<&str> {
    let mut places: Vec<_> = ["href=\"", "ShowHashtag('", "ShowBotCommand('"]
        .iter()
        .flat_map(|start| html.match_indices(start).map(|(at, _)| at + start.len()))
        .collect();
    places.sort_unstable();
    places.into_iter().map(|at| html[at..].split(['"', '\'']).next().unwrap()).collect()
}

const BOLD: u8 = 0;
const ITALIC: u8 = 1;
const UNDERLINE: u8 = 2;
const QUOTE: u8 = 5;
const URL: u8 = 9;
const EMAIL: u8 = 10;
const PHONE: u8 = 11;
const MENTION: u8 = 12;
const HASHTAG: u8 = 14;
const COMMAND: u8 = 15;

#[test]
fn a_mention_split_by_formatting_links_every_piece_to_the_whole_username() {
    let html = marked_html("ask @durov", &[(4, 10, MENTION), (4, 7, BOLD)]);
    assert_eq!(targets(&html), ["https://t.me/durov"; 2]);
}

#[test]
fn a_url_split_by_formatting_keeps_the_whole_address() {
    let html = marked_html("https://telegram.org/blog", &[(0, 25, URL), (8, 16, ITALIC)]);
    assert_eq!(targets(&html), ["https://telegram.org/blog"; 3]);
}

#[test]
fn hashtags_commands_emails_and_phones_use_the_whole_entity() {
    let html = marked_html(
        "#telegram /start me@example.com +1 555 0100",
        &[(0, 9, HASHTAG), (10, 16, COMMAND), (17, 31, EMAIL), (32, 43, PHONE), (3, 37, UNDERLINE)],
    );
    let mut targets = targets(&html);
    targets.sort_unstable();
    targets.dedup();
    assert_eq!(targets, ["#", "mailto:me@example.com", "start", "tel:+15550100", "telegram"]);
}

#[test]
fn a_mail_or_phone_link_in_capitals_keeps_its_own_scheme() {
    let html = marked_html("MAILTO:ada@example.com TEL:+15550100", &[(0, 22, URL), (23, 36, URL)]);
    assert_eq!(targets(&html), ["MAILTO:ada@example.com", "TEL:+15550100"]);
}

#[test]
fn a_cashtag_is_not_a_hashtag_even_when_formatting_splits_it() {
    let html = marked_html("$TON #ad", &[(0, 4, HASHTAG), (5, 8, HASHTAG), (2, 4, BOLD)]);
    assert_eq!(html.matches("ShowCashtag('TON')").count(), 2);
    assert_eq!(html.matches("ShowHashtag('ad')").count(), 1);
    let row = marked("$TON #ad", &[(2, 4, BOLD), (0, 4, HASHTAG), (5, 8, HASHTAG)]);
    let json = String::from_utf8(message_bodies(&record(&row), BodyFormat::Json).unwrap().bytes).unwrap();
    let kinds: Vec<_> = json.split("\"type\" : \"").skip(1).map(|part| part.split('"').next().unwrap()).collect();
    assert_eq!(kinds, ["cashtag", "cashtag", "plain", "hashtag"]);
}

#[test]
fn an_address_without_a_scheme_is_absolute_even_if_it_carries_another() {
    for (text, target) in [
        ("example.com/?u=https://telegram.org", "http://example.com/?u=https://telegram.org"),
        ("example.com", "http://example.com"),
        ("https://example.com/?u=http://telegram.org", "https://example.com/?u=http://telegram.org"),
        ("tg://resolve?domain=durov", "tg://resolve?domain=durov"),
    ] {
        assert_eq!(targets(&marked_html(text, &[(0, text.len() as i32, URL)])), [target]);
    }
}

#[test]
fn unsplit_entities_are_unchanged() {
    assert_eq!(marked_html("hi @user", &[(3, 8, MENTION)]), "hi <a href=\"https://t.me/user\">@user</a>");
}

#[test]
fn a_formatted_quote_stays_in_one_blockquote() {
    let mut row = marked("see this pagenext end", &[(0, 13, QUOTE), (4, 8, BOLD), (9, 13, 8)]);
    row.extend(record(b"https://t.me/a"));
    row.extend(&marked("", &[(13, 17, QUOTE)])[4..]);
    assert_eq!(
        String::from_utf8(single_message_html(&row).unwrap()).unwrap(),
        concat!(
            "<blockquote>see <strong>this</strong> <a href=\"https://t.me/a\">page</a></blockquote>",
            "<blockquote>next</blockquote> end"
        )
    );
}

#[derive(Debug, PartialEq, Eq)]
enum Extra {
    Text(String),
    Integer(i64),
}

#[derive(Debug, PartialEq, Eq)]
struct DecodedRun {
    kind: String,
    text: String,
    extra: Option<(String, Extra)>,
    document_id: Option<i64>,
}

fn read_u32(bytes: &[u8], cursor: &mut usize) -> u32 {
    let value = u32::from_le_bytes(bytes[*cursor..*cursor + 4].try_into().unwrap());
    *cursor += 4;
    value
}

fn read_i64(bytes: &[u8], cursor: &mut usize) -> i64 {
    let value = i64::from_le_bytes(bytes[*cursor..*cursor + 8].try_into().unwrap());
    *cursor += 8;
    value
}

fn read_str(bytes: &[u8], cursor: &mut usize) -> String {
    let len = read_u32(bytes, cursor) as usize;
    let value = std::str::from_utf8(&bytes[*cursor..*cursor + len]).unwrap().to_owned();
    *cursor += len;
    value
}

fn decode_runs(row: &[u8]) -> Vec<DecodedRun> {
    let bytes = single_message_runs(row).unwrap();
    let mut cursor = 0;
    let count = read_u32(&bytes, &mut cursor) as usize;
    let mut runs = Vec::with_capacity(count);
    for _ in 0..count {
        let kind = read_str(&bytes, &mut cursor);
        let text = read_str(&bytes, &mut cursor);
        let extra = match bytes[cursor] {
            0 => {
                cursor += 1;
                None
            }
            1 => {
                cursor += 1;
                let key = read_str(&bytes, &mut cursor);
                let value = read_str(&bytes, &mut cursor);
                Some((key, Extra::Text(value)))
            }
            2 => {
                cursor += 1;
                let key = read_str(&bytes, &mut cursor);
                let value = read_i64(&bytes, &mut cursor);
                Some((key, Extra::Integer(value)))
            }
            other => panic!("unexpected extra tag {other}"),
        };
        let document_id = match bytes[cursor] {
            0 => {
                cursor += 1;
                None
            }
            1 => {
                cursor += 1;
                Some(read_i64(&bytes, &mut cursor))
            }
            other => panic!("unexpected emoji tag {other}"),
        };
        runs.push(DecodedRun { kind, text, extra, document_id });
    }
    assert_eq!(cursor, bytes.len());
    runs
}

fn push_mark(row: &mut Vec<u8>, start: i32, end: i32, tag: u8) {
    row.extend(start.to_le_bytes());
    row.extend(end.to_le_bytes());
    row.push(tag);
}

#[test]
fn a_formatted_word_inside_a_link_keeps_the_link_target() {
    let mut row = record(b"read the docs here");
    push_mark(&mut row, 0, 18, 8);
    row.extend(record(b"https://example.com"));
    push_mark(&mut row, 9, 13, BOLD);
    let summary: Vec<String> = decode_runs(&row)
        .into_iter()
        .map(|run| match run.extra {
            Some((_, Extra::Text(value))) => format!("{}|{}|{value}", run.kind, run.text),
            Some((_, Extra::Integer(value))) => format!("{}|{}|{value}", run.kind, run.text),
            None => format!("{}|{}", run.kind, run.text),
        })
        .collect();
    assert_eq!(
        summary,
        [
            "text_link|read the |https://example.com",
            "text_link|docs|https://example.com",
            "text_link| here|https://example.com",
        ]
    );
}

#[test]
fn a_formatted_name_inside_a_mention_keeps_the_user() {
    let mut row = record(b"hi Ada");
    push_mark(&mut row, 3, 6, 13);
    row.extend(42i64.to_le_bytes());
    push_mark(&mut row, 3, 4, ITALIC);
    let runs = decode_runs(&row);
    let labels: Vec<String> = runs.iter().map(|run| format!("{}|{}", run.kind, run.text)).collect();
    assert_eq!(labels, ["plain|hi ", "mention_name|A", "mention_name|da"]);
    assert_eq!(runs[1].extra, Some(("user_id".to_owned(), Extra::Integer(42))));
    assert_eq!(runs[2].extra, Some(("user_id".to_owned(), Extra::Integer(42))));
}

#[test]
fn a_custom_emoji_inside_a_link_keeps_its_document_and_the_link_target() {
    let mut row = record("go 👍 now".as_bytes());
    push_mark(&mut row, 0, 9, 8);
    row.extend(record(b"https://example.com"));
    push_mark(&mut row, 3, 5, 17);
    row.extend(77i64.to_le_bytes());
    let runs = decode_runs(&row);
    let kinds: Vec<&str> = runs.iter().map(|run| run.kind.as_str()).collect();
    let hrefs: Vec<Option<&str>> = runs
        .iter()
        .map(|run| match &run.extra {
            Some((k, Extra::Text(v))) if k == "href" => Some(v.as_str()),
            _ => None,
        })
        .collect();
    let docs: Vec<Option<i64>> = runs.iter().map(|run| run.document_id).collect();
    assert_eq!(kinds, ["text_link", "text_link", "text_link"]);
    assert_eq!(hrefs, [Some("https://example.com"); 3]);
    assert_eq!(docs, [None, Some(77), None]);
    assert_eq!(runs[1].text, "👍");
}

#[test]
fn a_custom_emoji_without_a_link_is_still_exported_as_a_custom_emoji() {
    let mut row = record("👍 hi".as_bytes());
    push_mark(&mut row, 0, 2, 17);
    row.extend(77i64.to_le_bytes());
    let runs = decode_runs(&row);
    let kinds: Vec<&str> = runs.iter().map(|run| run.kind.as_str()).collect();
    let docs: Vec<Option<i64>> = runs.iter().map(|run| run.document_id).collect();
    assert_eq!(kinds, ["custom_emoji", "plain"]);
    assert_eq!(docs, [Some(77), None]);
}

#[test]
fn overlapping_styles_without_a_link_still_use_the_last_entity() {
    let row = marked("bold italic", &[(0, 11, BOLD), (5, 11, ITALIC)]);
    let summary: Vec<String> = decode_runs(&row)
        .into_iter()
        .map(|run| format!("{}|{}", run.kind, run.text))
        .collect();
    assert_eq!(summary, ["bold|bold ", "italic|italic"]);
}

#[test]
fn entities_html_and_json_segmentation_and_escaping() {
    assert_eq!(String::from_utf8(single_message_html(&record(b"")).unwrap()).unwrap(), "");
    assert!(decode_runs(&record(b"")).is_empty());

    let mut row = record(b"Hi <b>\n@user #tag'\" /cmd\\x example.com\nlet x = 1\n");
    push_mark(&mut row, 0, 6, BOLD);
    push_mark(&mut row, 3, 6, ITALIC);
    push_mark(&mut row, 7, 12, MENTION);
    push_mark(&mut row, 13, 19, HASHTAG);
    push_mark(&mut row, 20, 26, COMMAND);
    push_mark(&mut row, 27, 38, URL);
    push_mark(&mut row, 39, 48, 7);
    row.extend(record(b"swift\"1"));

    let html = String::from_utf8(single_message_html(&row).unwrap()).unwrap();
    for part in [
        "<strong>Hi </strong><strong><em>&lt;b&gt;</em></strong><br>",
        "<a href=\"https://t.me/user\">@user</a>",
        "ShowHashtag('tag\\&#39;\\&quot;')",
        "ShowBotCommand('cmd\\\\x')",
        "<a href=\"http://example.com\">example.com</a>",
        "<pre><code class=\"language-swift&quot;1\">let x = 1</code></pre>",
    ] {
        assert!(html.contains(part), "missing {part:?} in {html:?}");
    }

    let runs = decode_runs(&row);
    assert_eq!(runs.len(), 13);
    assert_eq!(runs[0].kind, "bold");
    assert_eq!(runs[1].kind, "italic");
    assert_eq!(runs[3].kind, "mention");
    assert_eq!(runs[11].kind, "pre");
    assert_eq!(runs[11].extra, Some(("language".to_owned(), Extra::Text("swift\"1".to_owned()))));

    assert_eq!(
        escape("a&b<c>\"d\r\ne", Marks::Lines).into_owned(),
        b"a&amp;b&lt;c&gt;&quot;d<br>e"
    );
}

#[test]
fn emails_phones_and_formatting_reach_their_links() {
    let html = marked_html(
        "me@example.com +1 555 0100",
        &[(0, 14, EMAIL), (15, 26, PHONE), (3, 14, UNDERLINE), (15, 26, QUOTE)],
    );
    for part in ["href=\"mailto:me@example.com\"", "href=\"tel:+15550100\"", "<u>", "<blockquote>"] {
        assert!(html.contains(part), "missing {part:?} in {html:?}");
    }
}
