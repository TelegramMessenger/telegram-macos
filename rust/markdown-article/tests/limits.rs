#[allow(dead_code)]
mod corpus;

use corpus::limits::{paragraphs, table};
use corpus::message::{BULLETS, CELL, Draft, HEADER_ROW, ITEM, Look, PARAGRAPH, Part, ROW, TABLE, part};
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
fn large_tables_keep_every_cell_or_refuse_the_article() {
    let widths = |rows, columns| {
        let bytes = table(rows, columns, 1000).message();
        let message = Message::read(&bytes).unwrap();
        let page = article(&message, |_| None)?;
        let [Block::Table(rows)] = page.blocks.as_slice() else { panic!() };
        Some(rows.iter().map(|row| row.cells.len()).collect::<Vec<_>>())
    };
    assert_eq!(widths(62, 32), Some(vec![32; 62]));
    assert_eq!(widths(63, 32), None);
    assert_eq!(widths(200, 10), Some(vec![10; 200]));
    assert_eq!(widths(201, 10), None);
}

#[test]
fn list_depth_and_paragraph_count_refuse_the_whole_article() {
    let count = |draft: Draft| {
        let bytes = draft.message();
        let message = Message::read(&bytes).unwrap();
        article(&message, |_| None).map(|page| page.blocks.len())
    };
    let listed = |depth| {
        let mut parts = vec![part(1, PARAGRAPH)];
        for level in 0..depth {
            parts.push(Part { value: 1, ..part(level * 2 + 2, ITEM) });
            parts.push(part(level * 2 + 3, BULLETS));
        }
        let mut draft = Draft::default();
        draft.run("a", Look::default(), &parts);
        draft
    };
    assert_eq!(count(listed(42)), Some(1));
    assert_eq!(count(listed(43)), None);
    assert_eq!(count(paragraphs(5000)), Some(5000));
    assert_eq!(count(paragraphs(5001)), None);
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
