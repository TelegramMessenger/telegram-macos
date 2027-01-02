use telegram_document_text::markdown::{self, ComponentKind};

fn blocks(source: &str, wanted: ComponentKind) -> Vec<String> {
    let page = markdown::read(source.as_bytes(), |_| None).0.unwrap();
    let mut found: Vec<(u32, String)> = Vec::new();
    for run in &page.runs {
        let mut id = run.component;
        while id > 0 {
            let component = &page.components[id as usize - 1];
            if component.kind == wanted {
                let start = run.location as usize;
                let end = start + run.length as usize;
                let slice = std::str::from_utf8(&page.text[start..end]).unwrap();
                match found.iter_mut().find(|(seen, _)| *seen == id) {
                    Some((_, text)) => text.push_str(slice),
                    None => found.push((id, slice.to_owned())),
                }
                break;
            }
            id = component.parent;
        }
    }
    found.into_iter().map(|(_, text)| text).collect()
}

fn table_rows(source: &str) -> Vec<Vec<String>> {
    let page = markdown::read(source.as_bytes(), |_| None).0.unwrap();
    let mut rows: Vec<(u32, Vec<(u32, String)>)> = Vec::new();
    for run in &page.runs {
        let mut cell_id = 0;
        let mut row_id = 0;
        let mut id = run.component;
        while id > 0 {
            let component = &page.components[id as usize - 1];
            if component.kind == ComponentKind::Cell && cell_id == 0 {
                cell_id = id;
            }
            if matches!(component.kind, ComponentKind::HeaderRow | ComponentKind::Row) && row_id == 0 {
                row_id = id;
            }
            id = component.parent;
        }
        if row_id == 0 || cell_id == 0 {
            continue;
        }
        let start = run.location as usize;
        let end = start + run.length as usize;
        let slice = std::str::from_utf8(&page.text[start..end]).unwrap();
        let row = match rows.iter_mut().find(|(seen, _)| *seen == row_id) {
            Some((_, cells)) => cells,
            None => {
                rows.push((row_id, Vec::new()));
                &mut rows.last_mut().unwrap().1
            }
        };
        match row.iter_mut().find(|(seen, _)| *seen == cell_id) {
            Some((_, text)) => text.push_str(slice),
            None => row.push((cell_id, slice.to_owned())),
        }
    }
    rows.into_iter().map(|(_, cells)| cells.into_iter().map(|(_, text)| text).collect()).collect()
}

#[test]
fn escaped_backslash_before_pipe_splits_table_cells() {
    let source = "| a | b |\n|---|---|\n| foo\\\\|bar |\n";
    assert_eq!(table_rows(source), vec![vec!["a", "b"], vec!["foo\\", "bar"]]);

    let four = "| a | b |\n|---|---|\n| foo\\\\\\\\|bar |\n";
    assert_eq!(table_rows(four), vec![vec!["a", "b"], vec!["foo\\\\", "bar"]]);

    let code = "| a | b |\n|---|---|\n| `x\\\\`|y |\n";
    assert_eq!(table_rows(code), vec![vec!["a", "b"], vec!["x\\\\", "y"]]);
}

#[test]
fn escaped_backslash_before_pipe_in_header_starts_a_table() {
    let source = "a\\\\|b\n---|---\n1|2\n";
    assert_eq!(table_rows(source), vec![vec!["a\\", "b"], vec!["1", "2"]]);
}

#[test]
fn escaped_pipe_after_odd_backslashes_stays_in_cell() {
    let one = "| a | b |\n|---|---|\n| x\\|y | z |\n";
    assert_eq!(table_rows(one), vec![vec!["a", "b"], vec!["x|y", "z"]]);

    let three = "| a | b |\n|---|---|\n| x\\\\\\|y | z |\n";
    assert_eq!(table_rows(three), vec![vec!["a", "b"], vec!["x\\|y", "z"]]);
}

#[test]
fn paragraph_before_table_keeps_escaped_backslash_before_pipe() {
    let even = "a\\\\|b\nh1 | h2\n---|---\n1 | 2\n";
    assert_eq!(blocks(even, ComponentKind::Paragraph), vec!["a\\|b"]);
    assert_eq!(table_rows(even), vec![vec!["h1", "h2"], vec!["1", "2"]]);

    let code = "`a\\\\|b`\nh1 | h2\n---|---\n1 | 2\n";
    assert_eq!(blocks(code, ComponentKind::Paragraph), vec!["a\\\\|b"]);

    let one = "a\\|b\nh1 | h2\n---|---\n1 | 2\n";
    assert_eq!(blocks(one, ComponentKind::Paragraph), vec!["a|b"]);

    let three = "a\\\\\\|b\nh1 | h2\n---|---\n1 | 2\n";
    assert_eq!(blocks(three, ComponentKind::Paragraph), vec!["a\\|b"]);
}
