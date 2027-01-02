mod common;
#[path = "common/source.rs"]
mod source;

use common::{Case, compare};
use source::{Source, addresses};
use telegram_document_text::html::{self, Html, style};

#[test]
fn inline_containers_keep_item_and_row_breaks() {
    for (data, expected) in [
        ("x<ul style='display:inline'><li>A<li>B</ul>c", "x\n• A\n• B\nc"),
        ("<table><tr style='display:inline'><td>1<td>2<tr style='display:inline'><td>3<td>4</table>b", "1\t2\n3\t4\nb"),
        ("a<table style='display:inline'><tr><td>1<td>2<tr><td>3<td>4</table>b", "a\n1\t2\n3\t4\nb"),
    ] {
        for sanitized in [false, true] {
            let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
            assert_eq!(String::from_utf8(result.text).unwrap(), expected);
        }
    }
}

#[test]
fn inline_div_stays_on_the_surrounding_line() {
    for sanitized in [false, true] {
        let data = b"Page <div style='display:inline'><b>1</b></div> of 64<div>Next</div>";
        let result = html::read(data, sanitized, |_| false).unwrap();
        assert_eq!(result.text, b"Page 1 of 64\nNext\n");
    }
}

#[test]
fn inline_block_stays_in_the_sentence_before_a_plain_div() {
    for display in ["inline-block", "inline flow-root", "flow-root inline"] {
        let data = format!("Total: <div style='display:{display}'>25</div> EUR<div>Next</div>");
        for sanitized in [false, true] {
            assert_eq!(html::read(data.as_bytes(), sanitized, |_| false).unwrap().text, b"Total: 25 EUR\nNext\n");
        }
    }
}

#[test]
fn chromium_editable_text_keeps_adjacent_spaces() {
    let data = br#"<div id="edit" contenteditable="true" style="white-space: break-spaces;">SKU  42</div>"#;
    for sanitized in [false, true] {
        assert_eq!(html::read(data, sanitized, |_| false).unwrap().text, b"SKU  42\n");
    }
}

#[test]
fn preserve_wrap_keeps_spaces_and_line_breaks_in_either_order() {
    for value in ["preserve wrap", "wrap preserve", "nowrap preserve"] {
        let data = format!("<span style='white-space:{value}'>Gate  A\nRow  2</span>");
        for sanitized in [false, true] {
            assert_eq!(html::read(data.as_bytes(), sanitized, |_| false).unwrap().text, b"Gate  A\nRow  2");
        }
    }
    let bad = b"<span style='white-space:preserve wrap nowrap'>A  B</span>";
    assert_eq!(html::read(bad, true, |_| false).unwrap().text, b"A B");
}

#[test]
fn wrapping_does_not_change_how_pasted_white_space_collapses() {
    for (mode, expected) in [
        ("preserve-breaks", "Gate A\nRow 2"),
        ("break-spaces", "Gate  A\nRow  2"),
        ("collapse", "Gate A Row 2"),
    ] {
        let parent = if mode == "collapse" { "pre" } else { "normal" };
        for wrap in ["wrap", "nowrap"] {
            for value in [format!("{mode} {wrap}"), format!("{wrap} {mode}")] {
                let data = format!(
                    "<span style='white-space:{parent}'><span style='white-space:{value}'>Gate  A\nRow  2</span></span>"
                );
                for sanitized in [false, true] {
                    let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
                    assert_eq!(result.text, expected.as_bytes(), "{value}");
                }
            }
        }
    }
}

#[test]
fn pre_line_collapses_spaces_but_keeps_line_breaks() {
    let data = b"<span style='white-space:pre-line'>Room  \t1  \r\n  Floor   2&#10;&NewLine;Desk <b>A   B</b></span>";
    for sanitized in [false, true] {
        let result = html::read(data, sanitized, |_| false).unwrap();
        assert_eq!(result.text, b"Room 1\nFloor 2\n\nDesk A B");
        let list = b"<ul><li style='white-space:pre-line'>\n  One\n</li><li style='white-space:pre-line'>\n  Two\n</li></ul>";
        let result = html::read(list, sanitized, |_| false).unwrap();
        assert_eq!(result.text, "•\nOne\n•\nTwo\n".as_bytes());
        let table = b"<div style='white-space:pre-line'><table><tr><td>\n  One\n</td><td>\n  Two\n</td></tr></table></div>";
        let result = html::read(table, sanitized, |_| false).unwrap();
        assert_eq!(result.text, b"One\tTwo\n");
    }
}

#[test]
fn break_spaces_longhand_keeps_tabs_and_line_breaks() {
    let data = b"<span style='white-space-collapse:break-spaces'>A\tB\r\nC  D</span>";
    for sanitized in [false, true] {
        assert_eq!(html::read(data, sanitized, |_| false).unwrap().text, b"A\tB\nC  D");
    }
}

#[test]
fn lower_greek_lists_continue_after_omega_and_count_backwards() {
    let data = b"<ol style='list-style-type:lower-greek'><li>First<li>Second</ol>\
                 <ol style='list-style:lower-greek' start='24'><li>A<li>B<li>C</ol>\
                 <ol style='list-style-type:lower-greek' reversed start='2'><li>D<li>E<li>F</ol>";
    for sanitized in [false, true] {
        let result = html::read(data, sanitized, |_| false).unwrap();
        assert_eq!(result.text, "α. First\nβ. Second\nω. A\nαα. B\nαβ. C\nβ. D\nα. E\n0. F\n".as_bytes());
    }
}

#[test]
fn padded_list_markers_keep_their_minimum_width() {
    let data = br#"<ol style="list-style-type:decimal-leading-zero" start="-1"><li>A<li>B<li>C<li value="9">D<li>E</ol>"#;
    for sanitized in [false, true] {
        let result = html::read(data, sanitized, |_| false).unwrap();
        assert_eq!(result.text, b"-1. A\n00. B\n01. C\n09. D\n10. E\n");
    }
}

#[test]
fn libreoffice_clipboard_keeps_list_labels_and_levels() {
    let data = b"<ol>
\t<li><p style=\"margin-bottom: 0in\">Sign the form</p>
\t<ol type=\"a\">
\t\t<li><p style=\"margin-bottom: 0in\">Name</p></li>
\t\t<li><p style=\"margin-bottom: 0in\">Date</p></li>
\t</ol>
\t<li><p>Pay the fee</p></li>
</ol>
<ul>
\t<li><p>Water is H<sub>2</sub>O</p></li>
</ul>";
    let expected = "1. Sign the form\n  a. Name\n  b. Date\n2. Pay the fee\n• Water is H2O\n";
    for sanitized in [false, true] {
        assert_eq!(html::read(data, sanitized, |_| false).unwrap().text, expected.as_bytes());
    }
}

#[test]
fn reversed_lists_start_at_their_own_item_count() {
    let data = b"<ol reversed><li>Third<!-- <li> -->\
        <ol reversed><li>Inner<li>Last</ol><li hidden>Hidden<li>Second<li value='7'>Reset</ol>\
        <ol reversed start='4'><li>Four<li>Three</ol>";
    let expected = b"3. Third\n  2. Inner\n  1. Last\n2. Second\n7. Reset\n4. Four\n3. Three\n";
    for sanitized in [false, true] {
        assert_eq!(html::read(data, sanitized, |_| false).unwrap().text, expected);
    }
}

#[test]
fn clipboard_lists_keep_explicit_numbers_and_plain_markers() {
    let data = br#"<ol start="2"><li><p><b>Read the chart</b></p></li><li value="4">Next</li><li hidden>Hidden</li><li style="display:block">Aside</li><li>Last</li></ol><ul><li style="list-style:none">Plain</li><li style="list-style-type:circle">Circle</li></ul>"#;
    let result = html::read(data, true, |_| false).unwrap();
    assert_eq!(result.text, "2. Read the chart\n4. Next\nAside\n5. Last\nPlain\n◦ Circle\n".as_bytes());
    let bold: Vec<_> =
        result.runs.iter().filter(|run| run.style & style::BOLD != 0).map(|run| (run.location, run.length)).collect();
    assert_eq!(bold, [(3, 14)]);
}

const TAGS: &str = "p¦p¦p¦div¦div¦b¦b¦b¦i¦u¦s¦a¦a¦a¦span¦span¦table¦table¦tr¦tr¦td¦td¦td¦th¦tbody¦thead¦tfoot¦caption¦ul¦ol¦li¦li\
¦dl¦dt¦dd¦pre¦pre¦select¦option¦optgroup¦button¦h1¦h2¦nobr¦em¦strong¦code¦hr¦br¦br¦address¦menu¦center¦blockquote¦cite¦del\
¦ins¦strike¦font¦html¦body¦head¦title¦script¦style¦svg¦embed¦noscript¦img¦link¦meta¦frameset¦input¦col¦wbr¦basefont¦x-y¦P¦Td";
const ENDS: &str = ">¦>¦>¦>¦>¦>¦/>¦ >¦ / >¦";
const TEXT: &str = "a¦b¦word¦x y¦1¦é¦漢字¦ж¦😀¦a  b¦ lead¦trail ¦\n¦ ¦  ¦\t¦ \n ¦\u{301}¦\u{600}¦\u{200d}¦\u{a0}¦a\u{feff}¦\r¦\r\n¦\0\
¦\u{b}¦\u{c}¦e\u{301}¦\u{212b}¦½";
const REFERENCES: &str = "&amp;¦&amp¦&lt;¦&lt¦&nbsp;¦&copy¦&copyx¦&copyx;¦&copy=¦&AMP¦&QUOT;¦&apos¦&apos;¦&notit;¦&notin;¦&thetasym;\
¦&alefsym;¦&hellip¦&#65;¦&#65¦&#x41;¦&#X41¦&#x¦&#;¦&#0;¦&#13;¦&#10;¦&#32;¦&#9;¦&#128;¦&#x80¦&#x9f;¦&#x81;¦&#xD800;¦&#x110000;\
¦&#99999999999999999999;¦&#x1F44D;¦&#768;¦&¦&&amp;¦&frac12x¦&frac123¦&sup12;¦&#xFFFC;¦&#xFFFC;&#768;¦&#xFFFC;&zwj;¦&szlig¦&ETH";
const MARKUP: &str = "<!-- x -->¦<!-->¦<!--->¦<!-- a -- > b -->¦<!-- a --!> ¦<!--¦<!----!>¦-->¦<!d>¦<!¦<?x?>¦</ >¦</>¦</¦<¦<1>¦<é>\
¦<![CDATA[x]]>¦<!--a--b-->¦<script>a<b</script>¦<script>¦</script >¦<style>p{}</STYLE/>¦<title>t</title>¦<head>¦</head>\
¦<head><meta x><title>a</title><script>'</head>'</script>¦<head> text¦<head><!-- </head> --><b>¦</scripty>¦<head></body><link>";
const LINKS: &str = "http://a.b/c¦https://e.com/ж?a=1&amp;b&copy=2&lt;¦HTTP://A.B¦tg://resolve?domain=x¦TG:x¦tg:¦mailto:x@y.z\
¦javascript:alert(1)¦¦ http://a.b¦http://a b¦http://¦http:///x¦https://a.b:80/x¦https://u:p@a.b/¦http://[::1]/¦http://a.b/%zz\
¦http://a.b/%41¦http://a.b/#a#b¦/x¦//a.b¦http:x¦https://é.com/¦https://e\u{301}.com/¦https://a_b.c¦h¦http://a.b/é\
¦http://a.b/e\u{301}¦http://a.b\\c¦http://a..b/";
const HIDDEN: &str = "¦until-found¦UNTIL-FOUND¦until-found ¦until&#45;found¦x¦until-foun\u{64}\u{301}";
const CLASSES: &str = "Apple-interchange-newline¦x Apple-interchange-newline y¦apple-interchange-newline¦>¦<b>¦a/";
const DISPLAY: &str = "none¦NONE¦block¦inline block¦block flow¦block inline¦none none¦var(--x)¦var(--\u{301}¦env(x)¦\u{600}var(--x)\
¦table¦bogus¦flex flex¦¦none!important¦none ! important¦none!importan¦no\\ne¦n\\6fne¦\\6e one¦\\00006eone¦none/**/¦none/*x\
¦/*/none*/block¦none\u{a0}¦-webkit-box¦\\é";
const FONT: &str = "bold 12px Arial¦italic bold 12px/30px Georgia, serif¦12px a¦12px¦inherit¦unset¦initial¦menu¦bold bold 12px a\
¦italic oblique 12px a¦normal normal normal normal 12px a¦normal normal normal normal normal 12px a¦700 12px a¦+700 12px a\
¦599 12px a¦1001 12px a¦12px / 3 a¦bold 12px /3 a¦bold 12px/3¦bold 12px 3a¦bold 12px \u{301}a¦bold 12px\u{301} a¦bold 1\u{301}2px a\
¦bold ½px a¦bold 一px a¦bold 1.\u{301}5em a¦bold px a¦bold .px a¦bold LARGE A¦bold larger/2 a¦bold 12px var(--a)\
¦bold 12px a var(\u{301}¦bold 12px a var(\u{903}¦bold 12px\u{600} a¦bold 12px /\u{301} a¦bold 12px/a/b c¦bold  \t 12px \n a";
const WEIGHT: &str =
    "bold¦bolder¦lighter¦normal¦600¦599¦+600¦-1¦99999999999999999999¦bold x¦x bold¦¦6\\30 0¦bold!important¦6 00¦+";
const SLANT: &str = "italic¦oblique¦normal¦oblique 10deg¦x¦¦italic!important¦normal!IMPORTANT";
const DECORATION: &str = "underline¦line-through¦underline line-through¦none¦¦underline!important¦underline dotted red\
¦url(a;b) underline¦url( 'a;b') underline¦url(\"a) underline¦(a;b) underline¦'a\nb' underline¦[;] underline";
const SPACE: &str =
    "pre¦pre-wrap¦normal¦nowrap¦inherit¦unset¦preserve nowrap¦preserve  nowrap¦preserve nowrap x¦x¦¦pre!important";
const PROPERTIES: [(&str, &str); 8] = [
    ("display", DISPLAY),
    ("font", FONT),
    ("font", FONT),
    ("font-weight", WEIGHT),
    ("font-style", SLANT),
    ("text-decoration", DECORATION),
    ("white-space", SPACE),
    ("white-space-collapse", SPACE),
];

fn css(source: &mut Source) -> String {
    let count = 1 + source.random.below(3);
    let rules = (0..count).map(|_| {
        let (name, values) = PROPERTIES[source.random.below(PROPERTIES.len())];
        let colon = source.pick(":¦:¦: ¦ : ¦:/**/");
        format!("{name}{colon}{}", source.pick(values))
    });
    rules.collect::<Vec<_>>().join(";")
}

fn attribute(source: &mut Source) -> String {
    let (key, value) = match source.random.below(10) {
        0..4 => ("style", css(source)),
        4..8 => ("href", source.pick(LINKS).to_owned()),
        8 => ("hidden", source.pick(HIDDEN).to_owned()),
        _ => ("class", source.pick(CLASSES).to_owned()),
    };
    match source.random.below(12) {
        0..6 => format!(" {key}=\"{value}\""),
        6..9 => format!(" {key}='{value}'"),
        9 => format!("/{} = {value}", key.to_uppercase()),
        10 => format!(" {key}"),
        _ => format!(" {key}=\"{value}"),
    }
}

fn tag(source: &mut Source) -> String {
    let is_closing = source.random.below(5) < 2;
    let attributes = match is_closing {
        true => 0,
        false => source.random.below(6) / 3,
    };
    let attributes: String = (0..attributes).map(|_| attribute(source)).collect();
    let slash = if is_closing { "/" } else { "" };
    format!("<{slash}{}{attributes}{}", source.pick(TAGS), source.pick(ENDS))
}

fn page(source: &mut Source, most: usize) -> String {
    let count = 1 + source.random.below(most);
    (0..count)
        .map(|_| match source.random.below(20) {
            0..11 => tag(source),
            11..17 => source.pick(TEXT).to_owned(),
            17 | 18 => source.pick(REFERENCES).to_owned(),
            _ => source.pick(MARKUP).to_owned(),
        })
        .collect()
}

fn random_cases() -> Vec<Case> {
    let mut source = Source::new(4495);
    let mut cases = Vec::new();
    for index in 0..4000 {
        let mode = format!("html:{}", index % 2);
        let styled = format!(
            "{}<{} style=\"{}\">a  b\n<u>c</u>",
            source.pick("¦<b>¦<pre>¦<p>a"),
            source.pick("b¦i¦span¦table¦pre¦p¦a¦td¦br"),
            css(&mut source),
        );
        let first = source.pick(LINKS);
        let second = source.pick(LINKS);
        let linked = format!("<a href=\"{first}\">x<b><a href='{second}'>y </b>z</a>");
        let mut inputs = vec![page(&mut source, 30).into_bytes(), styled.into_bytes(), linked.into_bytes()];
        if index % 4 < 2 {
            let page = page(&mut source, 20);
            inputs.push(source.damaged(page));
        }
        if index % 500 < 2 {
            let page = page(&mut source, 12);
            inputs.extend((0..=page.len()).map(|end| page.as_bytes()[..end].to_vec()));
        }
        cases.extend(inputs.into_iter().map(|input| (mode.clone(), input)));
    }
    cases
}

fn limit_cases() -> Vec<Case> {
    let mut cases = Vec::new();
    let mut add = |mode: usize, limit: usize, input: &dyn Fn(usize) -> String| {
        for count in [limit - 1, limit, limit + 1] {
            cases.push((format!("html:{mode}"), input(count).into_bytes()));
        }
    };
    add(1, 2_097_152, &|count| format!("<!--{}-->a", "x".repeat(count - 8)));
    for (mode, units) in [(1, 400_000), (0, 1 << 20)] {
        add(mode, units, &|count| "a".repeat(count - 2) + "😀");
        add(mode, units, &|count| "é".repeat(count - 1) + " b");
        add(mode, units, &|count| "a".repeat(count - 1) + "<p>");
    }
    add(1, 400_000, &|count| format!("<td>{}<td>", "a".repeat(count - 1)).replacen("<td>", "<table><td>", 1));
    add(1, 8_000, &|count| "<br>".repeat(count));
    add(1, 8_000, &|count| "<b>a</b>c".repeat(count / 2) + &"<img>".repeat(count % 2));
    for tag in ["<b>", "<div>", "<ul>", "<span hidden>"] {
        add(1, 64, &|count| tag.repeat(count) + "a");
        add(0, 61, &|count| tag.repeat(count) + "<table><tr>a<td>b");
    }
    add(1, 64, &|count| format!("<{}>a", "x".repeat(count)));
    add(1, 64, &|count| format!("<b {}=\"x\" hidden>a", "k".repeat(count)));
    add(1, 32, &|count| format!("<b {}=\"x\" hidden>a", "é".repeat(count)));
    for letter in ["a", "é", "漢", "😀"] {
        add(1, 8_192, &|count| format!("<b alt='{}' hidden>a", letter.repeat(count)));
    }
    for mode in [0, 1] {
        add(mode, 8_192, &|count| format!("<a href='http://a.b/{}'>a", "p".repeat(count - 11)));
        add(mode, 4_090, &|count| format!("<a href='http://a.b/{}'>a", "é".repeat(count)));
    }
    add(1, 3, &|count| format!("<p>{}</p>x{}", "<b>".repeat(count), "</b>y".repeat(count)));
    add(1, 16, &|count| {
        const NAMES: [&str; 11] = ["b", "i", "s", "em", "strong", "big", "small", "tt", "code", "font", "nobr"];
        let open = |index: usize| {
            let slant = ["normal", "italic"][index / NAMES.len()];
            format!("<{} style='font-style:{slant}'>", NAMES[index % NAMES.len()])
        };
        format!("<p><u>{}</p>x", (1..count).map(open).collect::<String>())
    });
    add(1, 30, &|count| format!("a&yen{};b", "a".repeat(count)));
    add(1, 5, &|count| format!("<b style='display:\\{}6eone'>a", "0".repeat(count)));
    cases
}

fn answer(html: Option<Html>) -> Vec<u8> {
    let Some(html) = html else {
        return b"-".to_vec();
    };
    let mut answer = format!("{} ", html.text.len()).into_bytes();
    answer.extend_from_slice(&html.text);
    answer.push(b' ');
    for run in &html.runs {
        let flag = |flag: u8| if run.style & flag == 0 { "-" } else { "1" };
        let look = run.style & (style::BOLD | style::ITALIC);
        answer.extend_from_slice(
            format!(
                "\n{} {} - - {look} {} {} - - ",
                run.location,
                run.length,
                flag(style::UNDERLINE),
                flag(style::STRIKETHROUGH),
            )
            .as_bytes(),
        );
        match run.link {
            Some(link) => {
                let link = &html.links[link.range()];
                answer.extend_from_slice(format!("{} ", link.len()).as_bytes());
                answer.extend_from_slice(link);
            }
            None => answer.push(b'-'),
        }
        answer.extend_from_slice(b" - ");
    }
    answer
}

fn compare_with_swift(name: &str, cases: &[Case]) {
    let addresses = addresses("html-addresses");
    compare(name, cases, |mode, input| {
        answer(html::read(input, mode == "html:1", |address| addresses[address] == b"1"))
    });
}

#[test]
fn random_pages_match_swift() {
    compare_with_swift("html", &random_cases());
}

#[test]
fn limits_match_swift() {
    compare_with_swift("html-limits", &limit_cases());
}

#[test]
fn a_table_whose_cells_hold_paragraphs_keeps_its_rows() {
    let docs = "<table><tbody><tr><td><p dir=\"ltr\"><span>a</span></p></td><td><p dir=\"ltr\"><span>b</span></p></td></tr>\
<tr><td><p dir=\"ltr\"><span>c</span></p></td><td><p dir=\"ltr\"><span>d</span></p></td></tr></tbody></table>";
    let word = "<table>\n <tr>\n  <td><p class=MsoNormal>a<o:p></o:p></p></td>\n  <td><p class=MsoNormal>b<o:p></o:p></p></td>\n </tr>\n</table>";
    let two = "<table><tr><td><p>a</p><p>b</p></td><td><p><br></p></td><td><div>c</div></td></tr></table>";
    let bold = "<table><tr><td><div><b>a</b><br></div></td><td>b</td></tr></table>";
    check_tables(&[(docs, "a\tb\nc\td\n"), (word, "a\tb\n"), (two, "a\nb\t\tc\n"), (bold, "a\tb\n")]);
}

#[test]
fn a_table_with_empty_cells_or_a_table_inside_keeps_its_rows() {
    let first = "a<table><tr><td></td><td>b</td></tr><tr><td></td><td>c</td></tr></table>";
    let last =
        "<table><tr><td>a</td><td></td></tr><tr><td>b</td><td><p></p></td></tr><tr><td>c</td><td></td></tr></table>d";
    let inside = "<table><tr><td>a<table><tr><td>b<td>c</table><td>d</table>";
    let after = "<table><tr><td><table><tr><td>a</table><p>b</p><td>c</table>";
    check_tables(&[
        (first, "a\n\tb\n\tc\n"),
        (last, "a\t\nb\t\nc\t\nd"),
        (inside, "a\nb\tc\n\td\n"),
        (after, "a\nb\tc\n"),
    ]);
}

#[test]
fn a_cell_after_a_merged_cell_stays_in_its_column() {
    let wikipedia = r#"<table class="wikitable" style="text-align: center;">
<tbody><tr><th>col1</th><th>col2</th><th>col3</th><th>col4</th></tr>
<tr>
<th>row1</th>
<td colspan="2">A
<!-- column counting: cell 'B' can not exist --></td>
<td>C</td></tr>
<tr>
<th>row2</th>
<td>AA</td>
<td>BB</td>
<td>CC</td></tr>
</tbody></table>"#;
    let headers = "<table><tr><th colspan=3><p>A</p></th><th>B</th><th colspan=2>C</th></tr>\
<tr><td colspan=0>D</td><td>E</td></tr></table>";
    check_tables(&[
        (wikipedia, "col1\tcol2\tcol3\tcol4\nrow1\tA\t\tC\nrow2\tAA\tBB\tCC\n"),
        (headers, "A\t\t\tB\tC\nD\tE\n"),
    ]);
}

#[test]
fn a_cell_below_a_vertical_merge_stays_under_its_heading() {
    let table = "<table><tr><td>A<td rowspan=2>B<td>C<tr><td>D<td>F<tr><td>G<td>H<td>I</table>";
    check_tables(&[(table, "A\tB\tC\nD\t\tF\nG\tH\tI\n")]);
}

#[test]
fn vertical_merges_keep_columns_with_paragraphs_hidden_cells_and_nested_tables() {
    let combined = "<table><tr><th rowspan=2 colspan=2>A<th>B<tr><td hidden>Z<td><p>C</p><td>D</table>";
    let inside = "<table><tr><td>A<td rowspan=2 colspan=2>B<td>C<tr><td><p>D</p><td>F</table>";
    let nested = "<table><tr><td rowspan=2>A<td><table><tr><td rowspan=2>X<td>Y<tr><td>Z</table><tr><td>B</table>";
    let hidden = "<table><tr><td rowspan=3 hidden>X<td>A<td rowspan=2>B<tr><td>C<tr><td>D</table>";
    let adjacent = "<table><tr><td rowspan=3>A<td rowspan=2>B<td>C<tr><td>D<tr><td>E<td>F</table>";
    check_tables(&[
        (combined, "A\t\tB\n\t\tC\tD\n"),
        (inside, "A\tB\t\tC\nD\t\t\tF\n"),
        (nested, "A\tX\tY\n\tZ\n\tB\n"),
        (hidden, "A\tB\nC\nD\n"),
        (adjacent, "A\tB\tC\n\t\tD\n\tE\tF\n"),
    ]);
}

#[test]
fn vertical_merges_stop_at_row_groups_and_keep_utf16_ranges() {
    let input = "<table><thead><tr><th rowspan=9>H<th>I<tbody><tr><td ROWSPAN=' +&#48;'>😀<td>A\
                 <tr><td><b>B</b><tr><td><a href='https://example.org'>C</a>\
                 <tbody><tr><td rowspan=bad>D<tr><td>E<tfoot><tr><td>F</table>";
    for sanitized in [false, true] {
        let html = html::read(input.as_bytes(), sanitized, |_| true).unwrap();
        assert_eq!(String::from_utf8_lossy(&html.text), "H\tI\n😀\tA\n\tB\n\tC\nD\nE\nF\n");
        let bold: Vec<_> =
            html.runs.iter().filter(|r| r.style == style::BOLD).map(|r| (r.location, r.length)).collect();
        assert_eq!(bold, [(10, 1)]);
        let link = html.runs.iter().find(|r| r.link.is_some()).unwrap();
        assert_eq!((link.location, link.length), (13, 1));
        assert_eq!(&html.links[link.link.unwrap().range()], b"https://example.org");
    }
}

#[test]
fn repeated_vertical_merges_respect_the_text_limit() {
    let input = format!("<table><tr><td colspan=1000 rowspan=0>A{}</table>", "<tr><td>B".repeat(400));
    assert!(html::read(input.as_bytes(), true, |_| false).is_none());
    assert_eq!(html::read(input.as_bytes(), false, |_| false).unwrap().text.len(), 2 + 400 * 1002);
}

fn check_tables(tables: &[(&str, &str)]) {
    for (input, expected) in tables {
        for sanitized in [false, true] {
            let html = html::read(input.as_bytes(), sanitized, |_| false).unwrap();
            assert_eq!(String::from_utf8_lossy(&html.text), *expected, "{input}");
        }
    }
}

#[test]
fn a_second_mark_at_the_start_goes_except_on_apple() {
    let html = html::read("\u{feff}\u{feff}a".as_bytes(), true, |_| false).unwrap();
    let kept = if cfg!(target_vendor = "apple") { "\u{feff}a" } else { "a" };
    assert_eq!(html.text, kept.as_bytes());
}

#[test]
fn raw_line_endings_are_joined_before_decoding_references() {
    let source = b"<pre>\r\nx\ry\r\nz&#13;w</pre><a href='a\r\nb&#13;c'>link</a>";
    let html = html::read(source, false, |_| false).unwrap();
    assert_eq!(html.text, b"x\ny\nz\rw\nlink");
    assert_eq!(html.links, b"a\nb\rc");
    let value = "\r\n".repeat(8192);
    for (tail, expected) in [("", b"ok".as_slice()), ("x", b"")] {
        let input = format!("<a title='{value}{tail}' href='ok'>x</a>");
        assert_eq!(html::read(input.as_bytes(), false, |_| false).unwrap().links, expected);
    }
}

#[test]
fn emoji_that_a_web_page_draws_as_pictures_stay_in_the_text() {
    let source = concat!(
        "<p>Hi <img class=\"emoji\" alt=\"\u{1f600}\" src=\"a.png\"> <b><img alt='&#x1F44D;&#x1F3FD;'></b>",
        " <IMG ALT=\"\u{1f1eb}\u{1f1f7}\"><img alt=\"Profile photo\"><img alt=\"7\"><img alt=\"\"></p>",
    );
    for is_sanitized in [false, true] {
        let html = html::read(source.as_bytes(), is_sanitized, |_| false).unwrap();
        assert_eq!(String::from_utf8(html.text).unwrap(), "Hi \u{1f600} \u{1f44d}\u{1f3fd} \u{1f1eb}\u{1f1f7}\n");
    }
}

#[test]
fn hidden_text_can_have_visible_children_but_display_none_cannot() {
    let source = concat!(
        "Price: <span style='visibility:hidden'>30<b>0</b><span style='visibility:visible'>20</span>0</span> EUR",
        "<span style='display:none'><span style='visibility:visible'>99</span></span>",
        "<br style='visibility:hidden'><span style='visibility:hidden'><img style='visibility:visible' alt='😀'></span>"
    );
    for sanitized in [false, true] {
        let doc = html::read(source.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(doc.text, "Price: 20 EUR😀".as_bytes());
        let price = b"Price: <span style='visibility:hidden'>30</span>20 EUR";
        assert_eq!(html::read(price, sanitized, |_| false).unwrap().text, b"Price: 20 EUR");
        let list = b"<ol reversed><li>A<li style='visibility:hidden'>B<li>C</ol>";
        assert_eq!(html::read(list, sanitized, |_| false).unwrap().text, b"3. A\n1. C\n");
    }
}

#[test]
fn a_hidden_emoji_picture_is_not_pasted() {
    for (attributes, text) in [
        ("style='display:none'", "AB\n"),
        ("style='visibility:hidden'", "AB\n"),
        ("hidden", "AB\n"),
        ("hidden style='display:inline'", "A\u{1f600}B\n"),
        ("hidden='until-found'", "A\u{1f600}B\n"),
        ("style='display:block'", "A\u{1f600}B\n"),
    ] {
        let source = format!("<p>A<img alt='\u{1f600}' {attributes}>B</p>");
        for is_sanitized in [false, true] {
            let html = html::read(source.as_bytes(), is_sanitized, |_| false).unwrap();
            assert_eq!(String::from_utf8(html.text).unwrap(), text, "{attributes}");
        }
    }
}

#[test]
fn initial_resets_only_the_named_font_property() {
    let source = concat!(
        "<strong><em>A<span style='font-weight:initial'>😀</span>",
        "<span style='font-style:INITIAL!important; font-style:italic'>B</span>C</em></strong>"
    );
    let both = style::BOLD | style::ITALIC;
    for sanitized in [false, true] {
        let doc = html::read(source.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(doc.text, "A😀BC".as_bytes());
        let runs: Vec<_> = doc.runs.iter().map(|r| (r.location, r.length, r.style)).collect();
        assert_eq!(runs, [(0, 1, both), (1, 2, style::ITALIC), (3, 1, style::BOLD), (4, 1, both)]);
    }
}

#[test]
fn inherited_font_properties_use_the_parent_instead_of_the_tag_or_an_earlier_declaration() {
    for reset in ["inherit", "unset"] {
        let source = format!(
            "<strong style='font-weight:{reset}'>A</strong><em style='font-style:{reset}'>B</em>\
             <strong><em><span style='font:normal 12px Arial; font-weight:{reset}; font-style:{reset}'>C</span></em></strong>"
        );
        for sanitized in [false, true] {
            let doc = html::read(source.as_bytes(), sanitized, |_| false).unwrap();
            assert_eq!(doc.text, b"ABC");
            let runs: Vec<_> = doc.runs.iter().map(|r| (r.location, r.length, r.style)).collect();
            assert_eq!(runs, [(0, 2, 0), (2, 1, style::BOLD | style::ITALIC)], "{reset}");
        }
    }
}

#[test]
fn fractional_font_weights_use_the_same_bold_threshold() {
    let source = b"<span style='font-weight:750.5'>Total</span><b style='font-weight:599.5'> tax</b>\
                   <span style='font:600.0 16px Arial'> due</span>";
    for sanitized in [false, true] {
        let doc = html::read(source, sanitized, |_| false).unwrap();
        assert_eq!(doc.text, b"Total tax due");
        let runs: Vec<_> = doc.runs.iter().map(|r| (r.location, r.length, r.style)).collect();
        assert_eq!(runs, [(0, 5, style::BOLD), (5, 4, 0), (9, 4, style::BOLD)]);
    }
}

#[test]
fn an_oblique_angle_belongs_to_the_font_style() {
    for sanitized in [false, true] {
        for angle in ["12deg", "-0.1turn", "0.3rad", "100grad"] {
            let data = format!("<span style='font:oblique {angle} bold 16px Arial'>Warning</span>");
            let doc = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
            assert_eq!(doc.runs[0].style, style::ITALIC | style::BOLD);
        }
        for font in ["oblique 91deg bold 16px Arial", "italic 12deg bold 16px Arial", "oblique 12deg bold 16px"] {
            let data = format!("<span style='font:{font}'>Warning</span>");
            let doc = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
            assert_eq!(doc.runs[0].style, 0, "{font}");
        }
    }
}

#[test]
fn font_resets_must_stand_alone() {
    let source = b"<b style='font-weight:initial bold'>A</b><i style='font:unset 12px Arial'>B</i>";
    for sanitized in [false, true] {
        let doc = html::read(source, sanitized, |_| false).unwrap();
        assert_eq!(doc.text, b"AB");
        let runs: Vec<_> = doc.runs.iter().map(|r| (r.location, r.length, r.style)).collect();
        assert_eq!(runs, [(0, 1, style::BOLD), (1, 1, style::ITALIC)]);
    }
}

#[test]
fn every_named_entity_is_read_in_text_and_links() {
    let source = "<p>a&vert;b &lbrace;x&rbrace; &ast; &NotEqualTilde; &notinva;&Tab; &NewLine;c</p>";
    let page = html::read(source.as_bytes(), false, |_| false).unwrap();
    assert_eq!(String::from_utf8(page.text).unwrap(), "a|b {x} * \u{2242}\u{338} \u{2209} c\n");
    let page = html::read(b"<p>&vert &nope; &notit; &copyx</p>", false, |_| false).unwrap();
    assert_eq!(String::from_utf8(page.text).unwrap(), "&vert &nope; &notit; \u{a9}x\n");
    let link = html::read(b"<a href='https://e.org/&lowbar;?a&vert=1'>x</a>", false, |_| true).unwrap();
    assert_eq!(link.links, b"https://e.org/_?a&vert=1");
}

#[test]
fn neighbours_that_css_puts_on_separate_lines_do_not_join_into_one_word() {
    for (input, text) in [
        ("<a style=\"display: block\"><b>Title</b><span style=\"display: block\">Author</span></a>", "Title\nAuthor\n"),
        ("<div style=\"display: flex\"><span>1 hour ago</span><a>Reply</a>Share</div>", "1 hour ago\nReply\nShare\n"),
        (
            "<div style=\"display: grid\"><span style=\"display: contents\"><b>Code</b><b>Issues</b></span><i>5</i></div>",
            "Code\nIssues\n5\n",
        ),
        ("<p>See <a style=\"display: inline-flex\"><span>one</span></a>", "See\none\n"),
        (
            "<pre><span style=\"display: block\">if a:</span><span style=\"display: block\">  b()</span></pre>",
            "if a:\n  b()\n",
        ),
    ] {
        let html = html::read(input.as_bytes(), true, |_| true).unwrap();
        assert_eq!(String::from_utf8(html.text).unwrap(), text, "{input}");
    }
}

#[test]
fn inline_and_hidden_neighbours_stay_on_their_line() {
    for (input, text) in [
        (
            "<p>one <span style=\"display: inline-block\">two</span> <a style=\"display: inline\">three</a>",
            "one two three",
        ),
        ("<div style=\"display: flex\"><span>see <b>this</b> page</span></div>", "see this page\n"),
        ("<div style=\"display: flex\"><b>A</b><b style=\"display: none\">B</b><b hidden>C</b></div>", "A\n"),
        ("a<span style=\"display: contents\">b</span>c", "abc"),
        (
            "<p>x = <span style=\"display: inline-table\"><span style=\"display: block\">1</span><span>/2</span></span> here",
            "x = 1/2 here",
        ),
    ] {
        let html = html::read(input.as_bytes(), true, |_| true).unwrap();
        assert_eq!(String::from_utf8(html.text).unwrap(), text, "{input}");
    }
}

#[test]
fn word_clipboard_keeps_bullets_numbers_and_levels_of_list_paragraphs() {
    let data = "<html><body><!--StartFragment-->\
<p class=MsoListParagraphCxSpFirst style='text-indent:-18.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Symbol;mso-fareast-font-family:Symbol;mso-bidi-font-family:Symbol'><span style='mso-list:Ignore'>·<span style='font:7.0pt \"Times New Roman\"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><![endif]>Apples<o:p></o:p></p>\
<p class=MsoListParagraphCxSpMiddle style='margin-left:72.0pt;text-indent:-18.0pt;mso-list:l0 level2 lfo1'><!--[if !supportLists]--><span style='font-family:\"Courier New\"'><span style='mso-list:Ignore'>o<span style='font:7.0pt \"Times New Roman\"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><!--[endif]-->Green <b>pears</b><o:p></o:p></p>\
<p class=MsoListParagraphCxSpLast style='margin-left:108.0pt;mso-list:l0 level3 lfo1'><!--[if !supportLists]--><span style='font-family:Wingdings'><span style='mso-list:Ignore'>§<span style='font:7.0pt \"Times New Roman\"'>&nbsp;&nbsp; </span></span></span><!--[endif]-->Square<o:p></o:p></p>\
<p class=MsoListParagraphCxSpFirst style='text-indent:-18.0pt;mso-list:l1 level1 lfo2'><!--[if !supportLists]--><span><span style='mso-list:Ignore'>1.<span style='font:7.0pt \"Times New Roman\"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><!--[endif]-->One<o:p></o:p></p>\
<p class=MsoListParagraphCxSpLast style='text-indent:-18.0pt;mso-list:l1 level1 lfo2'><!--[if !supportLists]--><span><span style='mso-list:Ignore'>2.<span>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><!--[endif]-->Two<o:p></o:p></p>\
<!--EndFragment--></body></html>";
    for sanitized in [false, true] {
        let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(result.text, "• Apples\n  ◦ Green pears\n    ▪ Square\n1. One\n2. Two\n".as_bytes());
    }
}

#[test]
fn word_clipboard_turns_wingdings_bullets_into_symbols_and_keeps_long_labels_as_text() {
    let data = "<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Wingdings'><span style='mso-list:Ignore'>Ø</span></span><![endif]>Arrow</p>\
<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><![if !supportLists]><span><span style='mso-list:Ignore'>(a)<span>&nbsp;&nbsp;</span></span></span><![endif]>Clause</p>\
<p class=MsoNormal><span style='mso-list:Ignore'>This sentence is not a list label at all</span> tail</p>";
    for sanitized in [false, true] {
        let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(result.text, "➢ Arrow\n(a) Clause\nThis sentence is not a list label at all tail\n".as_bytes());
    }
}

#[test]
fn word_checklists_keep_open_checked_and_crossed_boxes() {
    let mut data = String::new();
    for (marker, task) in [("&#xF0FE;", "Paid"), ("\u{f0a8}", "Due"), ("\u{f0fd}", "Marked"), ("\u{f0fe}", "Sent")] {
        data.push_str(&format!(
            "<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><span style='font-family:Wingdings'><span style='mso-list:Ignore'>{marker}<span>&nbsp;</span></span></span>{task}</p>"
        ));
    }
    data.push_str("<p>Text: þ \u{f0fe}</p>");
    for sanitized in [false, true] {
        let value = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(value.text, "☑ Paid\n☐ Due\n☒ Marked\n☑ Sent\nText: þ \u{f0fe}\n".as_bytes());
    }
}

#[test]
fn word_tab_spans_become_tab_characters() {
    let data = "<p class=MsoNormal><span lang=RU>Привет</span><span style='mso-tab-count:1'>            </span>Tab\
<span style='mso-tab-count:2'>&nbsp;</span>two</p>\
<p class=MsoNormal>a<span style='mso-tab-count:1'>b</span>c</p>";
    for sanitized in [false, true] {
        let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(result.text, "Привет\tTab\t\ttwo\nabc\n".as_bytes());
    }
}

#[test]
fn lists_numbered_with_the_digits_of_another_script_keep_those_digits() {
    for (name, first, tenth) in [
        ("arabic-indic", "١", "١٠"),
        ("persian", "۱", "۱۰"),
        ("devanagari", "१", "१०"),
        ("bengali", "১", "১০"),
        ("gurmukhi", "੧", "੧੦"),
        ("gujarati", "૧", "૧૦"),
        ("oriya", "୧", "୧୦"),
        ("tamil", "௧", "௧௦"),
        ("telugu", "౧", "౧౦"),
        ("kannada", "೧", "೧೦"),
        ("malayalam", "൧", "൧൦"),
        ("thai", "๑", "๑๐"),
        ("lao", "໑", "໑໐"),
        ("tibetan", "༡", "༡༠"),
        ("myanmar", "၁", "၁၀"),
        ("khmer", "១", "១០"),
        ("mongolian", "᠑", "᠑᠐"),
    ] {
        let data = format!(
            "<ol style=\"list-style-type:{name}\"><li>A<li>B<li>C<li>D<li>E<li>F<li>G<li>H<li>I<li>J</ol>"
        );
        for sanitized in [false, true] {
            let result = html::read(data.as_bytes(), sanitized, |_| false).unwrap();
            let text = String::from_utf8(result.text).unwrap();
            assert!(text.starts_with(&format!("{first}. A\n")), "{name}: {text}");
            assert!(text.ends_with(&format!("{tenth}. J\n")), "{name}: {text}");
        }
    }
}

#[test]
fn pasted_white_space_follows_nested_styles_and_pre_line_endings() {
    for (source, expected) in [
        ("<meta charset='utf-8'><div style=\"color: #ccc;white-space: pre;\"><div>func a() {</div><div><span>    return</span><span>  1</span></div><br><div>}</div></div>", "func a() {\n    return  1\n\n}\n"),
        ("<p style=\"white-space: PRE-WRAP\">a  b\n\tc</p>", "a  b\n\tc\n"),
        ("<p style=\"white-space: pre-line\">a\nb</p>", "a\nb\n"),
        ("<span style=\"white-space-collapse: preserve;\">a  b</span>", "a  b"),
        ("<div style=\"white-space: pre\">a  <b>b  </b><i style=\"white-space: normal\">c  d</i>  e</div>", "a  b  c d  e\n"),
        ("<div style=\"white-space: pre\"><p style=\"white-space: nowrap\">a  b</p><p>c  d</p></div>e  f", "a b\nc  d\ne f"),
        ("<pre style=\"white-space: normal\">a  b\nc</pre>", "a b c\n"),
        ("<p style=\"white-space: pre; white-space: wrong\">a  b</p>", "a  b\n"),
        ("<p style=\"white-space: normal; white-space: pre !important; white-space: normal\">a  b</p>", "a  b\n"),
        ("x <span style=\"white-space: pre\"> a </span> y", "x  a  y"),
        ("a <span style=\"white-space: pre\">\nb </span>", "a\nb"),
        ("<pre>\r\na\r\n\rb</pre>", "a\n\nb\n"),
        ("<div style=\"white-space: pre\"><div>a</div>\n<div>b</div>\n\n<div>c</div></div>", "a\nb\n\nc\n"),
        ("a<pre>\n</pre>b", "a\n\nb"),
        ("<pre>&#10;a</pre>", "a\n"),
        ("<pre>&#10;\na</pre>", "\na\n"),
        ("<pre><br>a</pre>", "\na\n"),
        ("<pre>a ", "a "),
        ("<div>x<span style=\"white-space: pre\">a  ", "xa  "),
        ("<span style=\"white-space: pre\">a </span>", "a"),
        ("<p style=\"white-space:/*;*/pre\">a  b</p>", "a  b\n"),
        ("<table style=\"white-space: pre\">\n<tr>\n<td>a  b</td>\n<td>c</td>\n</tr>\n</table>", "a  b\tc\n"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn pasted_indentation_is_collapsed_outside_preformatted_text() {
    for (source, expected) in [
        ("<div>\n  one\n</div>\n<div>\n  two\n</div>\n", "one\ntwo\n"),
        ("one<br>\ntwo<br />\r\n\tthree", "one\ntwo\nthree"),
        ("<table>\n <tr>\n  <td> a </td>\n  <td> b </td>\n </tr>\n</table>", "a\tb\n"),
        ("<p>one <b> two </b> three</p>", "one two three\n"),
        ("<p>one</p><p>&nbsp;two</p>", "one\n\u{a0}two\n"),
        ("<pre>  one\n  two</pre> three", "  one\n  two\nthree"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn pasted_breaks_distinguish_blank_lines_from_clipboard_markers() {
    for (source, expected) in [
        ("one<br>two<br><br/>three", "one\ntwo\n\nthree"),
        ("<div>one</div><div><br></div><div>two</div>", "one\n\ntwo\n"),
        ("<br><p>one<br></p>\n<p>two</p>", "one\ntwo\n"),
        ("<!--StartFragment--><p>one</p><p>two</p><!--EndFragment--><br class=\"Apple-interchange-newline\">", "one\ntwo\n"),
        ("<div>one</div><div><br></div><br class=\"Apple-interchange-newline\">", "one\n\n"),
        ("<span>one</span><br class=\"Apple-interchange-newline\">", "one\n"),
        ("<p>one</p><br class=\"other\">", "one\n\n"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn hidden_markup_obeys_display_and_implicit_closing_tags() {
    for (source, expected) in [
        ("a<div style=\"display:none\">s<p style=\"display:block\">s</p></div>b", "ab"),
        ("a <span hidden>s<br>s &amp; s</span> b", "a b"),
        ("<div>x<span style=\"DISPLAY: None !important\">s</div>y", "x\ny"),
        ("<div style=\"display:none\"><p>s</div>b", "b"),
        ("a<br hidden>b<hr style=\"display:none\">c", "abc"),
        ("<p>a<p hidden>s<p>b</p>", "a\nb\n"),
        ("<table><tr><td>a<td style=\"display:none\">s<td>b</table>", "a\tb\n"),
        ("<div hidden style=\"display:block\">a</div><p hidden=\"until-found\">b</p>", "a\nb\n"),
        ("<p data-hidden aria-hidden=\"true\" title=\"hidden\">a</p><p style=\"display:none;display:block\">b</p>", "a\nb\n"),
        ("a<p hidden><b>s<p>b</p>c", "a\nb\nc"),
        ("<a hidden><b>s<a>b</a>c", "bc"),
        ("<div hidden><p><b>s<p>s</div>c", "c"),
        ("a<span style=\"display:none;display:invalid\">s</span>b", "ab"),
        ("a<span hidden style=\"display:invalid\">s</span>b", "ab"),
        ("a<span style=\"display:/**/none\">s</span>b", "ab"),
        ("a<span style=\"/*;*/display:none/* ! */\">s</span>b", "ab"),
        ("a<span style=\"/*/ display:block; */display:none\">s</span>b", "ab"),
        ("a<span style=\"background:url(/*x);display:none\">s</span>b", "ab"),
        ("a<span style=\"font-family:'/*';display:none\">s</span>b", "ab"),
        ("a<span style=\"color:red/*;display:none\">b</span>", "ab"),
        ("a<span style='font-family:\"a;display:none;b\"'>x</span>b", "axb"),
        ("a<span style='font-family:\"a\\\";display:none;b\"'>x</span>b", "axb"),
        ("a<span style='background:url(a;display:none;b)'>x</span>b", "axb"),
        ("a<span style='background:url(\"a);display:none;b\")'>x</span>b", "axb"),
        ("a<span style='color:{;display:none;}'>x</span>b", "axb"),
        ("a<span style='display:none;background:url(a;display:block;b)'>s</span>b", "ab"),
        ("a<span style='content:\"/*\";display:none'>s</span>b", "ab"),
        ("a<span style='display:n\\6fne'>s</span>b", "ab"),
        ("a<span style='display:none;display:table-bogus'>s</span>b", "ab"),
        ("a<span style='display:none;display:flex grid'>s</span>b", "ab"),
        ("a<span style='display:none;display:inline block'>s</span>b", "ab"),
        ("a<span style='display:none;display:inline flex'>x</span>b", "axb"),
        ("a<span style='display:none;display:inline-table'>x</span>b", "axb"),
        ("<table><tr><td>a<td hidden><b>s<tr><td>b</table>c", "a\nb\nc"),
        ("<table><tr hidden><td>s<td>s<tr><td>b</table>c", "b\nc"),
        ("<table hidden><tr><td>s</table>c", "c"),
        ("<p><b hidden><b hidden><b hidden><b hidden>s</p></b></b></b>b", "b"),
        ("<p style=white-space:pre hidden>s<p>a  b", "a b"),
        ("<table><tr style=white-space:pre><td hidden>s<td>a  b<tr><td>c  d</table>e  f", "a  b\nc d\ne f"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn attribute_quotes_inside_unquoted_values_are_literal() {
    for (source, expected) in [
        ("<p title=it's>a</p><p>b</p>", "a\nb\n"),
        ("<p title=5\">a</p><p x'y \"z>b</p>", "a\nb\n"),
        ("<p title = \"a>b\">a</p><p title='\">'>b</p>", "a\nb\n"),
        ("<br title=it's>a</p x=it's>b", "a\nb"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn office_fragments_ignore_declarations_and_keep_body_text() {
    for (source, expected) in [
        ("<html xmlns:o=\"urn:schemas-microsoft-com:office:office\"><head><!--[if gte mso 9]><xml></xml><![endif]--></head><body><!--StartFragment--><p class=MsoListParagraph><![if !supportLists]><span>1.</span><![endif]>First<o:p></o:p></p><p>Second</p><!--EndFragment--></body></html>", "1.First\nSecond\n"),
        ("<?xml:namespace prefix = o ns = \"urn:schemas-microsoft-com:office:office\" /><p>Kept</p>", "Kept\n"),
        ("one<!-- open <p>two", "one"),
        ("1 <2 <- <3 </", "1 <2 <- <3 </"),
    ] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, expected.as_bytes(), "{source:?}");
    }
}

#[test]
fn comments_and_broken_declarations_do_not_swallow_the_next_word() {
    for comment in ["<!-->", "<!--->", "<!---->", "<!-- a > b -->", "<!-- a --!>", "<!-- a ---->", "<!>", "</>", "</ p>", "<!DOCTYPE html>", "<![CDATA[a]]>"] {
        let body = format!("one{comment}two");
        let head = format!("<head>{comment}<title>T</title></head>two");
        assert_eq!(html::read(body.as_bytes(), true, |_| false).unwrap().text, b"onetwo", "{comment}");
        assert_eq!(html::read(head.as_bytes(), true, |_| false).unwrap().text, b"two", "{comment}");
    }
}

#[test]
fn head_content_stays_hidden_even_with_a_missing_end_tag() {
    for hidden in ["<script>if (a<b) { /* don't */ }</script>", "<script>var s = \"<div>x</div>\";</script>", "<script>var s = \"</head>\";</script>", "<style>/* a<b don't */</style>",
                   "<title>a<b don't</title>", "<template><p>x</p></template>", "<noscript><p>x</p></noscript>", "<SCRIPT>\"<body>\"</SCRIPT ><meta charset=utf-8><style>p > a {}</style>"] {
        let closed = format!("<html><head>{hidden}</head><body><p>Hello</p></body></html>");
        let open = format!("<html><head>{hidden}<body>Hello");
        assert_eq!(html::read(closed.as_bytes(), true, |_| false).unwrap().text, b"Hello\n", "{hidden}");
        assert_eq!(html::read(open.as_bytes(), true, |_| false).unwrap().text, b"Hello", "{hidden}");
    }
    assert!(html::read(b"<head><script>a</head><body>Hello", true, |_| false).unwrap().text.is_empty());
    assert_eq!(html::read(b"<html><head><title>T</title><body>Hello", true, |_| false).unwrap().text, b"Hello");
}

#[test]
fn paragraph_references_decode_invalid_scalars_and_legacy_numbers() {
    for (source, expected) in [
        ("&laquo;Привет&raquo;&nbsp;&mdash; caf&eacute;&hellip; 5&nbsp;&euro; &rarr; &hearts;", "«Привет»\u{a0}— café… 5\u{a0}€ → ♥"),
        ("&#8212;&#x2014;&#X1f600;", "——😀"),
        ("&#147;Word&#148; &#150; it&#146;s&#133; &#x80;", "“Word” – it’s… €"),
        ("&#0; &#xD800; &#1114112; &#99999999999999999999;", "\u{fffd} \u{fffd} \u{fffd} \u{fffd}"),
        ("&copy 2026, Q&ampA, &#8364 5, &lt;b&gt;", "© 2026, Q&A, € 5, <b>"),
        ("R&D &unknown; &ltimes; &mdash &Mdash; &#; &#x; &#xyz; &", "R&D &unknown; ⋉ &mdash &Mdash; &#; &#x; &#xyz; &"),
    ] {
        let html = html::read(format!("<p>{source}</p>").as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text, format!("{expected}\n").as_bytes(), "{source:?}");
    }
}

#[test]
fn large_styled_fragments_keep_their_text() {
    let deep = "<div style=\"white-space:pre\">".repeat(60) + &" \n".repeat(30_000) + "a";
    let styled = "<b style=\"font:italic 12px a;white-space:pre\">a </b>".repeat(3_900);
    assert_eq!(html::read(deep.as_bytes(), true, |_| false).unwrap().text.len(), 60_001);
    assert_eq!(html::read(styled.as_bytes(), true, |_| false).unwrap().text.len(), 7_799);
    let hidden = format!("<div hidden>{}</div>b", "a \n&amp;".repeat(100_000));
    let attributes = format!("<a {}>b", "x='".repeat(200_000));
    for source in [hidden, attributes] {
        assert_eq!(html::read(source.as_bytes(), true, |_| false).unwrap().text, b"b");
    }
}

#[test]
fn unclosed_formatting_does_not_exhaust_the_nesting_limit() {
    for fragment in [
        "<div><b>x</div>",
        "<p><b>x</p>",
        "<p><font color=red>x",
        "<li><i><u>x</li>",
        "<table><tr><td><b>x</table>",
    ] {
        let html = html::read(fragment.repeat(200).as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text.iter().filter(|&&c| c == b'x').count(), 200, "{fragment}");
    }
    let weights: String = (1..=200).map(|n| format!("<p><font style=\"font-weight:{n}\">x</p>")).collect();
    let font = format!("<b style='font:{}'>", "normal ".repeat(1_000)).repeat(8);
    let long = format!("<p>{font}x{}", "<p>x".repeat(3_900));
    for (source, count) in [(weights, 200), (long, 3_901)] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        assert_eq!(html.text.iter().filter(|&&c| c == b'x').count(), count);
    }
}

#[test]
fn optional_list_end_tags_do_not_exhaust_the_nesting_limit() {
    let source: String = (1..=65).map(|n| format!("<li>item{n}")).collect();
    let text = String::from_utf8(html::read(source.as_bytes(), true, |_| false).unwrap().text).unwrap();
    assert!(text.contains("item1"));
    assert!(text.contains("item65"));
}

#[test]
fn inline_font_and_decoration_rules_respect_resets_and_precedence() {
    use style::{BOLD, ITALIC, STRIKETHROUGH, UNDERLINE};
    let cases: &[(&str, &[(&str, u8)])] = &[
        (
            "<b>a<span style=\"font-weight: Normal!important\">b</span>c</b>",
            &[("a", BOLD), ("b", 0), ("c", BOLD)],
        ),
        (
            "<span style='FONT-WEIGHT:BOLD'>a</span><span style=font-weight:599>b</span><span style=font-weight:600>c</span>",
            &[("a", BOLD), ("b", 0), ("c", BOLD)],
        ),
        (
            "<i style=\"font-style:normal\">a</i><p style=\"margin: 0; font-style: oblique\">b</p><p style=\"font-style: inherit\">c</p>",
            &[("a", 0), ("b", ITALIC), ("c", 0)],
        ),
        (
            "<u>a<s style=\"text-decoration:none\">b</s></u><u style=\"text-decoration-line: none\">c</u>",
            &[("ab", UNDERLINE), ("c", 0)],
        ),
        (
            "<s>a<span style=\"text-decoration: underline\">b</span></s><span style=\"text-decoration: underline line-through red\">c</span>",
            &[("a", STRIKETHROUGH), ("b", UNDERLINE | STRIKETHROUGH), ("c", UNDERLINE | STRIKETHROUGH)],
        ),
        (
            "<b style=\"mso-bidi-font-weight:normal;font-weight\">a</b><b style=\"font-weight:heavy\">b</b>",
            &[("a", BOLD), ("b", BOLD)],
        ),
        (
            "<p style=\"font: bold 12px Arial\">a</p><p style=\"font: italic 600 12px/1.5 'Segoe UI',sans-serif\">b</p><p style=\"font: 500 small serif\">c</p>",
            &[("a", BOLD), ("b", BOLD | ITALIC), ("c", 0)],
        ),
        (
            "<b>a<i style=\"font: 12px / 2 Arial\">b</i><i style=\"font: inherit\">c</i></b>",
            &[("a", BOLD), ("b", 0), ("c", BOLD)],
        ),
        (
            "<b style=\"font: 12px\">a</b><b style=\"font: bold bold 12px Arial\">b</b><b style=\"font: 12 Arial\">c</b>",
            &[("a", BOLD), ("b", BOLD), ("c", BOLD)],
        ),
        (
            "<p style=\"font-weight: bold; font: 12px Arial\">a</p><p style=\"font: 12px Arial; font-weight: bold\">b</p>",
            &[("a", 0), ("b", BOLD)],
        ),
        (
            "<p style=\"font: bold 12px Arial !important; font-weight: normal\">a</p>",
            &[("a", BOLD)],
        ),
    ];
    for &(source, expected) in cases {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        let text = std::str::from_utf8(&html.text).unwrap();
        assert!(text.is_ascii());
        let mut runs = Vec::new();
        for run in html.runs {
            let part = text[run.location as usize..(run.location + run.length) as usize].trim();
            if !part.is_empty() {
                runs.push((part, run.style));
            }
        }
        assert_eq!(runs, expected, "{source}");
    }
}

#[test]
fn stray_closing_tags_do_not_end_bold_text() {
    for source in ["<b>one</p> two</b>", "<b>one</hr>two</b>", "<b>one</wbr>two</b>"] {
        let html = html::read(source.as_bytes(), true, |_| false).unwrap();
        let text = String::from_utf8(html.text).unwrap();
        assert!(text.contains("one") && text.contains("two"), "{source}");
        assert!(html.runs.iter().all(|run| run.style & style::BOLD != 0), "{source}");
    }
}
