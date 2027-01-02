use crate::{Codecs, random};
use telegram_tiff_pictures::{PhotoshopPicture, Size};

const RED: [u8; 8] = [0, 40, 128, 255, 200, 100, 60, 20];
const GREEN: [u8; 8] = [255, 200, 128, 0, 30, 90, 150, 210];
const BLUE: [u8; 8] = [10, 250, 128, 60, 70, 130, 190, 240];
const ORIENTATION: [u8; 26] = [0x4d, 0x4d, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0];

fn number(value: i64, size: usize) -> Vec<u8> {
    value.to_be_bytes()[8 - size..].to_vec()
}

fn section(content: &[u8]) -> Vec<u8> {
    [number(content.len() as i64, 4), content.to_vec()].concat()
}

fn layers(count: i64) -> Vec<u8> {
    [section(&number(count, 2)), number(0, 4)].concat()
}

struct Writer {
    width: usize,
    height: usize,
    mode: i64,
    depth: usize,
    planes: Vec<Vec<u8>>,
    palette: Vec<u8>,
    resources: Vec<(i64, Vec<u8>)>,
    layers: Vec<u8>,
    is_packed: bool,
    is_big: bool,
}

impl Writer {
    fn new(mode: i64, depth: usize, planes: Vec<Vec<u8>>) -> Self {
        Self {
            width: 4,
            height: 2,
            mode,
            depth,
            planes,
            palette: Vec::new(),
            resources: Vec::new(),
            layers: Vec::new(),
            is_packed: false,
            is_big: false,
        }
    }

    fn file(&self) -> Vec<u8> {
        let mut blocks = Vec::new();
        for (name, content) in &self.resources {
            blocks.extend([&b"8BIM"[..], &number(*name, 2), b"\x02ab\0", &section(content)].concat());
            blocks.resize(blocks.len() + content.len() % 2, 0);
        }
        let mut file = [&b"8BPS\0"[..], &[1 + u8::from(self.is_big)], &[0; 6]].concat();
        let wide = if self.is_big { 4 } else { 2 };
        for (value, size) in [(self.planes.len(), 2), (self.height, 4), (self.width, 4), (self.depth, 2)] {
            file.extend(number(value as i64, size));
        }
        file.extend(number(self.mode, 2));
        file.extend([&self.palette, &blocks].into_iter().flat_map(|content| section(content)));
        file.extend(number(self.layers.len() as i64, 2 * wide));
        file.extend(&self.layers);
        file.extend(number(self.is_packed.into(), 2));
        if !self.is_packed {
            file.extend(self.planes.concat());
            return file;
        }
        let row_bytes = (self.width * self.depth).div_ceil(8);
        let rows: Vec<_> = self
            .planes
            .iter()
            .flat_map(|plane| plane.chunks(row_bytes))
            .map(|row| [&[row_bytes as u8 - 1], row].concat())
            .collect();
        file.extend(rows.iter().flat_map(|row| number(row.len() as i64, wide)));
        file.extend(rows.concat());
        file
    }
}

fn planes() -> Vec<Vec<u8>> {
    [RED, GREEN, BLUE].map(Vec::from).into()
}

fn colors() -> Vec<[u8; 3]> {
    (0..8).map(|index| [RED[index], GREEN[index], BLUE[index]]).collect()
}

fn opaque(colors: &[[u8; 3]]) -> Vec<[u8; 4]> {
    colors.iter().map(|[red, green, blue]| [*red, *green, *blue, 255]).collect()
}

fn deep(plane: &[u8]) -> Vec<u8> {
    plane.iter().flat_map(|value| [*value, 0x91]).collect()
}

fn float(plane: &[u8]) -> Vec<u8> {
    plane.iter().flat_map(|value| (f32::from(*value) / 255.0).to_be_bytes()).collect()
}

fn drawn(file: &[u8], size: Option<(usize, usize)>, is_turned: bool) -> Option<Vec<[u8; 4]>> {
    let picture = PhotoshopPicture::new(file)?;
    let (width, height) = size.unwrap_or((picture.width, picture.height));
    let pixels = picture.premultiplied_bgra(Size { width, height }, is_turned, &Codecs::stopping_at(usize::MAX))?;
    Some(pixels.as_chunks().0.iter().map(|[blue, green, red, alpha]| [*red, *green, *blue, *alpha]).collect())
}

fn pixels(file: &[u8]) -> Option<Vec<[u8; 4]>> {
    drawn(file, None, false)
}

fn has_alpha(file: &[u8]) -> Option<bool> {
    PhotoshopPicture::new(file).map(|picture| picture.has_alpha)
}

fn check(mut writer: Writer, expected: &[[u8; 4]], tolerance: u8, name: &str) {
    for is_packed in [false, true] {
        writer.is_packed = is_packed;
        let found = pixels(&writer.file()).expect(name);
        assert_eq!(found.len(), expected.len(), "{name}");
        let is_near =
            found.as_flattened().iter().zip(expected.as_flattened()).all(|(a, b)| a.abs_diff(*b) <= tolerance);
        assert!(is_near, "{name} {found:?} {expected:?}");
    }
}

#[test]
fn every_mode_looks_as_with_image_io() {
    let gray = opaque(&RED.map(|value| [value; 3]));
    let colors = opaque(&colors());
    check(Writer::new(3, 8, planes()), &colors, 0, "rgb");
    check(Writer::new(3, 16, planes().iter().map(|plane| deep(plane)).collect()), &colors, 1, "rgb 16");
    check(Writer::new(3, 32, planes().iter().map(|plane| float(plane)).collect()), &colors, 0, "rgb 32");
    check(Writer::new(1, 8, vec![RED.to_vec()]), &gray, 0, "gray");
    check(Writer::new(1, 32, vec![float(&RED)]), &gray, 0, "gray 32");
    check(Writer { palette: vec![1, 2, 3], ..Writer::new(8, 8, vec![RED.to_vec()]) }, &gray, 0, "duotone");
    let mut lab = opaque(&[
        [47, 0, 178],
        [127, 0, 0],
        [121, 119, 119],
        [0, 255, 255],
        [0, 237, 255],
        [0, 107, 87],
        [95, 40, 0],
        [113, 0, 0],
    ]);
    check(Writer::new(9, 8, planes()), &lab, 2, "lab");
    lab[0][0] = 49;
    check(Writer::new(9, 16, planes().iter().map(|plane| deep(plane)).collect()), &lab, 2, "lab 16");
    let bits = [0, 1, 0, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1].map(|bit| [bit * 255; 3]);
    let bitmap = Writer::new(0, 1, vec![vec![0b1010_0000, 0b0100_0000, 0, 0b1000_0000]]);
    check(Writer { width: 10, ..bitmap }, &opaque(&bits), 0, "bitmap");
    let palette: Vec<u8> = (0..768).map(|index| (index * 7 + index / 256) as u8).collect();
    let indexed = RED.map(|index| [0, 256, 512].map(|start| palette[start + usize::from(index)]));
    check(Writer { palette, ..Writer::new(2, 8, vec![RED.to_vec()]) }, &opaque(&indexed), 0, "indexed");
}

#[test]
fn indexed_transparency_is_applied_before_scaling() {
    let palette = vec![200; 768];
    let resources = vec![(1047, vec![0, 255])];
    let indexed = Writer::new(2, 8, vec![vec![255, 0]]);
    let mut writer = Writer { width: 2, height: 1, palette, resources, ..indexed };
    for is_packed in [false, true] {
        writer.is_packed = is_packed;
        let file = writer.file();
        assert_eq!(has_alpha(&file), Some(true));
        assert_eq!(pixels(&file), Some(vec![[0; 4], [200, 200, 200, 255]]));
        assert_eq!(drawn(&file, Some((1, 1)), false), Some(vec![[100, 100, 100, 127]]));
    }
    for invalid in [&[][..], &[0], &[1, 0], &[255, 255], &[0, 255, 0]] {
        writer.resources = vec![(1047, invalid.to_vec())];
        let file = writer.file();
        assert_eq!(has_alpha(&file), Some(false));
        assert_eq!(pixels(&file), Some(vec![[200, 200, 200, 255]; 2]));
    }
    let resources = vec![(1047, vec![0, 0])];
    writer.resources = resources.clone();
    writer.planes.push(vec![128, 255]);
    writer.layers = layers(-1);
    check(writer, &[[73, 73, 73, 128], [0; 4]], 0, "indexed with an alpha plane");
    check(Writer { resources, ..Writer::new(3, 8, planes()) }, &opaque(&colors()), 0, "RGB ignores the index");
}

#[test]
fn ink_is_stored_the_other_way_round() {
    let with_black = |black: u8| [planes(), vec![vec![black; 8]]].concat();
    let colors = opaque(&colors());
    check(Writer::new(4, 8, with_black(255)), &colors, 0, "no black");
    check(Writer::new(4, 8, with_black(0)), &[[0, 0, 0, 255]; 8], 0, "all black");
    check(Writer::new(4, 16, with_black(255).iter().map(|plane| deep(plane)).collect()), &colors, 1, "16 bits");
}

#[test]
fn only_the_transparency_of_the_layers_is_alpha() {
    let alpha: [u8; 8] = [0, 255, 128, 255, 200, 255, 0, 128];
    let expected = alpha.map(|alpha| ((90 * u32::from(alpha) + 127) / 255) as u8);
    let whitened: Vec<u8> = expected.iter().zip(alpha).map(|(color, alpha)| 255 - alpha + color).collect();
    let (layered, flat) = (layers(-1), layers(2));
    let transparency = vec![(1053, vec![0; 4])];
    let selection = vec![(1053, vec![0, 0, 0, 6])];
    for (depth, layers, resources) in
        [(8, layered.clone(), vec![]), (8, layered.clone(), transparency.clone()), (16, vec![], transparency.clone())]
    {
        let planes = [&whitened, &whitened, &whitened, &alpha.to_vec()]
            .map(|plane| plane.iter().flat_map(|value| vec![*value; depth / 8]).collect())
            .into();
        let mut writer = Writer { resources, layers, ..Writer::new(3, depth, planes) };
        let file = writer.file();
        assert_eq!(has_alpha(&file), Some(true));
        for (pixel, (color, alpha)) in pixels(&file).expect("pixels").iter().zip(expected.iter().zip(alpha)) {
            assert_eq!(pixel[3], alpha);
            assert!(pixel[0].abs_diff(*color) <= 1);
        }
        for (layers, resources) in [
            (vec![], vec![]),
            (flat.clone(), vec![]),
            (flat.clone(), selection.clone()),
            (layered.clone(), selection.clone()),
        ] {
            (writer.layers, writer.resources) = (layers, resources);
            let file = writer.file();
            assert_eq!(has_alpha(&file), Some(false));
            assert_eq!(pixels(&file), Some(whitened.iter().map(|value| [*value, *value, *value, 255]).collect()));
        }
        writer.planes.pop();
        (writer.layers, writer.resources) = (layered.clone(), transparency.clone());
        assert_eq!(has_alpha(&writer.file()), Some(false));
    }
}

#[test]
fn a_big_document_has_longer_lengths() {
    let planes = || vec![RED.to_vec(), GREEN.to_vec(), BLUE.to_vec(), vec![0, 255, 128, 255, 200, 255, 0, 128]];
    for is_packed in [false, true] {
        for count in [-1, 2] {
            let small = Writer { layers: layers(count), is_packed, ..Writer::new(3, 8, planes()) };
            let big_layers = [number(2, 8), number(count, 2), number(0, 4)].concat();
            let big = Writer { layers: big_layers, is_packed, is_big: true, ..Writer::new(3, 8, planes()) }.file();
            assert!(PhotoshopPicture::matches(&big));
            assert_eq!(has_alpha(&big), Some(count < 0));
            assert_eq!(pixels(&big), pixels(&small.file()));
        }
    }
}

#[test]
fn resources_are_read_past_each_other() {
    let resources = vec![(1011, vec![1, 2, 3]), (1057, vec![0, 0, 0, 1, 1]), (1058, ORIENTATION.to_vec())];
    let mut writer = Writer { resources, ..Writer::new(3, 8, planes()) };
    let file = writer.file();
    let orientation = |file: &[u8]| PhotoshopPicture::new(file).map(|picture| picture.orientation);
    assert_eq!(orientation(&file), Some(6));
    let colors = opaque(&colors());
    assert_eq!(drawn(&file, None, true), Some([4, 0, 5, 1, 6, 2, 7, 3].map(|index| colors[index]).into()));
    writer.resources[1].1[4] = 0;
    assert_eq!(orientation(&writer.file()), None, "a file without a finished picture");
    writer.resources = vec![(1058, ORIENTATION[..12].to_vec())];
    assert_eq!(orientation(&writer.file()), Some(1));
}

#[test]
fn a_smaller_picture_takes_the_mean_of_its_pixels() {
    let file = Writer::new(1, 8, vec![vec![0, 100, 50, 50, 200, 100, 50, 250]]).file();
    assert_eq!(drawn(&file, Some((2, 1)), false), Some(vec![[100, 100, 100, 255]; 2]));
    assert_eq!(drawn(&file, Some((5, 2)), false), None);
    let picture = PhotoshopPicture::new(&file).expect("a picture");
    assert!(picture.premultiplied_bgra(Size { width: 4, height: 2 }, false, &Codecs::stopping_at(1)).is_none());
}

#[test]
fn files_that_cannot_be_read_are_refused() {
    let file = Writer::new(3, 8, planes()).file();
    assert!(PhotoshopPicture::new(&file).is_some());
    assert!(PhotoshopPicture::new(&file[..file.len() - 1]).is_none());
    for (place, bytes) in [
        (0, &b"8BPT"[..]),
        (4, &[0, 2]),
        (12, &[0, 2]),
        (12, &[0, 57]),
        (14, &[0; 4]),
        (14, &[0x7f, 0xff, 0xff, 0xff]),
        (18, &[0xff; 4]),
        (22, &[0, 1]),
        (22, &[0, 7]),
        (24, &[0, 7]),
        (24, &[0, 5]),
        (24, &[0, 2]),
        (26, &[0xff; 4]),
        (30, &[0, 0, 0xff, 0]),
        (34, &[0, 0, 0xff, 0]),
        (38, &[0, 2]),
    ] {
        let mut changed = file.clone();
        changed[place..place + bytes.len()].copy_from_slice(bytes);
        assert!(PhotoshopPicture::new(&changed).is_none(), "{place} {bytes:?}");
    }
}

#[test]
fn palettes_and_depths_of_another_size_are_refused() {
    let indexed = |size| Writer { palette: vec![7; size], ..Writer::new(2, 8, vec![RED.to_vec()]) }.file();
    assert!(PhotoshopPicture::new(&indexed(768)).is_some());
    for size in [0, 3, 767, 769] {
        assert!(PhotoshopPicture::new(&indexed(size)).is_none(), "{size}");
    }
    for (mode, count, depth) in [(0, 1, 8), (2, 1, 16), (4, 4, 32), (8, 1, 16), (9, 3, 32)] {
        let palette = vec![7; 768];
        let writer = Writer { palette, ..Writer::new(mode, depth, vec![vec![0; depth]; count]) };
        assert!(PhotoshopPicture::new(&writer.file()).is_none(), "mode {mode}, {depth} bits");
    }
}

#[test]
fn damaged_files_are_refused_or_drawn_without_harm() {
    let mut next = random(41);
    for (mode, count) in [(3, 4), (1, 2), (2, 1), (4, 5), (9, 3)] {
        for is_packed in [false, true] {
            let planes = (0..count).map(|plane| (0..8).map(|index| index * 9 + plane).collect()).collect();
            let palette = if mode == 2 { vec![7; 768] } else { Vec::new() };
            let resources = vec![(1039, vec![1; 140]), (1058, ORIENTATION[..8].to_vec())];
            let writer = Writer { palette, resources, layers: layers(-1), is_packed, ..Writer::new(mode, 8, planes) };
            let file = writer.file();
            for length in 0..file.len() {
                pixels(&file[..length]);
            }
            for _ in 0..400 {
                let mut damaged = file.clone();
                for _ in 0..=next(3) {
                    let place = next(damaged.len());
                    damaged[place] = next(256) as u8;
                }
                if let Some(picture) = PhotoshopPicture::new(&damaged)
                    && picture.width * picture.height < 4096
                {
                    assert_eq!(pixels(&damaged).map(|pixels| pixels.len()), Some(picture.width * picture.height));
                }
            }
        }
    }
}

#[test]
fn embedded_linear_gray_profile_reaches_tiff_and_photoshop() {
    let mut profile = vec![0u8; 160];
    let parts: [(usize, &[u8]); 9] = [
        (3, &[160]),
        (16, b"GRAYXYZ "),
        (36, b"acsp"),
        (131, &[1]),
        (132, b"kTRC"),
        (139, &[144]),
        (143, &[14]),
        (144, b"curv"),
        (155, &[1, 1]),
    ];
    for (place, bytes) in parts {
        profile[place..place + bytes.len()].copy_from_slice(bytes);
    }
    let levels = [0u8, 46, 128, 255];
    let linear = [0u8, 118, 188, 255];
    for (embedded, expected) in [(&[][..], levels), (&profile[..], linear), (&profile[..profile.len() - 1], levels)] {
        let mut tiff = crate::writer::Writer::new(4, 1, vec![levels.to_vec()]);
        if !embedded.is_empty() {
            let values: Vec<i64> = embedded.iter().map(|byte| i64::from(*byte)).collect();
            tiff = tiff.with(34675, &values);
        }
        let photoshop = Writer {
            height: 1,
            resources: vec![(1039, embedded.to_vec())],
            ..Writer::new(1, 8, vec![levels.to_vec()])
        };
        let wanted: Vec<[u8; 4]> = expected.into_iter().map(|value| [value, value, value, 255]).collect();
        let tiff_pixels = crate::pixels(&tiff.file()).unwrap();
        let flat: Vec<u8> = wanted.iter().copied().flatten().collect();
        assert_eq!(tiff_pixels, flat);
        assert_eq!(pixels(&photoshop.file()).as_deref(), Some(&wanted[..]));
    }
}
