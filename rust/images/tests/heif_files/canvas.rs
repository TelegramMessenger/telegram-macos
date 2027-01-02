use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};
use telegram_images::heif::{Layer, Picture};

use crate::writer::{Item, Writer, aperture, auxiliary, single, tiles};

#[derive(Clone)]
struct Tile {
    size: (usize, usize),
    chroma: (usize, usize),
    luma: Vec<u8>,
    blue: Vec<u8>,
    red: Vec<u8>,
    matrix: usize,
    is_full_range: bool,
}

impl Tile {
    fn plain([level, blue, red]: [u8; 3], width: usize, height: usize) -> Self {
        let chroma = (width.div_ceil(2), height.div_ceil(2));
        let plane = |value| vec![value; chroma.0 * chroma.1];
        let luma = vec![level; width * height];
        let (blue, red) = (plane(blue), plane(red));
        Self { size: (width, height), chroma, luma, blue, red, matrix: 6, is_full_range: true }
    }

    fn planes(&self) -> Planes<'_> {
        Planes {
            width: self.size.0,
            height: self.size.1,
            chroma_width: self.chroma.0,
            chroma_height: self.chroma.1,
            luma: &self.luma,
            blue: &self.blue,
            red: &self.red,
            matrix: self.matrix,
            is_full_range: self.is_full_range,
        }
    }
}

struct File {
    bytes: Vec<u8>,
    picture: Picture,
}

impl File {
    fn new(writer: &Writer) -> Self {
        let bytes = writer.written();
        let picture = Picture::parse(&bytes).expect("a picture");
        Self { bytes, picture }
    }

    fn numbered(columns: usize, rows: usize, width: usize, height: usize) -> Self {
        Self::new(&numbered(columns, rows, width, height))
    }

    fn drawn(
        &self,
        (width, height): (usize, usize),
        is_turned: bool,
        decode: impl Fn(&[u8]) -> Tile,
    ) -> Option<Vec<[u8; 4]>> {
        let picture = &self.picture;
        let grid = |layer: &Layer| Grid {
            cell_width: layer.cell.0,
            cell_height: layer.cell.1,
            columns: layer.columns,
            matrix: layer.color.matrix.map(|matrix| matrix as usize),
            is_full_range: layer.color.is_full_range,
        };
        let [x, y, across, down] =
            [picture.area.x, picture.area.y, picture.area.width, picture.area.height].map(|side| side as usize);
        let layout = Layout {
            area: Area { x, y, width: across, height: down },
            colour: grid(&picture.colour),
            alpha: picture.alpha.as_ref().map(grid),
            orientation: picture.orientation,
        };
        let space = if picture.colour.color.primaries == Some(12) { Space::DisplayP3 } else { Space::Srgb };
        let mut canvas = Canvas::new(layout, width, height, is_turned, space)?;
        let row = |layer: &Layer, row: usize| -> Vec<Tile> {
            let coded = &layer.pictures[row * layer.columns..][..layer.columns];
            coded.iter().map(|coded| decode(&self.bytes[picture.extents(coded)[0].clone()])).collect()
        };
        while let Some((colour, alpha)) = canvas.next() {
            let colour = row(&picture.colour, colour);
            let alpha = picture.alpha.as_ref().map_or(Vec::new(), |layer| row(layer, alpha));
            let [colour, alpha] = [&colour, &alpha].map(|tiles| tiles.iter().map(Tile::planes).collect::<Vec<_>>());
            if !canvas.draw(&colour, &alpha, &mut || false) {
                return None;
            }
        }
        Some(canvas.finish()?.as_chunks().0.to_vec())
    }

    fn levels(&self, size: (usize, usize), is_turned: bool) -> Option<Vec<u8>> {
        Some(self.drawn(size, is_turned, gray(4))?.iter().map(|pixel| pixel[0]).collect())
    }
}

fn numbered(columns: usize, rows: usize, width: usize, height: usize) -> Writer {
    let mut writer = tiles(columns, rows, width, height, 4);
    for (level, item) in (1..).zip(&mut writer.items[..columns * rows]) {
        item.data = vec![10 * level];
    }
    writer
}

fn gray(side: usize) -> impl Fn(&[u8]) -> Tile {
    move |data| Tile::plain([data[0], 128, 128], side, side)
}

#[test]
fn tiles_are_joined_row_by_row_and_cut_to_the_picture() {
    let pixels = File::numbered(2, 2, 6, 5).drawn((6, 5), false, gray(4)).unwrap();
    let levels: Vec<u8> = pixels.iter().map(|pixel| pixel[0]).collect();
    let upper = [10, 10, 10, 10, 20, 20];
    assert_eq!(levels, [upper, upper, upper, upper, [30, 30, 30, 30, 40, 40]].concat());
    assert_eq!(pixels[0], [10, 10, 10, 255]);
}

#[test]
fn planes_larger_than_the_cell_are_refused() {
    let file = File::numbered(2, 1, 8, 4);
    assert!(file.drawn((8, 4), false, gray(4)).is_some());
    assert!(file.drawn((8, 4), false, gray(6)).is_none());
    assert!(file.drawn((8, 4), false, |_| Tile::plain([1, 128, 128], 4, 6)).is_none());
}

#[test]
fn planes_smaller_than_the_cell_are_refused() {
    assert!(File::numbered(2, 2, 8, 8).drawn((8, 8), false, gray(2)).is_none());
}

#[test]
fn the_cut_comes_before_the_turn_and_the_turn_only_when_asked() {
    let mut writer = numbered(2, 1, 8, 4);
    writer.properties.extend([aperture(4, 2, 0, 0), (*b"irot", vec![3])]);
    writer.items[2].properties.extend([4, 5]);
    let file = File::new(&writer);
    assert_eq!((file.picture.width, file.picture.height, file.picture.orientation), (4, 2, 6));
    assert_eq!(file.levels((4, 2), false).unwrap(), [10, 10, 20, 20, 10, 10, 20, 20]);
    assert_eq!(file.levels((4, 2), true).unwrap(), [10, 10, 10, 10, 20, 20, 20, 20]);
}

#[test]
fn a_reduced_picture_averages_the_pixels_under_it() {
    let file = File::numbered(2, 2, 8, 8);
    assert_eq!(file.levels((2, 2), false).unwrap(), [10, 20, 30, 40]);
    assert_eq!(file.levels((1, 1), false).unwrap(), [25]);
    assert_eq!(file.levels((9, 8), false), None);
    assert_eq!(file.levels((0, 1), false), None);
}

#[test]
fn the_matrix_and_range_of_the_picture_give_its_colors() {
    let file = File::new(&single(2, 2, &[]));
    for (color, matrix, is_full_range, [red, green, blue]) in [
        ([76, 85, 255], 6, true, [254, 0, 0]),
        ([81, 90, 240], 6, false, [254, 0, 0]),
        ([63, 102, 240], 1, false, [255, 1, 0]),
        ([235, 128, 128], 1, false, [255, 255, 255]),
        ([16, 128, 128], 1, false, [0, 0, 0]),
        ([20, 30, 40], 0, true, [40, 20, 30]),
    ] {
        let pixels = file.drawn((1, 1), false, |_| Tile { matrix, is_full_range, ..Tile::plain(color, 2, 2) });
        assert_eq!(pixels.unwrap(), [[blue, green, red, 255]], "{color:?} {matrix} {is_full_range}");
    }
}

#[test]
fn the_color_property_of_the_file_outranks_the_stream() {
    let drawn = |color: [u8; 7], tile: Tile| {
        let file = File::new(&single(2, 2, &[(*b"colr", [b"nclx", &color[..]].concat())]));
        let [blue, green, red, _] = file.drawn((1, 1), false, |_| tile.clone()).unwrap()[0];
        [red, green, blue]
    };
    let pixel = |color, planes| drawn(color, Tile::plain(planes, 2, 2));
    assert_eq!(pixel([0, 1, 0, 13, 0, 6, 0x80], [180, 100, 170]), [239, 160, 130]);
    let matched = pixel([0, 12, 0, 13, 0, 6, 0x80], [180, 100, 170]);
    assert!(matched.iter().zip([253_u8, 155, 124]).all(|(found, wanted)| found.abs_diff(wanted) <= 1), "{matched:?}");
    assert_eq!(pixel([0, 12, 0, 13, 0, 1, 0], [63, 102, 240]), [255, 0, 0]);
    let narrow = Tile { matrix: 1, is_full_range: false, ..Tile::plain([180, 100, 170], 2, 2) };
    assert_eq!(drawn([0, 1, 0, 13, 0, 6, 0x80], narrow), [239, 160, 130]);
}

#[test]
fn halved_color_samples_sit_on_the_even_rows_and_columns() {
    let tile = Tile { blue: vec![0, 100, 200, 60], matrix: 0, ..Tile::plain([0; 3], 4, 4) };
    let pixels = File::new(&single(4, 4, &[])).drawn((4, 4), false, |_| tile.clone()).unwrap();
    let blue: Vec<u8> = pixels.iter().map(|pixel| pixel[0]).collect();
    assert_eq!(blue, [0, 50, 100, 100, 100, 90, 80, 80, 200, 130, 60, 60, 200, 130, 60, 60]);
}

#[test]
fn the_alpha_picture_multiplies_the_colors() {
    let mut writer = single(2, 2, &[]);
    writer.properties.push(auxiliary("urn:mpeg:hevc:2015:auxid:1"));
    writer.items[0].data = vec![200];
    writer.items.push(Item { data: vec![51], properties: vec![1, 2, 3], ..Item::default() });
    writer.references = vec![(*b"auxl", 2, vec![1])];
    assert_eq!(File::new(&writer).drawn((2, 2), false, gray(2)).unwrap()[0], [40, 40, 40, 51]);
}
