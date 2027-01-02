use telegram_map_camera::{Camera, Coordinate, Cover, Point, Size, place};

const SIZE: Size = Size { width: 1000.0, height: 560.0 };

fn cover(camera: Camera, held: [i64; 3]) -> Cover {
    camera.cover(SIZE, held).expect("a view with a size has tiles")
}

fn fits(cover: &Cover, camera: Camera) -> bool {
    let side = camera.side();
    let (half, tall) = (SIZE.width / side / 2.0, SIZE.height / side / 2.0);
    side > cover.smallest
        && side < cover.largest
        && camera.x - half >= cover.left
        && camera.x + half <= cover.right
        && camera.y - tall >= cover.top
        && camera.y + tall <= cover.bottom
}

#[test]
fn cells_are_the_tiles_of_the_view() {
    for zoom in [2.0, 7.4, 7.6, 12.0, 19.0] {
        let camera = Camera { x: 0.6173, y: 0.3141, zoom };
        let (tiles, found) = (camera.tiles(SIZE), cover(camera, [-1, 0, 0]));
        let scale = camera.side() / (256.0 * (found.level as f64).exp2());
        let left = SIZE.width / 2.0 + (found.corner.x - camera.x) * camera.side();
        let top = SIZE.height / 2.0 + (found.corner.y - camera.y) * camera.side();
        assert_eq!(tiles.len(), found.cells.len());
        assert!(fits(&found, camera), "{zoom}");
        for (tile, cell) in tiles.iter().zip(&found.cells) {
            assert_eq!((tile.zoom, tile.x, tile.y), (found.level, cell.x, cell.row));
            assert!((left + cell.left * scale - tile.origin.x).abs() < 1e-3);
            assert!((top + cell.top * scale - tile.origin.y).abs() < 1e-3);
        }
    }
}

#[test]
fn a_cover_is_enough_until_an_edge_or_another_level() {
    let camera = Camera { x: 0.5, y: 0.5, zoom: 10.0 };
    let found = cover(camera, [-1, 0, 0]);
    let side = camera.side();
    assert!(fits(&found, Camera { x: 0.5 + 11.0 / side, ..camera }));
    assert!(!fits(&found, Camera { x: 0.5 + 13.0 / side, ..camera }));
    assert!(fits(&found, Camera { zoom: 10.4, ..camera }));
    assert!(!fits(&found, Camera { zoom: 10.6, ..camera }));
    assert!(!fits(&found, Camera { zoom: 9.4, ..camera }));
}

#[test]
fn the_corner_stays_while_the_tiles_are_near() {
    let camera = Camera { x: 0.5, y: 0.5, zoom: 10.0 };
    let first = cover(camera, [-1, 0, 0]);
    let held = [first.level, first.column, first.row];
    let step = 256.0 / camera.side();
    let near = cover(Camera { x: 0.5 + 3.0 * step, ..camera }, held);
    assert_eq!([near.level, near.column, near.row], held);
    for old in &first.cells {
        for new in near.cells.iter().filter(|new| (new.column, new.row) == (old.column, old.row)) {
            assert_eq!((new.left, new.top), (old.left, old.top));
        }
    }
    let far = cover(Camera { x: 0.5 + 90.0 * step, ..camera }, held);
    assert_ne!(far.column, held[1]);
    let deeper = cover(Camera { zoom: 11.0, ..camera }, held);
    assert_ne!(deeper.column, held[1]);
}

#[test]
fn columns_go_on_past_the_date_line() {
    let found = cover(Camera { x: 1.0, y: 0.5, zoom: 4.0 }, [-1, 0, 0]);
    let mut columns: Vec<_> = found.cells.iter().map(|cell| (cell.column, cell.x)).collect();
    columns.sort_unstable();
    columns.dedup();
    assert_eq!(columns, [(14, 14), (15, 15), (16, 0), (17, 1)]);
    assert!(found.right > 1.0);
}

#[test]
fn nothing_ends_where_the_world_or_the_levels_end() {
    let widest = cover(Camera { x: 0.5, y: 0.5, zoom: 0.0 }, [-1, 0, 0]);
    assert!(widest.top < -1.0 && widest.bottom > 2.0 && widest.smallest == 0.0);
    let deepest = cover(Camera { x: 0.5, y: 0.5, zoom: 19.0 }, [-1, 0, 0]);
    assert!(deepest.largest > 1e12);
    assert!(Camera::default().cover(Size::default(), [0, 0, 0]).is_none());
    assert!(Camera { x: f64::NAN, ..Camera::default() }.cover(SIZE, [0, 0, 0]).is_none());
}

#[test]
fn a_place_has_a_point_and_a_length() {
    let (middle, length) = place(Coordinate::new(0.0, 0.0).unwrap(), 40_075_016.7);
    assert_eq!((middle, length), (Point { x: 0.5, y: 0.5 }, 1.0));
    let (north, longer) = place(Coordinate::new(60.0, 90.0).unwrap(), 40_075_016.7);
    assert!((longer - 2.0).abs() < 1e-9 && north.x == 0.75 && north.y < 0.5);
}

#[test]
fn a_side_names_the_same_view_as_its_zoom() {
    let camera = Camera::of_side(0.25, 0.75, 256.0 * 1024.0);
    assert_eq!(camera, Camera { x: 0.25, y: 0.75, zoom: 10.0 });
    assert_eq!(camera.side(), 262_144.0);
}
