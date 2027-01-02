mod cases;

use cases::{ALIGNMENTS, Case, LAYOUT, TestFont};
use telegram_pdf_writer::{Layout, MAXIMUM_TEXT_UNITS, Run, Style, needs_shaping};

fn text_of(case: &Case) -> String {
    case.document().expect("a document").into_iter().map(char::from).collect()
}

fn case(text: &str) -> Case {
    Case::new(text, &[TestFont::new("ab ")])
}

#[test]
fn letters_are_placed_on_lines_and_keep_their_text() {
    let file = text_of(&case("ab\nb"));
    assert!(file.starts_with("%PDF-1.7\n"));
    assert!(file.contains("BT /F1 12 Tf 0 0 0 rg 0 Tc 1 0 0 1 36 746.40 Tm <00010002> Tj ET\n"), "{file}");
    assert!(file.contains("BT /F1 12 Tf 0 0 0 rg 0 Tc 1 0 0 1 36 734.40 Tm <0002> Tj ET\n"));
    assert!(file.contains("2 beginbfchar\n<0001> <0061>\n<0002> <0062>\nendbfchar\n"));
    assert!(file.ends_with("%%EOF\n"));
}

#[test]
fn a_letter_no_font_has_is_a_box_that_can_be_copied() {
    let file = text_of(&Case::new("a漢", &[TestFont::new("a")]));
    assert!(file.contains("<00010002> Tj"), "{file}");
    assert!(file.contains("<0002> <6F22>"));
}

#[test]
fn an_empty_text_is_one_blank_page() {
    assert_eq!(text_of(&Case::new("", &[])).matches("/Type /Page /").count(), 1);
}

#[test]
fn every_cross_reference_names_its_object() {
    assert_eq!(case("aab\nb a").document(), case("aab\nb a").document());
    let text = text_of(&Case::new("ab", &[TestFont::new("ab")]));
    let place = |line: &str| line.parse::<usize>().expect("a place");
    let (_, end) = text.rsplit_once("startxref\n").expect("a table");
    let objects: Vec<_> = text.chars().collect();
    let at = |place: usize| objects[place..].iter().take(4096).collect::<String>();
    let table = at(place(end.lines().next().expect("a line")));
    let places: Vec<_> = table.lines().skip(3).take_while(|line| line.ends_with(" n ")).collect();
    assert!(places.len() > 5);
    for (index, line) in places.into_iter().enumerate() {
        assert!(at(place(&line[..10])).starts_with(&format!("{} 0 obj", index + 1)), "{line}");
    }
}

#[test]
fn a_line_ends_at_the_last_space_that_fits() {
    let width = 72.0 + 6.45 * 4.0;
    let mut long = case("ab ab ab");
    long.layout.width = width;
    let file = text_of(&long);
    assert_eq!(file.matches("<000100020003> Tj").count(), 2, "{file}");
    assert_eq!(file.matches("<00010002> Tj").count(), 1);
    long.bytes.extend_from_slice(b"ababab");
    long.runs[0].end += 6;
    let file = text_of(&long);
    assert!(["<000100020001>", "<000200010002>"].iter().all(|line| file.matches(line).count() == 1), "{file}");
}

#[test]
fn chinese_punctuation_wraps_with_its_neighbor() {
    let font = [TestFont::new("一二。（）")];
    for (source, expected) in
        [("一一一一。", ["000100010001", "00010002"]), ("一一一（二）", ["000100010001", "000200030004"])]
    {
        let mut document = Case::new(source, &font);
        document.layout.width = 2.0 * LAYOUT.margin + 28.0;
        let file = text_of(&document);
        let lines: Vec<_> =
            file.lines().filter_map(|line| Some(line.split_once(" Tm <")?.1.split_once("> Tj")?.0)).collect();
        assert_eq!(lines, expected, "{source}");
    }
}

#[test]
fn a_style_changes_the_color_the_place_and_the_lines() {
    let mut styled = case("ab");
    let plain = styled.runs[0].style;
    let style = Style {
        color: [1.0, 0.5, f64::NAN],
        background: Some([0.0, 2.0, -1.0]),
        is_underlined: true,
        is_struck: true,
        rise: 3.0,
        kern: 1.0,
        is_italic: true,
        ..plain
    };
    styled.runs = vec![Run { end: 1, style: plain }, Run { end: 2, style }];
    let file = text_of(&styled);
    assert!(file.contains("12 Tf 1 0.50 0 rg 1 Tc 1 0 0.2 1 42.44 746.40 Tm <0002> Tj ET\n"), "{file}");
    assert_eq!(file.matches(" re f\n").count(), 3);
    let [left, center, right] = ALIGNMENTS.map(|alignment| {
        let mut aligned = case("a");
        aligned.runs[0].style.alignment = alignment;
        text_of(&aligned)
    });
    assert!(left.contains(" 36 746.40 Tm"));
    assert!(center.contains(" 302.78 746.40 Tm"));
    assert!(right.contains(" 569.56 746.40 Tm"));
}

#[test]
fn only_used_glyphs_get_into_the_file() {
    let length = |text| {
        let font = [TestFont { is_composite: true, ..TestFont::new("abcdefgh") }];
        let file = text_of(&Case::new(text, &font));
        let place = file.find("/Length1 ").expect("a font") + 9;
        file[place..].split(' ').next().and_then(|count| count.parse::<usize>().ok()).expect("a length")
    };
    assert_eq!(length("ab") - length("a"), 36);
    assert_eq!(length("abh") - length("ab"), 28);
}

#[test]
fn layouts_and_sizes_have_limits() {
    let document = |change: fn(&mut Layout)| {
        let mut changed = case("ab");
        change(&mut changed.layout);
        changed.document()
    };
    let size = document(|_| {}).expect("a document").len();
    assert!(document(|layout| layout.width = 72.0).is_none());
    assert!(document(|layout| layout.height = f64::INFINITY).is_none());
    assert!(document(|layout| layout.margin = -1.0).is_none());
    assert!(document(|layout| layout.margin = f64::NAN).is_none());
    assert!(document(|layout| layout.maximum_pages = 0).is_none());
    assert!(document(|layout| layout.maximum_bytes = 0).is_none());
    assert!(document(|layout| layout.height = 80.0).is_none());
    let mut exact = case("ab");
    exact.layout.maximum_bytes = size;
    assert!(exact.document().is_some());
    exact.layout.maximum_bytes = size - 1;
    assert!(exact.document().is_none());
    let mut pages = case(&"a\n".repeat(61));
    pages.layout.maximum_pages = 2;
    assert!(pages.document().is_some());
    pages.layout.maximum_pages = 1;
    assert!(pages.document().is_none());
}

#[test]
fn a_text_has_four_million_units_at_most() {
    let letters = |count: usize| {
        let mut long = case(&"\u{0}".repeat(count));
        long.layout = Layout { width: 1e9, ..LAYOUT };
        long.document().is_some()
    };
    assert!(letters(MAXIMUM_TEXT_UNITS));
    assert!(!letters(MAXIMUM_TEXT_UNITS + 1));
}

#[test]
fn a_font_has_65535_letters_at_most() {
    let letters = |count: usize| {
        let text: String = ('\u{20000}'..'\u{2F800}').chain('\u{4E00}'..='\u{9FFF}').take(count).collect();
        case(&text).document().is_some()
    };
    assert!(letters(65_535));
    assert!(!letters(65_536));
}

#[test]
fn a_letter_keeps_64_units_of_its_text() {
    let file = text_of(&case(&format!("a{}", "\u{301}".repeat(70))));
    let place = file.find("<0001> <").expect("a letter") + 8;
    assert_eq!(file[place..].find('>'), Some(64 * 4));
}

#[test]
fn a_font_name_has_63_letters_digits_and_hyphens() {
    let long = "A b-c/d(e)1234567890123456789012345678901234567890123456789012345678901234567890";
    let file = text_of(&Case::new("a", &[TestFont { name: long, ..TestFont::new("a") }]));
    let place = file.find("/FontName /").expect("a name") + 11;
    let (tag, name) = file[place..].split(' ').next().and_then(|name| name.split_once('+')).expect("a tag");
    assert_eq!(tag.len(), 6);
    assert_eq!(name, &format!("Ab-cde{}", "1234567890".repeat(7))[..63]);
}

#[test]
fn scripts_that_need_shaping_are_refused() {
    let document = |text| Case::new(text, &[TestFont::new("a")]).document();
    for text in ["a ש", "a שלום", "مرحبا", "नमस्ते", "สวัสดี", "ab\u{202E}cd", "\u{10900}"]
    {
        assert!(document(text).is_none(), "{text:?}");
    }
    assert!(document("a\u{200B}").is_some());
    for scalar in "\u{590}\u{8FF}\u{900}\u{FFF}\u{1000}\u{202B}\u{202E}\u{2067}\u{FE70}".chars() {
        assert!(needs_shaping(&scalar.to_string()), "{scalar:?}");
    }
    for text in ["a\u{58F}", "\u{1100}", "\u{202A}", "\u{2066}", "\u{FEFF}", "漢字", "😀"] {
        assert!(!needs_shaping(text), "{text:?}");
    }
}

#[test]
fn an_italic_text_is_slanted_unless_the_font_is() {
    let is_drawn_slanted = |angle, style| {
        let mut case = Case::new("a", &[TestFont { angle, style, ..TestFont::new("a") }]);
        case.runs[0].style.is_italic = true;
        text_of(&case).contains(" 1 0 0.2 1 ")
    };
    assert!(is_drawn_slanted(0, "Bold"));
    assert!(!is_drawn_slanted(0, "Bold Italic"));
    assert!(!is_drawn_slanted(0, "Oblique"));
    assert!(!is_drawn_slanted(-786_432, ""));
}

#[test]
fn a_bold_text_is_thickened_unless_the_font_is_bold() {
    let text = |style, is_bold| {
        let mut case = Case::new("ab", &[TestFont { style, ..TestFont::new("ab") }]);
        case.runs = vec![
            Run { end: 1, style: Style { is_bold, color: [0.5, 0.0, 1.0], ..Style::default() } },
            Run { end: 2, style: Style::default() },
        ];
        text_of(&case)
    };
    let thick = "q 2 Tr 1 j 0.40 w 0.50 0 1 RG\nBT /F1 12 Tf 0.50 0 1 rg 0 Tc 1 0 0 1 36 746.40 Tm <0001> Tj ET\nQ\n";
    assert!(text("Regular", true).contains(&format!("{thick}BT /F1")));
    for (style, is_bold) in [("Regular", false), ("Bold", true), ("Bold Italic", true)] {
        assert!(!text(style, is_bold).contains(" Tr "), "{style} {is_bold}");
    }
}

#[test]
fn a_font_that_forbids_embedding_is_refused() {
    let document = |embedding| Case::new("a", &[TestFont { embedding, ..TestFont::new("a") }]).document();
    assert!([0, 4, 8].into_iter().all(|embedding| document(embedding).is_some()));
    assert!([2, 0x100, 0x200].into_iter().all(|embedding| document(embedding).is_none()));
}

#[test]
fn runs_have_to_cover_the_text() {
    let mut short = case("ab");
    short.runs.clear();
    assert!(short.document().is_none());
}

#[test]
fn ellipses_and_small_kana_do_not_start_a_line() {
    let font = [TestFont::new("一二…ーぁッ々〜‼")];
    for (source, expected) in [
        ("一一一一…", ["000100010001", "00010002"]),
        ("一一一一ー", ["000100010001", "00010002"]),
        ("一一一一ぁ", ["000100010001", "00010002"]),
        ("一一一一ッ", ["000100010001", "00010002"]),
        ("一一一一々", ["000100010001", "00010002"]),
        ("一一一一〜", ["000100010001", "00010002"]),
        ("一一一一‼", ["000100010001", "00010002"]),
    ] {
        let mut document = Case::new(source, &font);
        document.layout.width = 2.0 * LAYOUT.margin + 28.0;
        let file = text_of(&document);
        let lines: Vec<_> =
            file.lines().filter_map(|line| Some(line.split_once(" Tm <")?.1.split_once("> Tj")?.0)).collect();
        assert_eq!(lines, expected, "{source}");
    }
}

#[test]
fn small_and_vertical_brackets_and_marks_wrap_like_the_wide_ones() {
    let font = [TestFont::new("一二﹚︶﹐︒﹙")];
    for (source, expected) in [
        ("一一一一﹚", ["000100010001", "00010002"]),
        ("一一一一︶", ["000100010001", "00010002"]),
        ("一一一一﹐", ["000100010001", "00010002"]),
        ("一一一一︒", ["000100010001", "00010002"]),
        ("一一一﹙二", ["000100010001", "00020003"]),
    ] {
        let mut document = Case::new(source, &font);
        document.layout.width = 2.0 * LAYOUT.margin + 28.0;
        let file = text_of(&document);
        let lines: Vec<_> =
            file.lines().filter_map(|line| Some(line.split_once(" Tm <")?.1.split_once("> Tj")?.0)).collect();
        assert_eq!(lines, expected, "{source}");
    }
}
