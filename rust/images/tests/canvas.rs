use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

fn layout(width: usize, height: usize, orientation: usize) -> Layout {
    let grid = Grid { cell_width: 2, cell_height: 2, columns: 2, matrix: Some(1), is_full_range: Some(true) };
    Layout { area: Area { x: 0, y: 0, width, height }, colour: grid, alpha: None, orientation }
}

fn gray(luma: &[u8]) -> Planes<'_> {
    let (chroma_width, chroma_height, blue, red) = (0, 0, &[][..], &[][..]);
    Planes { width: 2, height: 2, chroma_width, chroma_height, luma, blue, red, matrix: 1, is_full_range: true }
}

fn levels(pixels: &[u8]) -> Vec<u8> {
    pixels.as_chunks::<4>().0.iter().map(|pixel| pixel[0]).collect()
}

#[test]
fn tiles_side_by_side_are_cut_to_the_area_and_turned() {
    let (left, right) = ([1, 2, 4, 5], [3, 0, 6, 0]);
    let tiles = [gray(&left), gray(&right)];
    for (orientation, expected) in [(1, [1, 2, 3, 4, 5, 6]), (3, [6, 5, 4, 3, 2, 1]), (6, [4, 1, 5, 2, 6, 3])] {
        let mut canvas = Canvas::new(layout(3, 2, orientation), 3, 2, true, Space::Srgb).expect("a canvas");
        assert_eq!(canvas.next(), Some((0, 0)));
        assert!(canvas.draw(&tiles, &[], &mut || false));
        assert_eq!(canvas.next(), None);
        assert_eq!(levels(&canvas.finish().expect("pixels")), expected, "{orientation}");
    }
}

#[test]
fn targets_and_tiles_that_do_not_fit_are_refused() {
    for (width, height) in [(0, 2), (3, 0), (4, 2), (3, 3)] {
        assert!(Canvas::new(layout(3, 2, 1), width, height, false, Space::Srgb).is_none());
    }
    assert!(Canvas::new(layout(5, 2, 1), 5, 2, false, Space::Srgb).is_none());
    assert!(Canvas::new(layout(usize::MAX, 2, 1), 1, 1, false, Space::Srgb).is_none());
    let luma = [0; 4];
    let short = [0; 3];
    for tiles in [vec![gray(&luma)], vec![gray(&luma), gray(&short)]] {
        let mut canvas = Canvas::new(layout(3, 2, 1), 3, 2, false, Space::Srgb).expect("a canvas");
        assert!(!canvas.draw(&tiles, &[], &mut || false));
        assert!(canvas.finish().is_none());
    }
    let mut canvas = Canvas::new(layout(3, 2, 1), 3, 2, false, Space::Srgb).expect("a canvas");
    assert!(!canvas.draw(&[gray(&luma), gray(&luma)], &[], &mut || true));
}
