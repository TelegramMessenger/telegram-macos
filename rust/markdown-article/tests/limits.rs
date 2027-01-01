#[allow(dead_code)]
mod corpus;

use corpus::message::{CELL, Draft, HEADER_ROW, Look, Part, ROW, TABLE, part};
use telegram_markdown_article::{Block, Message, article};

#[test]
fn empty_rows_between_records_count_toward_the_cell_limit() {
    let records = |last: u32| {
        let mut draft = Draft::default();
        let table = Part { columns: &[0, 0], ..part(1, TABLE) };
        for (index, fields) in [(0, ["Name", "Age"]), (1, ["Ada", "25"]), (last, ["Kate", "27"])] {
            let id = 2 + 3 * index;
            let row = Part { value: index, ..part(id, if index == 0 { HEADER_ROW } else { ROW }) };
            for (column, field) in [0, 1].into_iter().zip(fields) {
                let cell = Part { value: column, ..part(id + 1 + column, CELL) };
                draft.run(field, Look::default(), &[cell, row, table]);
            }
        }
        draft.message()
    };
    for last in [2, 3, 999, 1000] {
        let bytes = records(last);
        let message = Message::read(&bytes).unwrap();
        let page = article(&message, |_| None);
        if last == 1000 {
            assert!(page.is_none());
            continue;
        }
        let page = page.unwrap();
        let [Block::Table(rows)] = page.blocks.as_slice() else { panic!() };
        assert_eq!(rows.len(), last as usize + 1);
        assert!(rows[0].is_header);
        assert_eq!(rows[1].cells[0].text.plain(), "Ada");
        for row in &rows[2..last as usize] {
            assert!(!row.is_header);
            assert_eq!(row.cells.len(), 2);
            assert!(row.cells.iter().all(|cell| cell.text.pieces.is_empty()));
        }
        assert_eq!(rows[last as usize].cells[0].text.plain(), "Kate");
    }
}

#[test]
fn every_limit_is_kept_from_both_sides() {
    let is_accepted = |message: &[u8]| {
        Message::read(message).is_some_and(|message| article(&message, |link| Some(link.into())).is_some())
    };
    for limit in corpus::limits::limits() {
        assert!(is_accepted(&limit.within), "{} within", limit.name);
        assert!(!is_accepted(&limit.beyond), "{} beyond", limit.name);
    }
}
