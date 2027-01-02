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
fn identity_matrix_respects_the_rgb_range_of_the_picture() {
    let tile = Planes {
        chroma_width: 2,
        chroma_height: 2,
        blue: &[16, 235, 16, 255],
        red: &[16, 235, 235, 0],
        matrix: 0,
        ..gray(&[16, 235, 126, 16])
    };
    for (full, expected) in [
        (false, [0, 0, 0, 255, 255, 255, 255, 255, 0, 128, 255, 255, 255, 0, 0, 255]),
        (true, [16, 16, 16, 255, 235, 235, 235, 255, 16, 126, 235, 255, 255, 16, 0, 255]),
    ] {
        let mut picture = layout(2, 2, 1);
        picture.colour.columns = 1;
        picture.colour.matrix = Some(0);
        picture.colour.is_full_range = Some(full);
        let mut canvas = Canvas::new(picture, 2, 2, false, Space::Srgb).expect("a canvas");
        assert!(canvas.draw(&[tile], &[], &mut || false));
        assert_eq!(canvas.finish().expect("pixels"), expected);
    }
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
