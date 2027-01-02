use telegram_document_text::rtf::{self, RichText, Run};

const HEAD: &str = r"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fswiss\fcharset0 Helvetica;}{\f1\fmodern\fcharset0 Courier New;}{\f2\fswiss\fcharset204 Arial;}}{\colortbl;\red255\green0\blue0;\red0\green0\blue0;}";
const RED: Option<[f64; 4]> = Some([1.0, 0.0, 0.0, 1.0]);

fn parse(source: &str) -> Option<RichText> {
    rtf::read(source.as_bytes(), true, |_| false)
}

fn whole(source: &str) -> Option<RichText> {
    rtf::read(source.as_bytes(), false, |_| false)
}

fn page(body: &str) -> RichText {
    parse(&format!("{HEAD}{body}}}")).unwrap()
}

fn text(body: &str) -> String {
    page(body).text
}

fn pieces(value: &RichText, matches: impl Fn(&Run) -> bool) -> Vec<String> {
    let units: Vec<u16> = value.text.encode_utf16().collect();
    let piece =
        |run: &Run| String::from_utf16(&units[run.location as usize..(run.location + run.length) as usize]).unwrap();
    value.runs.iter().filter(|run| matches(run)).map(piece).collect()
}

fn font<'a>(value: &'a RichText, run: &Run) -> Option<&'a str> {
    run.font.map(|index| value.font_names[index].as_str())
}

fn work(data: &[u8]) -> usize {
    let mut work = 0;
    rtf::read_with_work(data, true, |_| false, &mut work);
    work
}

#[test]
fn styles_follow_groups_and_toggles() {
    let value = page(r"\f0\fs24 a\b b\i c\b0 d\i0 e{\ul f}\strike g\strike0\f1\fs20 h\plain i}");
    assert_eq!(value.text, "abcdefghi");
    assert_eq!(pieces(&value, |run| run.bold), ["b", "c"]);
    assert_eq!(pieces(&value, |run| run.italic), ["c", "d"]);
    assert_eq!(pieces(&value, |run| run.underline == Some(1)), ["f"]);
    assert_eq!(pieces(&value, |run| run.strikethrough == Some(1)), ["g"]);
    let code = |run: &Run| run.monospaced && run.size == Some(10.0) && font(&value, run) == Some("Courier New");
    assert_eq!(pieces(&value, code), ["h"]);
    let plain = |run: &Run| font(&value, run) == Some("Helvetica") && run.size == Some(12.0) && !run.bold;
    assert_eq!(pieces(&value, plain).last().unwrap(), "i");
}

#[test]
fn colours_and_alignment_cover_their_text() {
    let value = page(r"\pard\qc a\cf1 b\cf2 c\cf9 d\par\pard e\qr f\par}");
    assert_eq!(value.text, "abcd\nef\n");
    assert_eq!(pieces(&value, |run| run.foreground == RED), ["b"]);
    assert_eq!(pieces(&value, |run| run.alignment == Some(1)).concat(), "abcd\n");
    assert_eq!(pieces(&value, |run| run.alignment == Some(2)).concat(), "ef\n");
    let exact = r"{\rtf1{\colortbl;\red0\green0\blue0;}{\*\expandedcolortbl;\cssrgb\c100000\c50000\c0\c25000;}\cf1 a}";
    assert_eq!(parse(exact).unwrap().runs[0].foreground, Some([1.0, 0.5, 0.0, 0.25]));
}

#[test]
fn characters_of_every_encoding_are_read() {
    assert_eq!(text(r"\'93caf\'e9\'94 \f2 \'cf\'f0\'e8\'e2\'e5\'f2"), "“café” Привет");
    assert_eq!(parse(r"{\rtf1\ansi\ansicpg1251 \'cf\'f0\'e8}").unwrap().text, "При");
    assert_eq!(text(r"\uc1\u1055?\u1088\'f0\uc0\u1080 \uc2\u1074ab{\uc0\u1077 x}\u1090cd!"), "Привеxт!");
    assert_eq!(text(r"\u-10179?\u-8704?|\u-10179?x\u-8704?"), "😀|\u{fffd}x\u{fffd}");
    assert_eq!(text(r"a\tab b\~c\emdash\bullet\lquote\rquote\{\}\\"), "a\tb\u{a0}c—•‘’{}\\");
    assert_eq!(parse(r"{\rtf1\ansi\ansicpg65001 \'d0\'9f\'d1\'80}").unwrap().text, "Пр");
}

#[test]
fn a_byte_order_mark_stays_where_it_is_written() {
    assert_eq!(text(r"\u65279?\u-257?a\u65279?b"), "\u{feff}\u{feff}a\u{feff}b");
}

#[test]
fn object_characters_are_left_out_of_pasted_text() {
    assert_eq!(text(r"a\u-4?b"), "ab");
    assert_eq!(whole(&format!(r"{HEAD}a\u-4?b}}")).unwrap().text, "a\u{fffc}b");
}

#[test]
fn damaged_bytes_cost_only_themselves() {
    let value = parse(r"{\rtf1\ansicpg932 \'93\'fa\'ff\'96\'7b\'93\'fa}").unwrap();
    assert_eq!(value.text, "日\u{fffd}本日");
}

#[test]
fn fallback_skipping_stops_at_groups() {
    for (body, expected) in [
        (r"\uc3\u1055 a}b", "П"),
        (r"{\uc3\u1055 a}bc", "Пbc"),
        (r"\uc1\u1055{q}r", "Пqr"),
        (r"\uc1\u1055\par s\u1055\b t", "П\nsПt"),
        (r"\uc99999999999\u1055 abc", "П"),
        (r"\uc-5\u1055 abc", "Пabc"),
    ] {
        assert_eq!(text(body), expected, "{body}");
    }
}

#[test]
fn links_pass_the_shared_check() {
    let field = |address: &str, shown: &str| {
        format!(r#"{{\field{{\*\fldinst{{HYPERLINK "{address}"}}}}{{\fldrslt {shown}}}}}"#)
    };
    let body = field("https://t.me/x?a=1&b=2", r"o\b n")
        + " "
        + &field("javascript:alert(1)", "js")
        + &field("tg://resolve?domain=x", "tg")
        + &field("https://", "empty");
    let value = page(&body);
    assert_eq!(value.text, "on jstgempty");
    let linked =
        |address: Option<&str>| pieces(&value, |run| run.link.map(|link| value.links[link].as_str()) == address);
    assert_eq!(linked(Some("https://t.me/x?a=1&b=2")), ["o", "n"]);
    assert_eq!(linked(Some("tg://resolve?domain=x")), ["tg"]);
    assert_eq!(linked(None), [" js", "empty"]);
    let named = r#"{\field{\*\fldinst PAGE}{\fldrslt 7}}{\field{\*\fldinst HYPERLINK \\l "mark"}{\fldrslt here}}}"#;
    assert_eq!(parse(&format!("{HEAD}{named}")).unwrap().runs[0].link, None);
    let long = format!("https://t.me/{}", "a".repeat(9_000));
    assert_eq!(whole(&format!("{HEAD}{}}}", field(&long, "x"))).unwrap().runs[0].link, None);
}

#[test]
fn tables_become_lines_and_service_parts_stay_out() {
    assert_eq!(text(r"x\par\trowd\cellx1000\cellx2000\pard\intbl a\cell b\cell\row\pard y"), "x\na\tb\ny");
    let hidden = r"{\info{\title T}}{\header h}{\footer f}{\stylesheet{\s0 Normal;}}{\*\unknown u}{\pict\pngblip 8950}{\object{\*\objdata 01}{\result r}}{\comment c}{\shp{\*\shpinst{\sp{\sn n}{\sv v}}}}";
    assert_eq!(text(&format!("{hidden}z")), "z");
    assert_eq!(text("a{\\pict\\bin5 }}}}}b}c\\bin2 xyz"), "acz");
}

#[test]
fn the_pictures_of_a_folder_leave_no_name_or_mark() {
    let body = r"a {{\NeXTGraphic one.tif \width240 \height300}\'ac}. {{\NeXTGraphic two.tif}\'ac\'e9}\'ac";
    assert_eq!(text(body), "a . \u{e9}\u{ac}");
}

#[test]
fn lists_keep_labels_and_styles_and_hidden_text_give_what_appkit_gives() {
    let list = r"{\*\listtable{\list{\listlevel\levelnfc23{\leveltext\'01\u8226 ?;}{\levelnumbers;}}\listid1}}{\*\listoverridetable{\listoverride\listid1\listoverridecount0\ls1}}\pard\ls1\ilvl0 {\listtext\tab\u8226 ?\tab}one\par{\listtext\tab\u8226 ?\tab}two\par\pard end";
    assert_eq!(text(list), "\t•\tone\n\t•\ttwo\nend");
    assert_eq!(text(r"\pard{\pntext 1.\tab}{\*\pn\pnlvlbody{\pntxta .}}old\par"), "1.\told\n");
    let styled = r"{\rtf1\deff0{\fonttbl{\f0 Helvetica;}{\f1 Courier;}}{\stylesheet{\s0 Normal;}{\s1\b\fs40\f1 Head;}}\pard\plain\s1 head\par}";
    let value = parse(styled).unwrap();
    assert_eq!(value.text, "head\n");
    assert_eq!(value.runs.iter().map(|run| (run.bold, run.size)).collect::<Vec<_>>(), [(false, Some(12.0))]);
    assert_eq!(text(r"a\v b\v0 c{\*\cs1 d}"), "acd");
}

#[test]
fn only_rich_text_is_accepted() {
    for source in ["", "hello", "{\\rt", "{\\html1 a}", " {\\rtf1 a}"] {
        assert!(parse(source).is_none(), "{source}");
    }
    assert_eq!(parse("{\\rtf1 a} rest {\\b x}").unwrap().text, "a");
    assert_eq!(parse("{\\rtf1 {\\b a").unwrap().text, "a");
    assert!(parse(&format!("{{\\rtf1 {{\\pict {}}}x}}", "a".repeat(2_097_152))).is_none());
}

#[test]
fn depth_text_runs_and_tables_are_bounded() {
    let deep = |depth: usize| format!("{{\\rtf1 {}a", "{".repeat(depth));
    assert_eq!(parse(&deep(255)).unwrap().text, "a");
    assert!(parse(&deep(256)).is_none());
    let exact = "a".repeat(400_000);
    assert_eq!(parse(&format!("{{\\rtf1 {exact}}}")).unwrap().text.len(), 400_000);
    assert!(parse(&format!("{{\\rtf1 {exact}a}}")).is_none());
    let runs = |count: usize| format!("{{\\rtf1 {}}}", "\\b a\\b0 a".repeat(count / 2));
    assert_eq!(parse(&runs(16_384)).unwrap().runs.len(), 16_384);
    assert!(parse(&runs(16_386)).is_none());
    let fonts: String = (0..=4_096).map(|index| format!("{{\\f{index} F{index};}}")).collect();
    let value = parse(&format!("{{\\rtf1{{\\fonttbl{fonts}}}\\f4095 a\\f4096 b}}")).unwrap();
    let names: Vec<_> = value.runs.iter().map(|run| font(&value, run)).collect();
    assert_eq!(names, [Some("F4095"), None]);
    let address = format!("https://t.me/{}", "a".repeat(8_000));
    let most = 2_097_152 / address.len();
    let fields: String = (0..most + 5)
        .map(|index| format!("{{\\field{{\\*\\fldinst{{HYPERLINK \"{address}\"}}}}{{\\fldrslt {index}}}}} "))
        .collect();
    let linked = whole(&format!("{{\\rtf1 {fields}}}")).unwrap();
    assert_eq!(linked.runs.iter().filter(|run| run.link.is_some()).count(), most);
    assert!(linked.text.ends_with(&format!(" {} ", most + 4)));
    let colors = "\\red255;".repeat(4_097);
    let painted = parse(&format!("{{\\rtf1{{\\colortbl{colors}}}\\cf4095 a\\cf4096 b}}")).unwrap();
    assert_eq!(painted.runs.iter().map(|run| run.foreground).collect::<Vec<_>>(), [RED, None]);
}

#[test]
fn work_grows_with_the_length() {
    let long = "z".repeat(40);
    let units = [
        "{",
        "}",
        "{}",
        "\\b\\b0",
        "\\b a\\b0 ",
        "\\'",
        "\\'e9",
        "\\u1055?",
        "\\uc255\\u1 ",
        "\\par ",
        "{\\b a}\\par ",
        "\\bin1 ",
        "\\*",
        "\\",
        "{\\field{\\*\\fldinst{HYPERLINK \"https://t.me\"}}{\\fldrslt a}}",
        "{\\f1 a;}",
        "\\f1",
        &long,
    ];
    let prefixes = [
        "{\\rtf1 ",
        "{\\rtf1{\\fonttbl",
        "{\\rtf1{\\colortbl",
        "{\\rtf1{\\*\\fldinst ",
        "{\\rtf1\\",
        "{\\rtf1\\ansicpg932 ",
    ];
    for prefix in prefixes {
        for unit in units {
            for size in [20_000, 200_000] {
                let source = format!("{prefix}{}", unit.repeat(size / unit.len()));
                assert!(work(source.as_bytes()) <= source.len() * 3 + 16, "{prefix}{unit} {size}");
            }
        }
    }
    let full = 2_097_152 - 16;
    assert!(work(format!("{{\\rtf1 {}", "{".repeat(full)).as_bytes()) <= 256 + 16);
    let toggles = format!("{{\\rtf1 {}", "\\b\\b0".repeat(full / 5));
    assert!(work(toggles.as_bytes()) <= toggles.len() * 2);
}

#[test]
fn damaged_files_never_crash() {
    let body = r#"\pard\qc\f1\fs20 a\b b{\i\ul c}\par{\field{\*\fldinst{HYPERLINK "https://t.me/x"}}{\fldrslt\cf1 link}}\uc1\u-10179?\u-8704?\f2 \'cf\'f0{\pict\bin3 abc}\trowd\cellx9\intbl d\cell\row\'"#;
    let source = format!("{HEAD}{body}}}").into_bytes();
    let is_clean = |value: &RichText| {
        !value.text.contains('\u{fffc}') && value.links.iter().all(|link| link.starts_with("https://"))
    };
    for end in 0..=source.len() {
        let value = rtf::read(&source[..end], true, |_| false);
        assert!(value.is_some() || end < 5, "{end}");
        assert!(value.is_none_or(|value| !value.text.contains('\u{fffc}')), "{end}");
    }
    assert!(is_clean(&rtf::read(&source, true, |_| false).unwrap()));
    let mut seed: u64 = 0x9e37_79b9_7f4a_7c15;
    let mut random = |bound: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % bound as u64) as usize
    };
    let marks = b"{}\\'*;-019 u\0";
    for _ in 0..3_000 {
        let mut bytes = source.clone();
        for _ in 0..=random(8) {
            let place = random(bytes.len());
            match random(4) {
                0 => bytes[place] = random(256) as u8,
                1 => bytes[place] = marks[random(marks.len())],
                2 => {
                    bytes.remove(place);
                }
                _ => bytes.insert(place, marks[random(marks.len())]),
            }
        }
        let value = rtf::read(&bytes, true, |_| false);
        assert!(value.is_none_or(|value| !value.text.contains('\u{fffc}')));
        assert!(work(&bytes) <= bytes.len() * 2 + 16);
    }
}

#[test]
fn east_asian_pages_are_read() {
    for (page, bytes, expected) in [
        (932, r"\'93\'fa\'96\'7b\'b1", "日本ｱ"),
        (936, r"\'d6\'d0\'ce\'c4", "中文"),
        (949, r"\'c7\'d1\'b1\'db", "한글"),
        (950, r"\'a4\'a4\'a4\'e5", "中文"),
    ] {
        assert_eq!(parse(&format!("{{\\rtf1\\ansicpg{page} {bytes}}}")).unwrap().text, expected, "{page}");
    }
    let fonts = r"{\rtf1\ansi\deff0{\fonttbl{\f0\fcharset0 A;}{\f1\fcharset128 B;}}";
    let value = parse(&format!(r"{fonts}\f1\'93\'fa\b x\'96\'7b\plain y\f1\'93\b a}}")).unwrap();
    assert!(value.text.starts_with("日x本y") && value.text.ends_with('a'), "{}", value.text);
    assert_eq!(pieces(&value, |run| run.bold), ["x本", "a"]);
}

#[test]
fn skipped_runs_and_packed_control_words() {
    let skipped = format!("{{\\pict\\pngblip {}}}", "abcdef0123456789".repeat(500));
    let unknown = r"{\*\averylongunknowncontrolword12345 hidden text}";
    let doc = format!(
        "{HEAD}{skipped}{unknown}{}",
        r"\pard\f0\fs24\cf1 Hello\u8212? world\emdash plain ASCII run {\b bold} \u-10179?after\bin2 XYok\par}"
    );
    let value = parse(&doc).unwrap();
    assert_eq!(value.text, "Hello— world—plain ASCII run bold \u{fffd}afterok\n");
    assert_eq!(pieces(&value, |run| run.bold), ["bold"]);
    assert_eq!(pieces(&value, |run| run.foreground == RED).concat(), value.text);
    assert!(work(doc.as_bytes()) <= doc.len() * 2 + 16);
    let exact = r"{\rtf1{\colortbl;\red0\green0\blue0;}{\*\expandedcolortbl;\csgenericrgb\c50000\c25000\c100000\c100000;}\cf1 tinted}";
    let tinted = parse(exact).unwrap();
    assert_eq!(tinted.text, "tinted");
    assert_eq!(tinted.runs[0].foreground, Some([0.5, 0.25, 1.0, 1.0]));
    assert_eq!(text(r"\u-10179?\u-8704?|\u-10179?\b x\b0|\u-10179?"), "😀|\u{fffd}x|\u{fffd}");
    assert_eq!(text(r"\u-10179?\u-4?\u-8704?"), "😀");
    assert_eq!(whole(&format!(r"{HEAD}\u-10179?\u-4?\u-8704?}}")).unwrap().text, "\u{fffd}\u{fffc}\u{fffd}");
    let edges = "\u{80}\u{7ff}\u{800}\u{d7ff}\u{e000}\u{ffff}";
    assert_eq!(text(r"\u128?\u2047?\u2048?\u55295?\u57344?\u65535?"), edges);
}
