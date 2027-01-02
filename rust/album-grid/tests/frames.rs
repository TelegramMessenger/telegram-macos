use telegram_album_grid::{Grid, Options, Size, grid};

fn options(max_size: (f64, f64), spacing: f64, min_width: f64, preview: bool, scale: f64) -> Options {
    Options { max_size: Size { width: max_size.0, height: max_size.1 }, spacing, min_width, preview, scale }
}

fn row(cell: &telegram_album_grid::Cell) -> [f64; 5] {
    [cell.frame.x, cell.frame.y, cell.frame.width, cell.frame.height, f64::from(cell.corners)]
}

fn near(left: f64, right: f64) -> bool {
    (left - right).abs() <= 0.5
}

#[test]
fn a_wide_lead_reserves_space_for_every_bottom_tile() {
    let sizes = [1.5, 2.0, 0.25, 0.25].map(|ratio| Size { width: ratio * 100.0, height: 100.0 });
    for width in [160.0, 302.0, 360.0] {
        let Grid { cells, size } = grid(&sizes, options((width, 300.0), 2.0, 0.0, false, 2.0));
        let bottom: Vec<_> = cells[1..].iter().map(|cell| cell.frame).collect();
        assert_eq!(size.width, width);
        assert_eq!(bottom[0].x, 0.0);
        assert!(near(bottom[2].x + bottom[2].width, width));
        for frame in &bottom {
            assert!(frame.width >= 70f64.min((width - 4.0) / 3.0) - 0.5, "{width}");
        }
        for pair in bottom.windows(2) {
            assert!(near(pair[1].x - (pair[0].x + pair[0].width), 2.0), "{width}");
        }
    }
}

#[test]
fn a_narrow_album_widens_to_the_minimum_and_keeps_spacing() {
    let sizes = [Size { width: 180.0, height: 320.0 }; 4];
    let natural = grid(&sizes, options((360.0, 320.0), 2.0, 0.0, false, 2.0));
    let widened = grid(&sizes, options((360.0, 320.0), 2.0, 320.0, false, 2.0));
    assert!(natural.size.width < 250.0);
    assert_eq!((widened.size.width, widened.size.height), (320.0, natural.size.height));
    let (first, second) = (widened.cells[0].frame, widened.cells[1].frame);
    assert!(near(second.x - (first.x + first.width), 2.0));
    assert!(near(second.x + second.width, 320.0));
}

type Case<'a> = (&'a [f64], bool, f64, (f64, f64), &'a [[f64; 5]]);

#[test]
fn frames_and_outer_corners() {
    let cases: [Case; 13] = [
        (&[], false, 2.0, (0.0, 0.0), &[]),
        (&[1.25], false, 2.0, (125.0, 100.0), &[[0.0, 0.0, 125.0, 100.0, 0.0]]),
        (&[1.5, 1.5], false, 2.0, (302.0, 300.0), &[[0.0, 0.0, 302.0, 149.0, 3.0], [0.0, 151.0, 302.0, 149.0, 12.0]]),
        (&[1.0, 1.0], false, 2.0, (302.0, 150.0), &[[0.0, 0.0, 150.0, 150.0, 5.0], [152.0, 0.0, 150.0, 150.0, 10.0]]),
        (&[0.5, 1.0], false, 2.0, (302.0, 200.0), &[[0.0, 0.0, 100.0, 200.0, 5.0], [102.0, 0.0, 200.0, 200.0, 10.0]]),
        (
            &[0.5, 1.0, 1.0],
            false,
            2.0,
            (301.0, 300.0),
            &[[0.0, 0.0, 150.0, 300.0, 5.0], [152.0, 0.0, 149.0, 149.0, 2.0], [152.0, 151.0, 149.0, 149.0, 8.0]],
        ),
        (
            &[1.0, 1.0, 1.0],
            false,
            2.0,
            (302.0, 300.0),
            &[[0.0, 0.0, 302.0, 196.0, 3.0], [0.0, 198.0, 150.0, 102.0, 4.0], [152.0, 198.0, 150.0, 102.0, 8.0]],
        ),
        (
            &[1.5, 1.0, 1.0, 1.0],
            false,
            2.0,
            (302.0, 298.0),
            &[
                [0.0, 0.0, 302.0, 196.5, 3.0],
                [0.0, 198.5, 99.0, 99.0, 4.0],
                [101.0, 198.5, 99.0, 99.0, 0.0],
                [202.5, 198.5, 99.0, 99.0, 8.0],
            ],
        ),
        (
            &[0.6, 1.0, 1.0, 1.0],
            false,
            2.0,
            (280.5, 300.0),
            &[
                [0.0, 0.0, 180.0, 300.0, 5.0],
                [182.0, 0.0, 98.5, 98.5, 2.0],
                [182.0, 100.5, 98.5, 98.5, 0.0],
                [182.0, 201.0, 98.5, 98.5, 8.0],
            ],
        ),
        (&[3.0, 1.0], false, 2.0, (302.0, 481.5), &[[0.0, 0.0, 302.0, 177.5, 3.0], [0.0, 179.5, 302.0, 302.0, 12.0]]),
        (
            &[0.4, 0.5, 0.6, 0.7, 0.8, 0.7, 0.6, 0.5, 0.4, 0.5],
            false,
            2.0,
            (302.0, 405.0),
            &[
                [0.0, 0.0, 99.0, 148.5, 1.0],
                [101.0, 0.0, 99.0, 148.5, 0.0],
                [202.5, 0.0, 99.0, 148.5, 2.0],
                [0.0, 150.5, 72.0, 103.0, 0.0],
                [74.0, 150.5, 82.5, 103.0, 0.0],
                [158.5, 150.5, 72.0, 103.0, 0.0],
                [233.0, 150.5, 68.5, 103.0, 0.0],
                [0.0, 256.0, 99.0, 148.5, 4.0],
                [101.0, 256.0, 99.0, 148.5, 0.0],
                [202.5, 256.0, 99.0, 148.5, 8.0],
            ],
        ),
        (
            &[0.5, 1.0, 1.69, 3.0, 0.7],
            false,
            1.0,
            (302.0, 443.0),
            &[
                [0.0, 0.0, 150.0, 150.0, 1.0],
                [152.0, 0.0, 150.0, 150.0, 2.0],
                [0.0, 152.0, 302.0, 178.0, 0.0],
                [0.0, 332.0, 188.0, 111.0, 4.0],
                [190.0, 332.0, 111.0, 111.0, 8.0],
            ],
        ),
        (
            &[0.5, 1.0, 1.69, 3.0, 0.7],
            true,
            1.0,
            (302.0, 251.0),
            &[
                [0.0, 0.0, 150.0, 150.0, 1.0],
                [152.0, 0.0, 150.0, 150.0, 2.0],
                [0.0, 152.0, 99.0, 99.0, 4.0],
                [101.0, 152.0, 99.0, 99.0, 0.0],
                [202.0, 152.0, 99.0, 99.0, 8.0],
            ],
        ),
    ];
    for (ratios, preview, scale, size, cells) in cases {
        let sizes: Vec<_> = ratios.iter().map(|ratio| Size { width: ratio * 100.0, height: 100.0 }).collect();
        let layout = grid(&sizes, options((302.0, 300.0), 2.0, 0.0, preview, scale));
        assert_eq!((layout.size.width, layout.size.height), size, "{ratios:?}");
        assert_eq!(layout.cells.iter().map(row).collect::<Vec<_>>(), cells, "{ratios:?}");
    }
}
