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
