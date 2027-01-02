mod common;
use common::{Case, Random, compare};
use std::fmt::Write;
use telegram_document_text::rtf::{self, RichText};

fn answer(value: Option<RichText>) -> Vec<u8> {
    let Some(value) = value else { return vec![b'-'] };
    let mut out = format!("{} {} ", value.text.len(), value.text);
    for r in value.runs {
        write!(out, "\n{} {} ", r.location, r.length).unwrap();
        let string = |s: &String| format!("{} {} ", s.len(), s);
        let number = |n: u16| format!("{n} ");
        let float = |n: f64| format!("{:x},", n.to_bits());
        out.push_str(&r.font.map_or_else(|| "- ".into(), |f| string(&value.font_names[f])));
        out.push_str(&r.size.map_or_else(|| "-".into(), float));
        let flags = u8::from(r.bold) + 2 * u8::from(r.italic) + 4 * u8::from(r.monospaced);
        write!(out, " {flags} ").unwrap();
        for n in [r.underline, r.strikethrough] {
            out.push_str(&n.map_or_else(|| "- ".into(), number))
        }
        for color in [r.foreground, r.background] {
            if let Some(c) = color {
                for n in c {
                    out.push_str(&float(n))
                }
            } else {
                out.push('-')
            }
            out.push(' ');
        }
        out.push_str(&r.link.map_or_else(|| "- ".into(), |i| string(&value.links[i])));
        out.push_str(&r.alignment.map_or_else(|| "- ".into(), |n| number(n.into())));
    }
    out.into_bytes()
}

fn document(body: &str) -> Vec<u8> {
    format!("{{\\rtf1 {body}}}").into_bytes()
}

fn cases() -> Vec<Case> {
    let mut cases = Vec::new();
    let mut add = |bytes: Vec<u8>| {
        cases.push(("rtf:0".to_string(), bytes.clone()));
        cases.push(("rtf:1".to_string(), bytes));
    };
    let mut random = Random::new(0xbaf56789);
    let atoms = &[
        r"\b ",
        r"\i0 ",
        r"\plain ",
        r"\ulw ",
        r"\strike ",
        r"\strike0 ",
        r"\ulnone ",
        r"\qc ",
        r"\ql ",
        r"\par ",
        r"\sect ",
        r"\line ",
        r"\bin2 ",
        r"\uc0 ",
        r"\u-4?",
        r"\u-10179?",
        r"\u-8704?",
        r"\u0 ",
        r"\u999999999999999?",
        r"\f1 ",
        r"\fs35 ",
        r"\fi1 ",
        r"\fs9999 ",
        r"\cf1 ",
        r"\cb1 ",
        r"\tab ",
        r"\~",
        r"\_",
        r"\'",
        r"\'82",
        r"\'42",
        r"\'a0",
        r"\*",
        r"\unknown ",
        r"\NeXTGraphic ",
        r"{\pict x{y}}",
        r"{\*\unknown a}",
        r"{\colortbl;\red3;}",
        r"{\fonttbl{\f1 Menlo;}}",
        r"{\b x}",
        r"\ansicpg932 ",
        r"\ansicpg65001 ",
        "abc",
        "{}",
        "{",
        "}",
        "\n",
        "\0",
        "😀",
        "字",
    ];
    for _ in 0..2500 {
        let n = random.below(50);
        let mut d = document(&(0..n).map(|_| random.pick(atoms)).collect::<String>());
        if random.below(3) == 0 {
            let at = random.below(d.len());
            d[at] = random.below(256) as u8;
        }
        add(d)
    }
    for sample in [
        r"{\fonttbl{\f0\froman Times;}{\f1\fmodern Menlo-BoldItalic;}}\deff1\plain test\fs31\pard\qc Hello\par\qr next",
        r"{\colortbl;\red1\green200\blue300;\red255;}{\*\expandedcolortbl;\cssrgb\c25000\c0\c60000\c50000;}\cf1\cb2 a\uldb b",
        r#"{\field{\*\fldinst HYPERLINK "https://example.org/a"}{\fldrslt Hello}}{\field{\fldinst HYPERLINK file:///foo}{\fldrslt No}}"#,
        r"\ansicpg932 \'82\'a0\'82\b \'a2\par\uc2\u-10179??\u-8704??\line x",
        r"{\*\NeXTGraphic name}x{\pict\bin5 {}\\?}y\{z\} \~\_",
        r"{\fonttbl{\f3\fcharset204 \'e0;}}\f3 \'ef\'f0\'e8\'e2\'e5\'f2\sect\fs-1 x",
    ] {
        let d = document(sample);
        for n in 0..=d.len() {
            add(d[..n].to_vec())
        }
    }
    for page in [
        437, 850, 866, 874, 932, 936, 949, 950, 1250, 1251, 1252, 1253, 1254, 1255, 1256, 1257, 1258, 10000, 10007,
        65001, 0,
    ] {
        for b in 128..=255 {
            let mut d = format!("{{\\rtf1\\ansicpg{page} ").into_bytes();
            d.extend([b, 0x41, b, 0x80, b, 0x5c, b'~', b'}']);
            add(d);
        }
    }
    cases
}

#[test]
fn a_link_with_a_tooltip_or_target_before_its_address_is_imported() {
    let document = concat!(
        "{\\rtf1\\ansi ",
        "{\\field{\\*\\fldinst HYPERLINK \\\\o \"tip\" \"https://one.example\"}{\\fldrslt one}} ",
        "{\\field{\\*\\fldinst HYPERLINK \\\\t \"_blank\" \"https://two.example\"}{\\fldrslt two}} ",
        "{\\field{\\*\\fldinst HYPERLINK \\\\l \"place\"}{\\fldrslt three}}}"
    );
    let value = rtf::read(document.as_bytes(), false, |_| true).unwrap();
    assert_eq!(value.text, "one two three");
    assert_eq!(value.links, ["https://one.example", "https://two.example"]);
}

#[test]
fn text_box_labels_stay_between_the_surrounding_paragraphs() {
    let data = document(concat!(
        r"\pard before\par ",
        r"{\shp{\*\shpinst\shpleft0\shpright4000\shptop0\shpbottom2000{\sp{\sn shapeType}{\sv 202}}",
        r"{\shptxt \pard\plain frame text{\super\chftn}{\footnote \pard\plain {\super\chftn} note text}\par}}}",
        r"\pard after {\field{\*\fldinst { FORMCHECKBOX }}{\fldrslt {}}}\par",
    ));
    for sanitized in [false, true] {
        let value = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(value.text, "before\nframe text\nafter \n");
    }
}

#[test]
fn a_text_box_is_not_repeated_by_its_copy_for_older_readers() {
    let data = document(concat!(
        r"\pard before\par{\shp{\*\shpinst{\sp{\sn shapeType}{\sv 202}}{\shptxt \pard box\par}}",
        r"{\shprslt\par\pard\pvpara\posx100 box\par}}after",
    ));
    for sanitized in [false, true] {
        assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().text, "before\nbox\nafter");
    }
}

#[test]
fn text_box_labels_in_a_group_stay_on_separate_lines() {
    let data = document(concat!(
        r"{\shpgrp{\*\shpinst{\sp{\sn groupLeft}{\sv 288}}",
        r"{\shp{\*\shpinst{\sp{\sn shapeType}{\sv 202}}{\shptxt foo}}}",
        r"{\shp{\*\shpinst{\sp{\sn shapeType}{\sv 202}}{\shptxt baz}}}}}\par",
    ));
    for sanitized in [false, true] {
        let value = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(value.text.lines().collect::<Vec<_>>(), ["foo", "baz", ""]);
    }
}

#[test]
fn hidden_and_tracked_deleted_text_is_not_imported() {
    let data = document(concat!(
        r"Price {\deleted\revauthdel1 100}{\revised\revauth1 120} EUR{\v  cost 60}\par ",
        r"{\deleted old line\par }\v note\'e9\u233?\par\v0 a\v b\plain c",
    ));
    for sanitized in [false, true] {
        assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().text, "Price 120 EUR\nac");
    }
}

#[test]
fn nested_table_rows_do_not_repeat_the_break_for_older_readers() {
    for fallback in ["", r"{\nonesttables\par}"] {
        let data = document(&format!(
            concat!(
                r"June\par\intbl\itap2 Mon\nestcell Tue\nestcell{{\*\nesttableprops\nestrow}}{0}",
                r"12\nestcell 13\nestcell{{\*\nesttableprops\nestrow}}{0}\itap1 July\cell\row"
            ),
            fallback
        ));
        for sanitized in [false, true] {
            let text = rtf::read(&data, sanitized, |_| false).unwrap();
            assert_eq!(text.text, "June\nMon\nTue\n12\n13\nJuly\n");
        }
    }
}

#[test]
fn an_rtf_footnote_continuation_notice_is_not_body_text() {
    for (body, text) in [
        (r"{\ftncn\pard Continued on next page\par}Chapter 1", "Chapter 1"),
        (r"{\aftncn Continued\par}Chapter 2", "Chapter 2"),
    ] {
        let read = rtf::read(&document(body), true, |_| false).map(|read| read.text);
        assert_eq!(read.as_deref(), Some(text), "{body}");
    }
}

#[test]
fn rich_text_matches_swift() {
    let (wide, shared): (Vec<_>, Vec<_>) =
        cases().into_iter().partition(|(_, d)| d.windows(9).any(|p| p == br"\ansicpg9"));
    let read = |mode: &str, input: &[u8]| answer(rtf::read(input, mode == "rtf:1", |_| panic!("unexpected address")));
    compare("rtf", &shared, read);
    compare(if cfg!(windows) { "rtf-windows" } else { "rtf-wide" }, &wide, read);
}

#[test]
fn skipped_groups_stop_at_controls() {
    for size in [16, 17, 18, 80, 81, 82, 144, 145] {
        let data = "a".repeat(size);
        for tail in [r"}", r"{inner}}", r"\}still hidden}", r"\bin2 }{}"] {
            let input = document(&format!(r"before{{\*\unknown {data}{tail}after"));
            assert_eq!(rtf::read(&input, false, |_| false).unwrap().text, "beforeafter");
        }
    }
}

#[test]
fn limits_match_swift() {
    let mut cases = Vec::new();
    for offset in [-1, 0, 1] {
        for (limit, atom) in [(255, "{"), (16384, "{\\b x}y"), (400000, "x"), (4096, "\\red3;")] {
            let count = (limit + offset) as usize;
            let body = match limit {
                4096 => format!("{{\\colortbl;{}}}\\cf4095 x", atom.repeat(count - 1)),
                16384 => format!("{}{}", atom.repeat(count / 2), if count % 2 == 1 { "{\\b x}" } else { "" }),
                _ => atom.repeat(count),
            };
            cases.push(("rtf:1".into(), document(&body)));
        }
        cases.push(("rtf:0".into(), document(&"x".repeat((1048576 + offset) as usize))));
        cases
            .push(("rtf:1".into(), document(&format!("{{\\pict {}}}x", "a".repeat((2097152 + offset - 17) as usize)))));
    }
    compare("rtf-limits", &cases, |mode, input| answer(rtf::read(input, mode == "rtf:1", |_| false)))
}

#[test]
fn section_breaks_keep_text_on_separate_lines() {
    for sanitized in [false, true] {
        let data = document(r"\pard\plain{\b Page one\sect}\sectd\sbkpage \pard Page two\sect Page three\par");
        let result = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(result.text, "Page one\nPage two\nPage three\n");
        assert!(result.runs[0].bold);
        assert_eq!((result.runs[0].location, result.runs[0].length), (0, 9));
        assert_eq!(result.runs[1].location, 9);
    }
}

#[test]
fn section_breaks_keep_existing_line_breaks() {
    let data = document(r"\sect One\par\sect Two\line\sect Three\page\sect Four");
    let result = rtf::read(&data, true, |_| false).unwrap();
    assert_eq!(result.text, "One\nTwo\u{2028}Three\u{000c}Four");
}

#[test]
fn plain_text_stops_at_controls_and_groups() {
    let data = document(r"start {\b bold \{braces\}}\u233? more\\end");
    let result = rtf::read(&data, true, |_| false).unwrap();
    assert_eq!(result.text, "start bold {braces}é more\\end");
    let bold = &result.runs[1];
    assert!(bold.bold);
    assert_eq!((bold.location, bold.length), (6, 13));
}

#[test]
fn rtf_spacing_and_direction_controls_are_imported() {
    for (body, text) in [
        (r"10\qmspace kg", "10\u{2005}kg"),
        (r"a\rtlmark !\ltrmark ?", "a\u{200f}!\u{200e}?"),
        (r"hy\-phen", "hy\u{ad}phen"),
        (r"1\zwbo 2\zwnbo 3", "1\u{200b}2\u{2060}3"),
    ] {
        let read = rtf::read(&document(body), true, |_| false).map(|read| read.text);
        assert_eq!(read.as_deref(), Some(text), "{body}");
    }
}

#[test]
fn word_checklists_preserve_the_state_of_each_wingdings_marker() {
    let data = document(concat!(
        r"\ansi\ansicpg1252{\fonttbl{\f0\fnil Arial;}{\f1\fnil\fcharset2 Wingdings;}}",
        r"{\listtext\f1\'fe\tab}Paid\par{\listtext\f1\'a8\tab}Due\par",
        r"{\pntext\f1\u-3842?\tab}Sent\par{\pntext\f1\u-3928?\tab}Open\par",
        r"{\listtext\f1\'fd\tab}Marked\par{\listtext\f1\'fc\tab}Done\par",
        r"{\listtext\f0\'fe\tab}Letter {\f1\'fe}"
    ));
    for sanitized in [false, true] {
        let value = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(value.text, "☑\tPaid\n☐\tDue\n☑\tSent\n☐\tOpen\n☒\tMarked\n✓\tDone\nþ\tLetter þ");
    }
}

#[test]
fn rich_edit_bullets_stay_in_the_pasted_text() {
    let data = concat!(
        r"{\rtf1\ansi\ansicpg1251\deff0\deflang1049{\fonttbl{\f0\fnil\fcharset204 Microsoft Sans Serif;}{\f1\fnil\fcharset2 Symbol;}}",
        "\r\n",
        r"\viewkind4\uc1\pard{\pntext\f1\'B7\tab}{\*\pn\pnlvlblt\pnf1\pnindent0{\pntxtb\'B7}}\f0\fs17 Milk\par",
        "\r\n",
        r"{\pntext\f1\'B7\tab}Bread\par",
        "\r\n}\r\n",
    );
    for sanitized in [false, true] {
        let text = rtf::read(data.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(text.text, "•\tMilk\n•\tBread\n");
        assert!(text.runs.iter().all(|run| run.font == Some(0)));
    }
}

#[test]
fn list_labels_keep_numbers_and_unicode() {
    let data = document(r"{\listtext 10.\tab}Ten\par{\listtext\uc1\u8226?\tab}Next\par");
    for sanitized in [false, true] {
        assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().text, "10.\tTen\n•\tNext\n");
    }
}

#[test]
fn default_font_decodes_text_before_any_font_selection() {
    let data = br"{\rtf1\ansi\ansicpg1252\deff1{\fonttbl{\f1\fcharset204 Arial;}}{\b \'cf\'f0\'e8\'e2\'e5\'f2}}";
    for sanitized in [false, true] {
        let text = rtf::read(data, sanitized, |_| false).unwrap();
        assert_eq!(text.text, "Привет");
        assert_eq!(text.font_names, ["Arial"]);
        assert_eq!(text.runs.len(), 1);
        let run = &text.runs[0];
        assert_eq!((run.location, run.length, run.font, run.bold), (0, 6, Some(0), true));
    }
}

#[test]
fn default_font_returns_after_a_group_or_plain() {
    let data = document(concat!(
        r"\ansicpg1252\deff1{\fonttbl{\f0\fcharset161 Greek;}{\f1\fcharset204 Cyrillic;}}",
        r"\'e1{\f0\b \'e1}\'e1\f0\b \'e1\plain \'e1",
    ));
    for sanitized in [false, true] {
        let text = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(text.text, "бαбαб");
        let runs: Vec<_> = text.runs.iter().map(|r| (r.font, r.bold)).collect();
        assert_eq!(runs, [(Some(1), false), (Some(0), true), (Some(1), false), (Some(0), true), (Some(1), false)]);
    }
}

#[test]
fn a_font_name_ending_in_a_script_sets_the_code_page() {
    let data = document(concat!(
        r"\ansicpg1252{\fonttbl{\f0 Arial CYR;}{\f1 Arial Greek;}{\f2 Arial CE;}{\f3\fcharset0 Old CYR;}}",
        r"\f0\'cf{\f1\'e1}{\f2\'e8}{\f3\'cf}",
    ));
    for sanitized in [false, true] {
        let text = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(text.text, "\u{41f}\u{3b1}\u{10d}\u{cf}");
    }
}

#[test]
fn default_font_zero_and_ansi_fallback() {
    let fonts = r"{\fonttbl{\f0\cpg932 A;}{\f1 B;}}";
    for (default, body, expected) in [
        ("", r"\'93\'fa", "日"),
        (r"\deff0", r"\'93\'fa{\f1 \'c0}{\f2 \'c0}\'96\'7b", "日АА本"),
        (r"\deff1", r"\'c0", "А"),
        (r"\deff2", r"\'c0", "А"),
    ] {
        let data = document(&format!(r"\ansicpg1251{default}{fonts}{body}"));
        for sanitized in [false, true] {
            let text = rtf::read(&data, sanitized, |_| false).unwrap();
            assert_eq!(text.text, expected, "{default}{body}");
        }
    }
}

#[test]
fn a_link_keeps_the_place_in_its_page() {
    let page = "https://example.org/a";
    let longest = "b".repeat(8192 - page.len() - 1);
    for (field, link) in [
        (r#"HYPERLINK "https://example.org/a" \\l "b""#, Some("#b")),
        (r#" hyperlink  https://example.org/a  \\n \\o "a \\l b" \\L "!/b/c" {\*\datafield 00}"#, Some("#!/b/c")),
        (&format!(r#"HYPERLINK "https://example.org/a" \\l "{longest}""#), Some(&format!("#{longest}"))),
        (&format!(r#"HYPERLINK "https://example.org/a" \\l "{longest}b""#), Some("")),
        (r#"HYPERLINK "https://example.org/a#b" \\l "c""#, Some("#b")),
        (r#"HYPERLINK "https://example.org/a" \\l """#, Some("")),
        (r#"HYPERLINK "https://example.org/a" \\l \\o "b""#, Some("")),
        (r#"HYPERLINK "https://example.org/a" \\o "b""#, Some("")),
        (r#"HYPERLINK \\l "b""#, None),
    ] {
        let data = document(&format!(r"{{\field{{\*\fldinst {field}}}{{\fldrslt text}}}}"));
        for sanitized in [false, true] {
            let text = rtf::read(&data, sanitized, |_| panic!("unexpected address")).unwrap();
            assert_eq!(text.text, "text");
            assert_eq!(text.links, Vec::from_iter(link.map(|place| format!("{page}{place}"))), "{field}");
            assert_eq!(text.runs[0].link, link.map(|_| 0));
        }
    }
    let data = document(r#"{\field{\*\fldinst HYPERLINK "https://example.org/a" \\l "b c"}{\fldrslt text}}"#);
    assert_eq!(rtf::read(&data, true, |_| false).unwrap().links, [page]);
}

#[test]
fn a_word_phonetic_guide_keeps_its_base_text() {
    let data = document(concat!(
        r#"a {\field{\*\fldinst EQ \\* jc2 \\* "Font:MS Mincho" \\* hps10 \\o\\ad(\\s\\up 9(\u12363?\u12435?),\u28450?)}{\fldrslt}}"#,
        r#"{\field{\*\fldinst EQ \\o(\\s\\up 10(h\\(a\\));x\\,y)}{\fldrslt}}"#,
        r#"{\field{\*\fldinst EQ \\o(\\s\\up 10(r),shown)}{\fldrslt shown}}"#,
        r#"{\field{\*\fldinst EQ \\f(1,2)}{\fldrslt}} b"#,
        r#"{\field{\*\fldinst {\deleted EQ \\o(\\s\\up 9(r),gone)}}{\fldrslt}}"#,
    ));
    for sanitized in [false, true] {
        assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().text, "a \u{6f22}x,yshown b");
    }
}

#[test]
fn single_byte_text_tracks_fonts_fallbacks_and_groups() {
    let mut data = br"{\rtf1\ansicpg1251{\fonttbl{\f0\fcharset204 \'c0;}{\f1\fcharset161 B;}}\f0 \'c0 ".to_vec();
    data.push(0xe1);
    data.extend(br"{\f1\b \'c1\'e2}\'e2\uc2\u1044\'e4\'e5\'ff\{\'e0}");
    for sanitized in [false, true] {
        let text = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(text.text, "А бΑβвДя{а");
        assert_eq!(text.font_names, ["А", "B"]);
        let runs: Vec<_> = text.runs.iter().map(|r| (r.location, r.length, r.font, r.bold)).collect();
        assert_eq!(runs, [(0, 3, Some(0), false), (3, 2, Some(1), true), (5, 5, Some(0), false)]);
    }
}

#[test]
fn a_control_word_is_the_fallback_of_an_rtf_unicode_letter() {
    for (body, text) in [
        (r"\uc1\u8722\endash 42", "−42"),
        (r"\uc2\u8220\ldblquote\~1", "“1"),
    ] {
        let read = rtf::read(&document(body), true, |_| false).map(|read| read.text);
        assert_eq!(read.as_deref(), Some(text), "{body}");
    }
}

#[test]
fn only_a_narrow_font_of_one_width_makes_code() {
    for (font, is_code) in [
        (r"\fbidi \fmodern\fcharset128\fprq1{\*\panose 02020609040205080304}MS Mincho{\*\falt \'82\'6c}", false),
        (r"\fbidi \fmodern\fcharset134\fprq1{\*\panose 02010600030101010101}DengXian", false),
        (r"\fbidi \fmodern\fcharset129\fprq2{\*\panose 020b0600000101010101}\'b1\'bc\'b8\'b2", false),
        (r"\fmodern\fcharset136\fprq1 MingLiU", false),
        (r"\froman\fcharset128\fprq1 MS Mincho", false),
        (r"\fprq1\fmodern\fcharset129 BatangChe", false),
        (r"\fmodern\fcharset0\fprq2 Gulim Western", false),
        (r"\fmodern\fcharset0\fprq1 Letter Gothic", true),
        (r"\fnil\fcharset204\fprq1 PT Mono", true),
        (r"\fmodern Any", true),
        (r"\fmodern\fcharset128\fprq1 Consolas", true),
        (r"\fnil\fcharset0\fprq2 Courier New", true),
        (r"\fnil\fcharset0 AndaleMono", true),
        (r"\fnil\fcharset204 PTMono-Regular", true),
        (r"\fnil\fcharset0 JetBrainsMono-Regular", true),
        (r"\fnil\fcharset0 DejaVuSansMono-Bold", true),
        (r"\fnil\fcharset0 SF Mono", true),
        (r"\fnil\fcharset0 PTSans-Regular", false),
        (r"\fnil\fcharset0 DejaVuSans", false),
    ] {
        let data = document(&format!(r"{{\fonttbl{{\f0\fswiss Arial;}}{{\f1{font};}}}}\f1 text"));
        for sanitized in [false, true] {
            assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().runs[0].monospaced, is_code, "{font}");
        }
    }
}

#[test]
fn common_editor_and_terminal_fonts_make_code() {
    for (font, is_code) in [
        (r"\fnil\fcharset0 SourceCodePro-Regular", true),
        (r"\fnil\fcharset0 FiraCode-Retina", true),
        (r"\fnil\fcharset0 FiraMono-Regular", true),
        (r"\fnil\fcharset0 Inconsolata", true),
        (r"\fnil\fcharset0 IBMPlexMono-Text", true),
        (r"\fnil\fcharset0 RobotoMono-Regular", true),
        (r"\fnil\fcharset0 Ubuntu Mono", true),
        (r"\fnil\fcharset0 NotoSansMono-Regular", true),
        (r"\fnil\fcharset0 Droid Sans Mono", true),
        (r"\fnil\fcharset0 SpaceMono-Regular", true),
        (r"\fnil\fcharset128 Osaka-Mono", true),
        (r"\fnil\fcharset0 Lucida Sans Typewriter", true),
        (r"\fnil\fcharset0 Bitstream Vera Sans Mono", true),
        (r"\fnil\fcharset0 Nimbus Mono PS", true),
        (r"\fnil\fcharset0 FreeMono", true),
        (r"\fnil\fcharset0 Cousine", true),
        (r"\fnil\fcharset0 Monospace", true),
        (r"\fnil\fcharset0 SFNSMono-Regular", true),
        (r"\fnil\fcharset128 Osaka", false),
        (r"\fnil\fcharset0 FiraSans-Regular", false),
        (r"\fnil\fcharset0 RobotoSlab-Regular", false),
        (r"\fnil\fcharset0 NotoSans-Regular", false),
        (r"\fnil\fcharset0 SourceSansPro-Regular", false),
    ] {
        let data = document(&format!(r"{{\fonttbl{{\f0\fswiss Arial;}}{{\f1{font};}}}}\f1 text"));
        for sanitized in [false, true] {
            assert_eq!(rtf::read(&data, sanitized, |_| false).unwrap().runs[0].monospaced, is_code, "{font}");
        }
    }
}

#[test]
fn thick_and_long_dashed_underlines_are_kept() {
    for (word, style) in [
        ("ulldash", 0x201),
        ("ulthdash", 0x202),
        ("ulthldash", 0x202),
        ("ulthdashd", 0x302),
        ("ulthdashdd", 0x402),
    ] {
        let data = document(&format!(r"\{word} A\{word}0 B"));
        for sanitized in [false, true] {
            let text = rtf::read(&data, sanitized, |_| false).unwrap();
            assert_eq!(text.text, "AB");
            assert_eq!(text.runs[0].underline, Some(style), "{word}");
            assert_eq!(text.runs[1].underline.unwrap_or(0), 0, "{word}");
        }
    }
}

#[test]
fn single_byte_text_keeps_the_outer_group_and_unicode_skip_count() {
    let body = r"\ansicpg1251 \'c0\uc0\u1041?\uc1\u1042??\uc2\u1043?\'77\ansicpg932 \'93\'fa\'96\'7b";
    for sanitized in [false, true] {
        for depth in [1, 256, 257] {
            let data = document(&format!("{}{body}{}ignored", "{".repeat(depth - 1), "}".repeat(depth)));
            let text = rtf::read(&data, sanitized, |_| false).map(|value| value.text);
            assert_eq!(text.as_deref(), (depth <= 256).then_some("АБ?В?Г日本"));
        }
    }
}

#[test]
fn a_long_stretch_reads_as_letter_by_letter() {
    let head = r"\ansicpg1251{\fonttbl\f0\fcharset204 A;\f1\fcharset128 B;\f2\fcharset161 C-Bold;}";
    let letters =
        ["a", " ", "~", "\u{7f}", ";", r"\'e0", r"\'FF", r"\'98", r"\'41", r"\'82", r"\'00", r"\'5c", r"\'3b"];
    let others = [
        r"\f0 ",
        r"\f1 ",
        r"\f2 ",
        r"\b ",
        r"\b0 ",
        r"\par ",
        r"\tab ",
        r"\u1087?",
        r"\uc2 ",
        r"\uc0 ",
        r"\'g0",
        r"\-",
        r"\{",
        "{",
        "}",
        r"{\pict a\'e0b}",
    ];
    let mut random = Random::new(0x5eed_1234);
    for _ in 0..20_000 {
        let mut parts = vec![head];
        for _ in 0..random.below(12) {
            parts.push(random.pick(&others));
            let many = if random.below(30) == 0 { 600 } else { 9 };
            parts.extend((0..random.below(many)).map(|_| random.pick(&letters)));
        }
        let (whole, single) = (document(&parts.concat()), document(&parts.join("\n")));
        for sanitized in [false, true] {
            let read = |data: &[u8]| answer(rtf::read(data, sanitized, |_| false));
            assert_eq!(read(&whole), read(&single), "{}", parts.concat());
        }
    }
}

#[test]
fn a_long_stretch_ends_at_the_longest_text() {
    for (sanitized, limit) in [(true, 400_000), (false, 1 << 20)] {
        for letter in ["x", r"\'e0"] {
            for start in ["", "x", r"\'e0\'e0", "xyz\\b "] {
                let before = start.matches(['x', 'y', 'z', 'e']).count();
                let text = |count: usize| document(&format!("{start}{}", letter.repeat(count - before)));
                let read = |count| rtf::read(&text(count), sanitized, |_| false).map(|text| text.text.chars().count());
                assert_eq!(read(limit - 1), Some(limit - 1));
                assert_eq!(read(limit), Some(limit));
                assert_eq!(read(limit + 1), None);
            }
        }
    }
}

#[test]
fn apple_display_p3_and_gray_keep_opacity_with_the_rgb_fallback() {
    let data = document(concat!(
        r"{\colortbl;\red255\green255\blue255;\red246\green0\blue30;\red83\green83\blue83;}",
        r"{\*\expandedcolortbl;;\cspthree\c90000\c10000\c20000\c40000;\csgray\c40000\c50000;}",
        r"\cf2 \cb3 hello",
    ));
    for sanitized in [false, true] {
        let text = rtf::read(&data, sanitized, |_| false).unwrap();
        assert_eq!(text.runs[0].foreground, Some([246. / 255., 0., 30. / 255., 0.4]));
        assert_eq!(text.runs[0].background, Some([83. / 255., 83. / 255., 83. / 255., 0.5]));
    }
}

#[test]
fn an_rtf_unicode_alternative_replaces_the_legacy_spelling() {
    for (body, text) in [
        (r"{\upr{Munchen}{\*\ud M\u252?nchen}}", "München"),
        (r"{\upr{Munchen}{\*\ud{M\u252?nchen}}}!", "München!"),
    ] {
        let read = rtf::read(&document(body), true, |_| false).map(|read| read.text);
        assert_eq!(read.as_deref(), Some(text), "{body}");
    }
}

#[test]
fn arabic_and_hebrew_font_variants_name_their_page() {
    let data = br"{\rtf1\ansi\ansicpg1252{\fonttbl{\f0\fcharset179 A;}{\f1\fcharset180 B;}{\f2\fcharset181 C;}}\f0\'e3 \f1\'e3 \f2\'f9}";
    for sanitized in [false, true] {
        assert_eq!(rtf::read(data, sanitized, |_| false).unwrap().text, "م م ש");
    }
}
