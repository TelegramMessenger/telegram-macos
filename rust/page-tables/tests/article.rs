use telegram_page_tables::reader::{align, column_widths};
use telegram_page_tables::{Cell, Layout, Mode, Table};

fn layout(rows: &[usize], spans: &[(i32, i32)], mode: Mode) -> Layout {
    let cells: Vec<_> = spans
        .iter()
        .map(|&(colspan, rowspan)| Cell { colspan, rowspan })
        .collect();
    let table = Table::place(rows, &cells).unwrap();
    assert!((1..=cells.len() * 2).contains(&table.column_count()));
    let room = if mode == Mode::Reader {
        320.
    } else {
        320. - 2. * 17.
    };
    let widths = vec![(room - 1.) / table.column_count() as f64; table.column_count()];
    let result = table
        .layout(&widths, &vec![Some(20.); cells.len()], 1., mode)
        .unwrap();
    assert_eq!(result.frames.len(), cells.len());
    assert!(result.height > 0.);
    assert!(result.frames.iter().all(|f| f.width > 0. && f.height > 0.));
    result
}

#[test]
fn reader_counts_columns_that_no_single_row_fills() {
    let spans = [(2, 1), (1, 1), (1, 1), (2, 1)];
    let cells: Vec<_> = spans
        .iter()
        .map(|&(colspan, rowspan)| Cell { colspan, rowspan })
        .collect();
    let table = Table::place(&[2, 2], &cells).unwrap();
    assert_eq!(table.column_count(), 3);
    assert_eq!(table.cells()[1].columns.end, 3);
    assert_eq!(table.cells()[3].columns.end, 3);
    let frames = layout(&[2, 2], &spans, Mode::Reader).frames;
    assert!(
        frames
            .iter()
            .all(|f| align(f, 320., false, None).text_width > 0.)
    );
    assert_eq!(frames[1].x, frames[0].x + frames[0].width);
    for i in [1, 3] {
        assert_eq!(frames[i].x + frames[i].width, 319.5);
    }
}

#[test]
fn enormous_spans_stay_bounded_in_reader_and_rich_messages() {
    let large = 2_000_000_000;
    for (mode, last) in [(Mode::Reader, (large, 1)), (Mode::RichMessage, (1, large))] {
        let spans = [(i32::MAX, 1), (i32::MAX, i32::MAX), (large, 1), last];
        let table = layout(&[2, 2], &spans, mode);
        assert!(table.frames.iter().all(|f| f.x + f.width < 5000.));
        if mode == Mode::Reader {
            let cells: Vec<_> = spans
                .iter()
                .map(|&(colspan, rowspan)| Cell { colspan, rowspan })
                .collect();
            let placed = Table::place(&[2, 2], &cells).unwrap();
            let mut widths = vec![0.; placed.column_count()];
            let total = column_widths(&mut widths, &[], &[], 320., 1.).unwrap();
            assert!(total > 0.);
        }
    }
}

#[test]
fn rich_message_keeps_valid_spans() {
    let table = layout(
        &[1, 2, 1],
        &[(2, 1), (1, 2), (1, 1), (1, 1)],
        Mode::RichMessage,
    );
    let mut frames = table.frames;
    frames.sort_by_key(|f| f.cell);
    assert_eq!(frames[0].width, frames[1].width + frames[2].width);
    assert_eq!(frames[1].height, frames[2].height + frames[3].height);
    assert_eq!(frames[2].x, frames[3].x);
}

#[test]
fn reader_draws_spans_past_the_last_row() {
    let frames = layout(&[2, 2], &[(1, 1), (1, 1), (1, 2), (1, 1)], Mode::Reader).frames;
    let labels = ["Day", "Lesson", "Mon", "Math"];
    assert_eq!(
        frames.iter().map(|f| labels[f.cell]).collect::<Vec<_>>(),
        labels
    );
    assert_eq!(frames[3].x, frames[1].x);
}

#[test]
fn both_layouts_finish_spans_before_final_row_cells() {
    for mode in [Mode::Reader, Mode::RichMessage] {
        let frames = layout(&[2, 0, 1], &[(1, 3), (1, 1), (1, 1)], mode).frames;
        assert_eq!(frames.iter().map(|f| f.cell).collect::<Vec<_>>(), [1, 0, 2]);
        assert_eq!(frames[0].y, frames[1].y);
        assert!(frames[1].x < frames[0].x);
        assert_eq!(frames[2].x, frames[0].x);
        assert!(frames[2].y > frames[0].y);
        assert_eq!(
            frames[1].y + frames[1].height,
            frames[2].y + frames[2].height
        );
    }
}

#[test]
fn both_layouts_skip_every_column_covered_by_a_row_span() {
    let mut spans = [(1, 1); 10];
    spans[1].1 = 3;
    spans[3].1 = 3;
    spans[5].1 = 2;
    for mode in [Mode::Reader, Mode::RichMessage] {
        let frames = layout(&[5, 3, 2], &spans, mode).frames;
        for (i, a) in frames.iter().enumerate() {
            for b in &frames[i + 1..] {
                assert!(
                    a.x + a.width <= b.x + 1.
                        || b.x + b.width <= a.x + 1.
                        || a.y + a.height <= b.y + 1.
                        || b.y + b.height <= a.y + 1.,
                    "{a:?} overlaps {b:?}"
                );
            }
        }
    }
}
