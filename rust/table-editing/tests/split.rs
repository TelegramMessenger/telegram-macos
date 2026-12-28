use telegram_table_editing::{Cell, Editor, Row, Table};

struct Numbers(i64);

impl Editor for Numbers {
    type Id = i64;
    type Block = i64;
    type Style = ();

    fn new_id(&mut self) -> i64 {
        self.0 += 1;
        self.0
    }

    fn paragraph(&mut self) -> i64 {
        self.new_id()
    }

    fn is_filler(&self, _: &i64) -> bool {
        true
    }
}

fn split(width: usize, layout: &[&[(i64, i64, i64)]], at: (usize, usize)) -> Vec<Vec<i64>> {
    let rows = layout
        .iter()
        .enumerate()
        .map(|(i, cells)| Row {
            id: i as i64,
            height: None,
            cells: cells
                .iter()
                .map(|&(id, colspan, rowspan)| Cell {
                    id,
                    colspan,
                    rowspan,
                    blocks: [id].into(),
                    style: (),
                    is_header: false,
                })
                .collect(),
        })
        .collect();
    let mut table = Table { columns: vec![50.0; width], rows };
    table.split(&mut Numbers(100), at.0, at.1);
    table.rows.iter().map(|row| row.cells.iter().map(|cell| cell.id).collect()).collect()
}

#[test]
fn appending_a_row_starts_below_even_a_clipped_span() {
    let cell = Cell { id: 1, blocks: [2].into(), style: (), is_header: true, colspan: 2, rowspan: 9 };
    let row = Row { id: 0, height: None, cells: vec![cell] };
    let mut table = Table { columns: vec![5.0; 2], rows: vec![row.clone()] };
    let mut editor = Numbers(10);
    table.insert_row(&mut editor, i64::MAX);
    assert_eq!(table.rows[0], row);
    assert_eq!(table.rows[1].id, 15);
    assert_eq!(table.rows[1].cells.iter().map(|c| c.id).collect::<Vec<_>>(), [11, 13]);
    assert!(!table.rows[1].is_header());
    let mut empty = Table { columns: vec![], rows: vec![] };
    empty.insert_row(&mut editor, -1);
    assert_eq!(empty.rows[0].id, 16);
    assert!(empty.rows[0].cells.is_empty());
}

#[test]
fn split_from_inside_with_a_row_span_on_the_left() {
    let first = [(1, 1, 2), (2, 2, 2), (3, 2, 1)];
    let second = [(4, 1, 1), (5, 1, 1)];
    assert_eq!(split(5, &[&first, &second], (1, 2)), [vec![1, 2, 101, 3], vec![103, 105, 4, 5]]);
}

#[test]
fn repeated_id_shrinks_the_first_match() {
    let row = [(1, 3, 1), (1, 2, 1), (3, 1, 1)];
    assert_eq!(split(6, &[&row], (0, 3)), [vec![1, 1, 3, 101]]);
}

#[test]
fn overlapping_spans_keep_swift_insertion_order() {
    let first = [(1, 1, 1), (2, 1, 2), (3, 2, 1)];
    let second = [(4, 3, 1), (5, 1, 1)];
    assert_eq!(split(4, &[&first, &second], (1, 0)), [vec![1, 2, 3], vec![4, 103, 101, 5]]);
}

#[test]
fn remove_rows_keeps_headers_and_moves_spanning_cells() {
    let rows = (0..5).map(|id| Row {
        id,
        height: None,
        cells: vec![Cell { id, blocks: vec![id].into(), style: (), is_header: id == 2, colspan: 2, rowspan: 1 }],
    }).collect();
    let mut table = Table { columns: vec![40.0; 2], rows };
    table.remove_rows(1, 3);
    assert_eq!(table.rows.iter().map(|r| r.id).collect::<Vec<_>>(), [0, 2, 4]);
    table.rows[0].cells[0].rowspan = 2;
    table.rows[1].cells.clear();
    table.remove_rows(0, 0);
    assert_eq!(table.rows[0].cells[0].id, 0);
    assert_eq!(table.rows[0].cells[0].rowspan, 1);
}

#[test]
fn cells_in_uses_anchor_slots_even_when_ids_are_equal() {
    use telegram_table_editing::{Rect, TableMap};
    let cell = Cell { id: 7, blocks: [2].into(), style: (), is_header: false, colspan: 2, rowspan: 1 };
    let row = Row { id: 0, height: None, cells: vec![cell.clone(), cell] };
    let table = Table { columns: vec![4.0; 5], rows: vec![row.clone(), row] };
    let cells = TableMap::new(&table).cells_in(Rect { top: -1, bottom: 1, left: 1, right: 9 });
    let slots: Vec<_> = cells.iter().map(|a| (a.row, a.column)).collect();
    assert_eq!(slots, [(0, 0), (0, 2), (1, 0), (1, 2)]);
}
