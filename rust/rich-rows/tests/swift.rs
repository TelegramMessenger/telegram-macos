mod text;

#[test]
fn swift_answers() {
    let mut lines = include_str!("swift.txt").lines();
    let mut cases = 0;
    while let (Some(input), Some(expected)) = (lines.next(), lines.next()) {
        assert_eq!(text::answer(&text::case(input)), expected, "{input}");
        cases += 1;
    }
    assert_eq!(cases, 250);
}

#[test]
fn minimums_before_spans() {
    let cells = "6 0 0 2 22 80 1 3 3 300 500 2 0 1 5 35 2 1 2 8 20 2 2 3 7 11 3 0 1 3 45";
    for (available, expected) in [(32, "9 12 7"), (38, "11 14 9"), (100, "54 29 13")] {
        let input = format!("t 3 2 {available} 1 {cells}");
        assert_eq!(text::answer(&text::case(&input)), expected);
    }
    let tied = text::case("t 3 2 16 1 4 0 0 2 6 6 0 0 2 7 7 0 1 3 9 10 2 0 1 2 2");
    assert_eq!(text::answer(&tied), "4 4 4");
}

#[test]
fn validate_even_empty_cells() {
    use telegram_rich_rows::{TableCell, column_widths};

    let mut cell = TableCell { row: 0, columns: 0..0, minimum: -(1 << 32), preferred: 1 << 32 };
    assert_eq!(column_widths(&[cell.clone()], 0, 0, 0, 0), Some(vec![]));
    cell.preferred += 1;
    assert_eq!(column_widths(&[cell.clone()], 0, 0, 0, 0), None);
    cell.preferred -= 1;
    cell.columns.start = 1;
    assert_eq!(column_widths(&[cell], 1, 0, 0, 0), None);
}
