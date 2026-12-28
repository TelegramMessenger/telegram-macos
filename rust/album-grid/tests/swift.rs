mod text;

#[test]
fn swift_answers() {
    let mut lines = include_str!("swift.txt").lines();
    let mut cases = 0;
    while let (Some(input), Some(expected)) = (lines.next(), lines.next()) {
        let (sizes, options) = text::case(input);
        assert_eq!(text::answer(&sizes, options), expected, "{input}");
        cases += 1;
    }
    assert_eq!(cases, 250);
}

#[test]
fn portrait_rows_at_each_capacity() {
    use telegram_album_grid::{Options, Size, grid};

    let options = Options {
        max_size: Size { width: 300.0, height: 320.0 },
        spacing: 0.0,
        min_width: 0.0,
        preview: false,
        scale: 2.0,
    };
    let portraits = [Size { width: 3.0, height: 5.0 }; 13];
    for expected in [&[2, 3][..], &[3, 3], &[3, 3, 3], &[3, 4, 3], &[2, 3, 3, 3], &[3, 3, 3, 3], &[13]] {
        let count = expected.iter().sum::<usize>();
        let layout = grid(&portraits[..count], options);
        let rows: Vec<_> = layout.cells.chunk_by(|a, b| a.frame.y == b.frame.y).map(<[_]>::len).collect();
        assert_eq!(rows, expected, "{count} portraits");
    }
}
