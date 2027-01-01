use telegram_page_tables::reader::{Item, Line, Rect, ScriptMetrics, Text, Width, column_widths};
use telegram_page_tables::{
    Frame,
    reader::{CellText, Vertical, align, cell_height},
};

#[test]
fn swift_reader() {
    for case in include_str!("reader.txt").lines() {
        let (input, expected) = case.split_once('|').unwrap();
        let mut words = input.split_whitespace().map(|s| s.parse::<i32>().unwrap());
        let mut next = || words.next().unwrap();
        let d = |x: i32| f64::from(x) / 10.;
        let flags = next();
        let text = Text {
            ascent: d(next()),
            descent: d(next()),
            spacing_factor: d(next()),
            scale: d(next()),
            width: d(next()),
            true_line_box: flags & 1 != 0,
            fit_natural_width: flags & 2 != 0,
            anchor_only: flags & 4 != 0,
            script: ScriptMetrics {
                extra_ascent: d(next()),
                extra_descent: d(next()),
                extra_spacing: d(next()),
            },
        };
        let mut data = Vec::new();
        for _ in 0..next() {
            let w = d(next());
            let blank = next() != 0;
            let mut pieces = Vec::new();
            for _ in 0..next() {
                let k = next();
                let [x, width, height, ascent, descent, baseline] =
                    std::array::from_fn(|_| d(next()));
                pieces.push(match k {
                    0 => Item::Image { x, width, height },
                    1 => Item::Formula {
                        x,
                        width,
                        height,
                        ascent,
                        descent,
                        baseline,
                    },
                    2 => Item::Button {
                        x,
                        width,
                        height,
                        ascent,
                        descent,
                        baseline,
                    },
                    3 => Item::Emoji { x, size: width },
                    4 => Item::Spoiler {
                        from: x,
                        to: width,
                        descent,
                        leading: ascent,
                    },
                    _ => Item::Decoration {
                        from: x,
                        to: width,
                        baseline: (k == 6).then_some(baseline),
                    },
                });
            }
            data.push((w, blank, pieces));
        }
        let lines: Vec<_> = data
            .iter()
            .map(|&(width, blank, ref items)| Line {
                width,
                blank,
                rejected: false,
                items,
            })
            .collect();
        let r = text.layout(&lines);
        let mut columns = vec![0.; next() as usize];
        let mut cells = Vec::new();
        let mut spans = Vec::new();
        for _ in 0..next() {
            let a = next() as usize;
            let b = next() as usize;
            let w = Width {
                minimum: d(next()),
                preferred: d(next()),
            };
            if b == a + 1 {
                cells.push((a, w))
            } else {
                spans.push((a..b, w))
            }
        }
        let total = column_widths(
            &mut columns,
            &cells,
            &spans,
            text.width,
            if flags & 8 != 0 { 1. } else { 0. },
        )
        .unwrap();
        let mut actual = vec![
            r.width.to_bits(),
            r.height.to_bits(),
            u64::from(r.scroll),
            total.to_bits(),
        ];
        actual.extend(columns.iter().map(|c| c.to_bits()));
        let mut items = r.items.into_iter();
        let rect = |r: Rect| [r.x, r.y, r.width, r.height].map(f64::to_bits);
        assert_eq!(lines.len(), r.lines.len());
        for (line, frame) in lines.iter().zip(r.lines) {
            actual.extend(rect(frame));
            for _ in line.items {
                actual.extend(rect(items.next().unwrap()));
            }
        }
        assert!(items.next().is_none());
        let cell = CellText {
            y: 0.,
            height: r.height,
            alignment: match flags % 3 {
                0 => Vertical::Top,
                1 => Vertical::Middle,
                _ => Vertical::Bottom,
            },
            ascent: text.ascent,
            descent: text.descent,
            spacing_factor: text.spacing_factor,
        };
        let frame = Frame {
            cell: 0,
            x: 2.,
            y: 0.,
            width: 75.,
            height: r.height + 41.,
        };
        let c = align(&frame, total, flags & 1 != 0, Some(&cell));
        actual.extend(
            [
                cell_height(Some(r.height), &[text.width]).unwrap(),
                c.frame.x,
                c.text_width,
                c.text_y,
                c.line_height,
                c.baseline_shift,
            ]
            .map(f64::to_bits),
        );
        assert_eq!(
            actual,
            expected
                .split_whitespace()
                .map(|s| u64::from_str_radix(s, 16).unwrap())
                .collect::<Vec<_>>(),
            "{input}"
        );
    }
}

#[test]
fn columns_that_fit_exactly_do_not_require_scrolling() {
    let cells = [
        (0, Width { minimum: 120., preferred: 240. }),
        (1, Width { minimum: 199., preferred: 260. }),
    ];
    let mut columns = [0.; 2];
    for border in [0., 1.] {
        let width = 319. + border;
        assert_eq!(column_widths(&mut columns, &cells, &[], width, border), Some(width));
        assert_eq!(columns, [120., 199.]);
        assert_eq!(column_widths(&mut columns, &cells, &[], width - 1., border), Some(500. + border));
        assert_eq!(columns, [240., 260.]);
    }
}

#[test]
fn a_rejected_attempt_only_leaves_its_extra_descent() {
    let text = Text {
        ascent: 16.,
        descent: -4.,
        spacing_factor: 1.,
        scale: 1.,
        width: 100.,
        true_line_box: false,
        fit_natural_width: false,
        anchor_only: false,
        script: ScriptMetrics::default(),
    };
    let button = [Item::Button {
        x: 90.,
        width: 30.,
        height: 40.,
        baseline: 0.,
        ascent: 10.,
        descent: 30.,
    }];
    let image = [Item::Image {
        x: 0.,
        width: 30.,
        height: 30.,
    }];
    let line = |rejected, items| Line {
        width: 50.,
        blank: false,
        rejected,
        items,
    };
    let alone = text.layout(&[line(false, &image)]);
    let retried = text.layout(&[line(true, &button), line(false, &image)]);
    assert_eq!((alone.lines[0].y, alone.height), (1., 14.));
    assert_eq!((retried.lines[0].y, retried.height), (13., 26.));
    assert_eq!((retried.lines.len(), retried.items), (1, alone.items));
}
