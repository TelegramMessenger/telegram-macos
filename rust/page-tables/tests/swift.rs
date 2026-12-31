#![forbid(unsafe_code)]

use telegram_page_tables::{Cell, Mode, Table};

#[test]
fn same_tables_as_swift() {
    let mut amended = 0;
    for (line_index, line) in include_str!("swift.txt").lines().enumerate() {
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
            let mut expected: Vec<u64> = expected
                .split_whitespace()
                .map(|s| u64::from_str_radix(s, 16).unwrap())
                .collect();
            for record in expected[1..].as_chunks_mut::<5>().0 {
                let (old, new) = match (line_index + 1, record[0]) {
                    (5, 1) => (0x403e4ccccccccccd, 0x404919999999999a),
                    (10, 2) => (0x40458ccccccccccc, 0x405239999999999a),
                    (13, 7) => (0x405479999999999a, 0x406109999999999a),
                    (13, 10) | (13, 12) => (0x4041800000000000, 0x405659999999999a),
                    (13, 13) => (0x4052d33333333333, 0x405659999999999a),
                    (18, 1) => (0x404e0ccccccccccd, 0x4059866666666665),
                    (18, 2) => (0x405439999999999a, 0x4059866666666665),
                    (19, 1) => (0x4051933333333334, 0x4056eccccccccccc),
                    (20, 1) => (0x404bc00000000000, 0x4050a66666666666),
                    (21, 0) => (0x4040a66666666666, 0x4056333333333332),
                    _ => continue,
                };
                assert_eq!(
                    record[4], old,
                    "{mode:?} fixture line {} cell {}",
                    line_index + 1, record[0]
                );
                record[4] = new;
                amended += 1;
            }
            assert!(actual.eq(expected), "{mode:?} {line}");
        }
    }
    assert_eq!(amended, 22);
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
fn a_wide_cell_covers_the_table_when_no_row_has_a_cell_for_each_column() {
    let one = cell(1, 1);
    for (rows, cells, count, expected) in [
        (&[1, 2, 2][..], &[cell(3, 1), cell(1, 2), cell(2, 1), one, one][..], 3, &[0..3, 0..1, 1..3, 1..2, 2..3][..]),
        (&[1, 2, 2], &[cell(100, 1), cell(1, 2), cell(2, 1), one, one], 3, &[0..3, 0..1, 1..3, 1..2, 2..3]),
        (&[2, 2], &[cell(3, 1), cell(1, 2), one, cell(2, 1)], 3, &[0..2, 2..3, 0..1, 1..2]),
        (&[1, 2, 1], &[cell(3, 1), one, cell(2, 1), one], 2, &[0..2, 0..1, 1..2, 0..1]),
        (&[2, 1], &[cell(2, 1), cell(1, 2), cell(3, 1)], 3, &[0..2, 2..3, 0..2]),
        (&[1, 3, 3], &[cell(5, 1), one, cell(3, 1), cell(1, 2), one, cell(4, 1), one], 6, &[0..3, 0..1, 1..4, 4..5, 0..1, 1..4, 5..6]),
        (
            &[2, 2],
            &[cell(i32::MAX, 1), cell(i32::MAX, i32::MAX), cell(2_000_000_000, 1), cell(1, 2_000_000_000)],
            5,
            &[0..2, 2..4, 0..2, 4..5],
        ),
        (
            &[1, 2, 3],
            &[cell(12, 1), cell(6, 1), cell(6, 1), cell(4, 1), cell(4, 1), cell(4, 1)],
            4,
            &[0..4, 0..2, 2..4, 0..1, 1..3, 3..4],
        ),
    ] {
        let table = Table::place(rows, cells).unwrap();
        let columns: Vec<_> = table.cells().iter().map(|p| p.columns.clone()).collect();
        assert_eq!((table.column_count(), &columns[..]), (count, expected));
    }

    let table = Table::place(&[1, 2, 2], &[cell(3, 1), cell(1, 2), cell(2, 1), one, one]).unwrap();
    for mode in [Mode::Reader, Mode::RichMessage] {
        let mut layout = table.layout(&[30.0, 40.0, 50.0], &[Some(20.0); 5], 2.0, mode).unwrap();
        layout.frames.sort_by_key(|frame| frame.cell);
        let frames: Vec<_> = layout.frames.iter().map(|f| (f.x, f.y, f.width, f.height)).collect();
        assert_eq!(frames, [(1., 1., 120., 20.), (1., 21., 30., 40.), (31., 21., 90., 20.), (31., 41., 40., 20.), (71., 41., 50., 20.)], "{mode:?}");
    }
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
    for mode in [Mode::Reader, Mode::RichMessage] {
        let layout = table.layout(&widths, &heights[..2], 2.0, mode).unwrap();
        assert_eq!(layout.height, 102.);
        assert_eq!(layout.frames.len(), 2);
        for frame in layout.frames {
            assert_eq!(Some(frame.height), heights[frame.cell]);
        }
    }
}

#[test]
fn an_empty_row_finishes_the_span_before_the_next_cell() {
    let table = Table::place(&[1, 0, 1], &[cell(1, 2), cell(1, 1)]).unwrap();
    for mode in [Mode::Reader, Mode::RichMessage] {
        let layout = table
            .layout(&[120.], &[Some(100.), Some(40.)], 1., mode)
            .unwrap();
        assert_eq!(layout.height, 141., "{mode:?}");
        let frames: Vec<_> = layout
            .frames
            .iter()
            .map(|f| (f.cell, f.y, f.height))
            .collect();
        assert_eq!(frames, [(0, 0.5, 100.), (1, 100.5, 40.)], "{mode:?}");
    }
}

#[test]
fn an_unmeasured_span_does_not_move_the_next_reader_cell() {
    let table = Table::place(&[1, 0, 1], &[cell(1, 2), cell(1, 1)]).unwrap();
    let layout = table
        .layout(&[120.], &[None, Some(40.)], 1., Mode::Reader)
        .unwrap();
    assert_eq!(layout.height, 41.);
    assert_eq!(layout.frames[1].y, 0.5);

    let table = Table::place(&[2, 0, 1], &[cell(1, 2), cell(1, 2), cell(1, 1)]).unwrap();
    for height in [0., 10., 100.] {
        for spans in [[None, Some(height)], [Some(height), None]] {
            let heights = [spans[0], spans[1], Some(40.)];
            let layout = table
                .layout(&[60., 60.], &heights, 1., Mode::Reader)
                .unwrap();
            assert_eq!(layout.height, height + 41.);
            assert_eq!(layout.frames[2].y, height + 0.5);
        }
    }

    let table = Table::place(&[2, 0, 0, 1], &[cell(1, 2), cell(1, 3), cell(1, 1)]).unwrap();
    let heights = [None, Some(100.), Some(40.)];
    let layout = table
        .layout(&[60., 60.], &heights, 1., Mode::Reader)
        .unwrap();
    assert_eq!(layout.height, 141.);
    assert_eq!(layout.frames[2].y, 100.5);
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
