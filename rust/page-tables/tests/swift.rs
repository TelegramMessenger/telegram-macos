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
