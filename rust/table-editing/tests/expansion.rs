use telegram_table_editing::{Cell, Rect, Row, Table, TableMap};

fn map(columns: usize, layout: &[&[(i64, i64)]]) -> TableMap<()> {
    let rows = layout
        .iter()
        .map(|spans| Row {
            id: (),
            height: None,
            cells: spans
                .iter()
                .map(|&(colspan, rowspan)| Cell {
                    id: (),
                    blocks: [()].into(),
                    style: (),
                    is_header: false,
                    colspan,
                    rowspan,
                })
                .collect(),
        })
        .collect();
    TableMap::new(&Table { columns: vec![50.0; columns], rows })
}

#[test]
fn plain_and_empty_grids_leave_the_rectangle_alone() {
    let rect = Rect { top: -1, bottom: 1, left: 1, right: 3 };
    for table in [map(0, &[]), map(0, &[&[]]), map(2, &[&[(1, 1), (1, 1)]])] {
        assert_eq!(table.expanded(rect), rect);
    }
}

#[test]
fn staggered_spans_expand_above_and_below_the_selection() {
    let table = map(2, &[&[(1, 2), (1, 1)], &[(1, 2)], &[(1, 2)], &[(1, 2)], &[(1, 1)]]);
    let whole = Rect { top: 0, bottom: 4, left: 0, right: 1 };
    for row in 0..=4 {
        assert_eq!(table.expanded(Rect { top: row, bottom: row, ..whole }), whole);
    }
    let above = Rect { top: i64::MIN, ..whole };
    let below = Rect { bottom: i64::MAX, ..whole };
    assert_eq!(table.expanded(Rect { bottom: 0, ..above }), above);
    assert_eq!(table.expanded(Rect { top: 4, ..below }), below);
}

#[test]
fn a_wider_selection_reaches_a_span_in_a_previously_checked_row() {
    let table = map(3, &[&[(1, 1), (1, 1), (1, 2)], &[(1, 2), (1, 1)], &[(2, 1)]]);
    let selection = Rect { top: 1, bottom: 1, left: 0, right: 1 };
    assert_eq!(table.expanded(selection), Rect { top: 0, bottom: 2, left: 0, right: 2 });
}

#[test]
fn an_overwritten_span_still_counts_in_a_grid_with_holes() {
    let table = map(3, &[&[(1, 1), (1, 2)], &[(2, 1)]]);
    let selection = Rect { top: 1, bottom: 1, left: 1, right: 1 };
    assert_eq!(table.expanded(selection), Rect { top: 0, left: 0, ..selection });
}
