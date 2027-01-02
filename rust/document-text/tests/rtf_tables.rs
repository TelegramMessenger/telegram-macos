use telegram_document_text::rtf;

fn text(body: &str) -> String {
    let data = format!(r"{{\rtf1\ansi {body}}}").into_bytes();
    let plain = rtf::read(&data, false, |_| false).unwrap().text;
    assert_eq!(plain, rtf::read(&data, true, |_| false).unwrap().text);
    plain
}

#[test]
fn cells_of_a_row_are_joined_with_tabs_and_rows_with_lines() {
    let body = concat!(
        r"\trowd\cellx2000\cellx4000\cellx6000",
        r"\pard\intbl A1\cell B1\cell C1\cell\row",
        r"\trowd\cellx2000\cellx4000\cellx6000",
        r"\pard\intbl A2\cell B2\cell C2\cell\row",
    );
    assert_eq!(text(body), "A1\tB1\tC1\nA2\tB2\tC2\n");
}

#[test]
fn column_breaks_keep_amounts_separate() {
    assert_eq!(text(r"\sectd\cols2 Apples 12\column 34 pears"), "Apples 12\n34 pears");
    assert_eq!(text(r"\cols3 A\column\column B"), "A\n\nB");
    assert_eq!(text(r"A{\v\column}B\line C\page D"), "AB\u{2028}C\u{c}D");
}

#[test]
fn word_repeats_table_properties_before_ending_each_row() {
    let properties = r"\trowd\trgaph108\trleft-108\cellx2000\cellx4000";
    for suffix in ["", properties] {
        let rows = format!(
            r"{properties}\pard\intbl Apples\cell 12\cell{suffix}\row{properties}\pard\intbl Pears\cell 34\cell{suffix}\row\pard Total"
        );
        assert_eq!(text(&rows), "Apples\t12\nPears\t34\nTotal");
    }
    assert_eq!(text(r"\intbl A\cell\cell\trowd\cellx40\cellx80\row"), "A\t\n");
    assert_eq!(text(r"A\tab\row B\cell C\row D"), "A\tB\tCD");
}

#[test]
fn word_and_textedit_spellings_of_the_row_end() {
    assert_eq!(text(r"\trowd\cellx1000\cellx2000\intbl One\cell Two\cell \row\pard After\par"), "One\tTwo\nAfter\n");
    assert_eq!(text(r"{\trowd\intbl{One\cell}{Two\cell}\row}\pard After"), "One\tTwo\nAfter");
    assert_eq!(text(r"\trowd\intbl a\cell\cell c\cell\row"), "a\t\tc\n");
    assert_eq!(text(r"\trowd\intbl a\cell b\cell\rowx c"), "a\tb\tc");
}

#[test]
fn lines_inside_a_cell_and_cells_without_a_row_keep_their_breaks() {
    assert_eq!(text(r"\trowd\intbl first\par second\cell other\cell\row"), "first\nsecond\tother\n");
    assert_eq!(text(r"A\cell B\cell"), "A\tB\t");
}
