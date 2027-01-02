use telegram_rich_rows::{TableCell, column_widths};

fn cell(row: usize, start: usize, end: usize, minimum: i64) -> TableCell {
    TableCell { row, columns: start..end, minimum, preferred: minimum + 24 }
}

fn staggered() -> Vec<TableCell> {
    [0, 3, 6, 9].into_iter().flat_map(|i| [cell(0, i, i + 2, 108), cell(1, i + 1, i + 3, 108)]).collect()
}

fn assert_cells_fit(cells: &[TableCell], widths: &[i64]) {
    for c in cells {
        assert!(widths[c.columns.clone()].iter().sum::<i64>() >= c.minimum, "{c:?} {widths:?}");
    }
}

#[test]
fn staggered_headings_that_fit_make_no_scroll_bar() {
    for available in [544, 600, 647] {
        let widths = column_widths(&staggered(), 12, 28, available, 0).unwrap();
        assert_eq!(widths.iter().sum::<i64>(), available, "{widths:?}");
        assert_cells_fit(&staggered(), &widths);
    }
}

#[test]
fn a_table_that_cannot_fit_is_as_narrow_as_its_cells() {
    for available in [543, 100, 0, -5] {
        let widths = column_widths(&staggered(), 12, 28, available, 0).unwrap();
        assert_eq!(widths.iter().sum::<i64>(), 544, "{widths:?}");
        assert_cells_fit(&staggered(), &widths);
    }
}

#[test]
fn a_table_with_room_or_one_merged_cell_stays() {
    assert_eq!(column_widths(&staggered(), 12, 28, 648, 0).unwrap(), [54, 67, 41].repeat(4));
    assert_eq!(column_widths(&[cell(0, 0, 2, 100)], 2, 10, 50, 1).unwrap(), [50, 49]);
    assert_eq!(column_widths(&[cell(0, 0, 1, 80), cell(0, 1, 2, 90)], 2, 10, 50, 1).unwrap(), [80, 90]);
}
