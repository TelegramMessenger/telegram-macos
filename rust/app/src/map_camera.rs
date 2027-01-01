use loom_bridge::border;
use telegram_map_camera::{Camera, Coordinate, Size, place};

border! {
    fill telegram_map_tiles = fill_tiles;
    fill telegram_map_focus = fill_focus;
    fill telegram_map_place = fill_place;
    fill telegram_map_coordinate = fill_coordinate;
}

const HEAD: usize = 12;
const CELL: usize = 4;

fn numbers<const COUNT: usize>(bytes: &[u8]) -> Option<[f64; COUNT]> {
    let (values, rest) = bytes.as_chunks::<8>();
    if values.len() != COUNT || !rest.is_empty() {
        return None;
    }
    let mut result = [0.0; COUNT];
    for (value, bytes) in result.iter_mut().zip(values) {
        *value = f64::from_le_bytes(*bytes);
    }
    result.iter().all(|value| value.is_finite()).then_some(result)
}

fn write(output: &mut [u8], values: &[f64]) -> Option<()> {
    let target = output.get_mut(..values.len().checked_mul(8)?)?;
    for (bytes, value) in target.as_chunks_mut::<8>().0.iter_mut().zip(values) {
        *bytes = value.to_le_bytes();
    }
    Some(())
}

pub fn fill_tiles(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    tiles(input, output).is_some()
}

fn tiles(input: &[u8], output: &mut [u8]) -> Option<()> {
    let [x, y, side, width, height, level, column, row] = numbers(input)?;
    let room = (output.len() / 8).checked_sub(HEAD)? / CELL;
    let held = [level as i64, column as i64, row as i64];
    let cover = Camera::of_side(x, y, side).cover(Size { width, height }, held)?;
    let count = cover.cells.len().min(room);
    let head = [
        cover.level as f64,
        cover.column as f64,
        cover.row as f64,
        cover.corner.x,
        cover.corner.y,
        cover.left,
        cover.right,
        cover.top,
        cover.bottom,
        cover.smallest,
        cover.largest,
        count as f64,
    ];
    write(output, &head)?;
    for (bytes, cell) in output.get_mut(HEAD * 8..)?.chunks_exact_mut(CELL * 8).zip(&cover.cells) {
        write(bytes, &[cell.x as f64, cell.row as f64, cell.left, cell.top])?;
    }
    Some(())
}

pub fn fill_focus(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    focus(input, output).is_some()
}

fn focus(input: &[u8], output: &mut [u8]) -> Option<()> {
    let [latitude, longitude, span, width, height] = numbers(input)?;
    let camera = Camera::around(Coordinate::new(latitude, longitude)?, span, Size { width, height });
    write(output, &[camera.x, camera.y, camera.side()])
}

pub fn fill_place(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    place_of(input, output).is_some()
}

fn place_of(input: &[u8], output: &mut [u8]) -> Option<()> {
    let [latitude, longitude, meters] = numbers(input)?;
    let (point, length) = place(Coordinate::new(latitude, longitude)?, meters);
    write(output, &[point.x, point.y, length])
}

pub fn fill_coordinate(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    coordinate(input, output).is_some()
}

fn coordinate(input: &[u8], output: &mut [u8]) -> Option<()> {
    let [x, y] = numbers(input)?;
    let found = Camera { x, y, zoom: 0.0 }.center()?;
    write(output, &[found.latitude(), found.longitude()])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run<const COUNT: usize>(
        fill: fn(u64, &[u8], &mut [u8]) -> bool,
        input: &[f64],
    ) -> Option<[f64; COUNT]> {
        let input: Vec<u8> = input.iter().flat_map(|value| value.to_le_bytes()).collect();
        let mut output = vec![0; COUNT * 8];
        fill(0, &input, &mut output).then(|| numbers(&output)).flatten()
    }

    #[test]
    fn tiles_come_with_their_head() {
        let view = [0.5, 0.5, 1024.0, 512.0, 512.0, -1.0, 0.0, 0.0];
        let found: [f64; HEAD + 4 * CELL] = run(fill_tiles, &view).unwrap();
        assert_eq!(found[..5], [2.0, 1.0, 1.0, 0.25, 0.25]);
        assert_eq!(found[5..9], [0.25, 0.75, 0.25, 0.75]);
        assert_eq!(found[11], 4.0);
        assert_eq!(found[HEAD..HEAD + CELL], [1.0, 1.0, 0.0, 0.0]);
        let short: [f64; HEAD + 2 * CELL] = run(fill_tiles, &view).unwrap();
        assert_eq!(short[11], 2.0);
        assert!(run::<4>(fill_tiles, &view).is_none());
    }

    #[test]
    fn a_focus_and_its_place_agree() {
        let [x, y, side] = run(fill_focus, &[48.8584, 2.2945, 0.005, 600.0, 400.0]).unwrap();
        let [px, py, length] = run(fill_place, &[48.8584, 2.2945, 100.0]).unwrap();
        assert!((x - px).abs() < 1e-12 && (y - py).abs() < 1e-12);
        assert!(side > 256.0 && length > 0.0);
        let [latitude, longitude] = run(fill_coordinate, &[x, y]).unwrap();
        assert!((latitude - 48.8584).abs() < 1e-9 && (longitude - 2.2945).abs() < 1e-9);
    }

    #[test]
    fn wrong_numbers_have_no_answer() {
        assert!(run::<3>(fill_focus, &[91.0, 0.0, 1.0, 10.0, 10.0]).is_none());
        assert!(run::<3>(fill_place, &[f64::NAN, 0.0, 1.0]).is_none());
        assert!(run::<2>(fill_coordinate, &[0.5]).is_none());
        assert!(run::<32>(fill_tiles, &[0.5, 0.5, 1024.0, 0.0, 0.0, 0.0, 0.0, 0.0]).is_none());
    }
}
