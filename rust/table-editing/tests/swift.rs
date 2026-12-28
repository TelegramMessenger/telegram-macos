#[allow(dead_code)]
#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn recorded_answers_of_swift() {
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('>').unwrap();
        assert_eq!(compare::answer(case), expected, "{case}");
    }
}

#[test]
fn selection_can_reach_an_earlier_row_through_another_span() {
    use telegram_table_editing::{Cell, Rect, Row, Table, TableMap};
    let cell = |id, rowspan| Cell { id, blocks: vec![id].into(), style: (), is_header: false, colspan: 1, rowspan };
    let rows = vec![
        Row { id: 0, height: None, cells: vec![cell(0, 2), cell(1, 1)] },
        Row { id: 1, height: None, cells: vec![cell(2, 2)] },
        Row { id: 2, height: None, cells: vec![cell(3, 1)] },
    ];
    let map = TableMap::new(&Table { columns: vec![50.0; 2], rows });
    let last = Rect { top: 2, left: 0, bottom: 2, right: 1 };
    assert_eq!(map.expanded(last), Rect { top: 0, ..last });
    let outside = Rect { top: i64::MIN, bottom: -1, ..last };
    assert_eq!(map.expanded(outside), outside);
}
