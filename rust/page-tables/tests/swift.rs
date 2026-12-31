#![forbid(unsafe_code)]

use telegram_page_tables::{Cell, Mode, Table};

#[test]
fn same_tables_as_swift() {
    for line in include_str!("swift.txt").lines() {
        let fields: Vec<_> = line.split('|').collect();
        let numbers = |i: usize| {
            fields[i]
                .split_whitespace()
                .map(|n| n.parse::<i32>().unwrap())
        };
        let border: f64 = fields[0].parse().unwrap();
        let rows: Vec<_> = numbers(1).map(|n| n as usize).collect();
        let mut cells = Vec::new();
        let mut heights = Vec::new();
        for c in numbers(2).collect::<Vec<_>>().chunks(3) {
            cells.push(Cell {
                colspan: c[0],
                rowspan: c[1],
            });
            heights.push((c[2] >= 0).then_some(c[2] as f64 / 10.0));
        }
        let widths: Vec<_> = numbers(3).map(|n| n as f64 / 10.0).collect();
        let table = Table::place(&rows, &cells).unwrap();
        assert_eq!(
            table.column_count(),
            fields[4].parse::<usize>().unwrap(),
            "{line}"
        );
        let ranges = table
            .cells()
            .iter()
            .flat_map(|p| [p.columns.start, p.columns.end, p.rows.len()]);
        assert!(ranges.eq(numbers(5).map(|n| n as usize)), "{line}");
        for (mode, expected) in [(Mode::Reader, fields[6]), (Mode::RichMessage, fields[7])] {
            let layout = table.layout(&widths, &heights, border, mode).unwrap();
            let frames = layout.frames.iter().flat_map(|f| {
                [
                    f.cell as u64,
                    f.x.to_bits(),
                    f.y.to_bits(),
                    f.width.to_bits(),
                    f.height.to_bits(),
                ]
            });
            let actual = std::iter::once(layout.height.to_bits()).chain(frames);
            assert!(
                actual.eq(expected
                    .split_whitespace()
                    .map(|s| u64::from_str_radix(s, 16).unwrap())),
                "{mode:?} {line}"
            );
        }
    }
}

#[test]
fn incomplete_table() {
    let c = Cell {
        colspan: 1,
        rowspan: 1,
    };
    assert!(Table::place(&[], &[c]).is_none());
    assert!(Table::place(&[1, usize::MAX], &[c]).is_none());
    assert!(
        Table::place(&[1], &[c])
            .unwrap()
            .layout(&[], &[], 0.0, Mode::Reader)
            .is_none()
    );
}

fn cell(colspan: i32, rowspan: i32) -> Cell {
    Cell { colspan, rowspan }
}

#[test]
fn spans_fit_the_widest_row_and_remaining_rows() {
    for widths in [&[][..], &[0], &[0, 0]] {
        let table = Table::place(widths, &[]).unwrap();
        assert_eq!(table.column_count(), 0);
        for mode in [Mode::Reader, Mode::RichMessage] {
            let layout = table.layout(&[], &[], 2.0, mode).unwrap();
            assert_eq!(layout.height, 2.0);
            assert!(layout.frames.is_empty());
        }
    }
    for (span, expected) in [
        (i32::MIN, 1),
        (-1, 1),
        (0, 1),
        (1, 1),
        (2, 2),
        (4, 4),
        (5, 4),
        (i32::MAX, 4),
    ] {
        let mut cells = [cell(1, 1); 5];
        cells[0] = cell(span, span);
        let table = Table::place(&[1, 4], &cells).unwrap();
        assert_eq!(table.cells()[0].columns, 0..expected);
        assert_eq!(table.cells()[0].rows, 0..expected.min(2));
    }
    let cells = [
        cell(i32::MAX, i32::MAX),
        cell(2_000_000_000, 1),
        cell(1, 1),
        cell(1, 1),
    ];
    let table = Table::place(&[2, 2], &cells).unwrap();
    assert_eq!(table.cells()[0].rows, 0..2);
    assert_eq!(table.cells()[0].columns, 0..2);
    assert_eq!(table.cells()[1].columns, 2..4);
}

#[test]
fn covered_columns_clear_when_their_span_ends() {
    let cells = [
        cell(2, 3),
        cell(1, 2),
        cell(0, 0),
        cell(1, 1),
        cell(2, 1),
        cell(1, 1),
        cell(1, 1),
    ];
    let table = Table::place(&[3, 1, 2, 1], &cells).unwrap();
    let columns: Vec<_> = table.cells().iter().map(|p| p.columns.clone()).collect();
    assert_eq!(columns, [0..2, 2..3, 3..4, 3..4, 2..4, 4..5, 0..1]);
}

#[test]
fn a_spanning_cell_stretches_the_last_row() {
    let cells = [cell(1, 2), cell(1, 1), cell(1, 1)];
    let heights = [Some(100.0), Some(20.0), Some(20.0)];
    let widths = [30.0, 50.0];
    let table = Table::place(&[2, 1], &cells).unwrap();
    let mut layout = table.layout(&widths, &heights, 2.0, Mode::Reader).unwrap();
    assert_eq!(layout.height, 102.0);
    layout.frames.sort_by_key(|frame| frame.cell);
    let frames: Vec<_> = layout
        .frames
        .iter()
        .map(|f| (f.x, f.y, f.width, f.height))
        .collect();
    assert_eq!(
        frames,
        [
            (1., 1., 30., 100.),
            (31., 1., 50., 20.),
            (31., 21., 50., 80.)
        ]
    );

    let table = Table::place(&[2, 0], &cells[..2]).unwrap();
    for (mode, height) in [(Mode::Reader, 22.0), (Mode::RichMessage, 102.0)] {
        let layout = table.layout(&widths, &heights[..2], 2.0, mode).unwrap();
        assert_eq!(layout.height, height);
        assert_eq!(layout.frames.len(), 2);
        for frame in layout.frames {
            assert_eq!(Some(frame.height), heights[frame.cell]);
        }
    }
}

#[test]
fn ending_spans_share_the_final_row_height() {
    let widths = [30.0, 40.0, 50.0];
    for mode in [Mode::Reader, Mode::RichMessage] {
        let table = Table::place(&[3, 1], &[cell(1, 2), cell(1, 2), cell(1, 1), cell(1, 1)]).unwrap();
        for (a, b) in [(20.0, 80.0), (80.0, 20.0)] {
            let mut layout = table.layout(&widths, &[Some(a), Some(b), Some(10.), Some(10.)], 2., mode).unwrap();
            layout.frames.sort_by_key(|frame| frame.cell);
            let frames: Vec<_> = layout.frames.iter().map(|f| (f.x, f.y, f.width, f.height)).collect();
            assert_eq!(layout.height, 82.0);
            assert_eq!(frames, [(1., 1., 30., 80.), (31., 1., 40., 80.), (71., 1., 50., 10.), (71., 11., 50., 70.)], "{mode:?} {a} {b}");
        }
        let table = Table::place(&[2, 2, 1], &[cell(1, 3), cell(1, 1), cell(1, 2), cell(1, 1), cell(1, 1)]).unwrap();
        for (a, c) in [(30.0, 80.0), (90.0, 20.0)] {
            let mut layout = table.layout(&widths, &[Some(a), Some(10.), Some(c), Some(10.), Some(10.)], 2., mode).unwrap();
            layout.frames.sort_by_key(|frame| frame.cell);
            let frames: Vec<_> = layout.frames.iter().map(|f| (f.x, f.y, f.width, f.height)).collect();
            assert_eq!(layout.height, 92.0);
            assert_eq!(frames, [(1., 1., 30., 90.), (31., 1., 40., 10.), (31., 11., 40., 80.), (71., 11., 50., 10.), (71., 21., 50., 70.)], "{mode:?} {a} {c}");
        }
    }
}
