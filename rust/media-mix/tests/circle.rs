#![forbid(unsafe_code)]

use telegram_media_mix::{Circle, Color, Decoration, Matrix, Picture, Size, Turn};

const CAMERA: Size = Size { width: 40, height: 30 };
const COLOR: Color = Color { matrix: Matrix::Bt709, full_range: false };

fn camera() -> Vec<u8> {
    (0..CAMERA.bytes().unwrap()).map(|index| (index * 37 % 251) as u8).collect()
}

fn decoration(rgba: &[u8], frames: usize) -> Decoration<'_> {
    let size = Size { width: 4, height: 6 };
    Decoration { watermark: Picture { size, rgba }, planes: Picture { size, rgba }, frames }
}

fn picture(decoration: Option<Decoration>, turn: Turn, frame: usize) -> Vec<u8> {
    let mut circle = Circle::new(32, COLOR, decoration).unwrap();
    circle.aim(CAMERA, turn, frame).unwrap();
    let mut picture = vec![0; 32 * 32 * 3 / 2];
    circle.draw(&camera(), &mut picture).unwrap();
    picture
}

#[test]
fn only_whole_frames_of_a_known_size_are_drawn() {
    for side in [0, 14, 17, 4098, usize::MAX] {
        assert!(Circle::new(side, COLOR, None).is_none());
    }
    let mut circle = Circle::new(32, COLOR, None).unwrap();
    let (camera, mut picture) = (camera(), vec![0; 32 * 32 * 3 / 2]);
    assert!(circle.draw(&camera, &mut picture).is_none());
    for (width, height) in [(40, 15), (15, 40), (0, 0), (40, 4097), (usize::MAX, 40)] {
        assert!(circle.aim(Size { width, height }, Turn::None, 0).is_none());
    }
    circle.aim(CAMERA, Turn::None, usize::MAX).unwrap();
    assert!(circle.draw(&camera[1..], &mut picture).is_none());
    assert!(circle.draw(&camera, &mut picture[1..]).is_none());
    assert!(circle.draw(&camera, &mut picture).is_some());
}

#[test]
fn a_damaged_decoration_leaves_the_circle_plain() {
    let rgba: Vec<u8> = (0..24u8).flat_map(|index| [index * 9, 40, 90, 255]).collect();
    let plain = picture(None, Turn::Half, 1);
    assert_ne!(picture(Some(decoration(&rgba, 2)), Turn::Half, 1), plain);
    for damaged in [
        decoration(&rgba[4..], 2),
        decoration(&rgba[1..], 2),
        decoration(&[], 2),
        decoration(&rgba, 0),
        decoration(&rgba, 7),
    ] {
        assert_eq!(picture(Some(damaged), Turn::Half, 1), plain);
    }
}

#[test]
fn the_plane_goes_round() {
    let rgba: Vec<u8> = (0..24u8).flat_map(|index| [index * 9, 40, 90, 255]).collect();
    let frames = [0, 1, 2, 3, 4, 5].map(|frame| picture(Some(decoration(&rgba, 3)), Turn::None, frame));
    assert_eq!(frames[..3], frames[3..]);
    assert!(frames[0] != frames[1] && frames[1] != frames[2]);
}

struct CameraFrame {
    width: usize,
    height: usize,
    turn: Turn,
    planes: Vec<u8>,
}

impl CameraFrame {
    fn new(
        width: usize,
        height: usize,
        turn: Turn,
        mut luma: impl FnMut(usize, usize) -> u8,
        mut chroma: impl FnMut(usize, usize) -> (u8, u8),
    ) -> Self {
        let columns = width.div_ceil(2);
        let rows = height.div_ceil(2);
        let mut planes = Vec::with_capacity(width * height + columns * rows * 2);
        for index in 0..width * height {
            planes.push(luma(index % width, index / width));
        }
        let pairs: Vec<(u8, u8)> = (0..columns * rows).map(|index| chroma(index % columns, index / columns)).collect();
        planes.extend(pairs.iter().map(|pair| pair.0));
        planes.extend(pairs.iter().map(|pair| pair.1));
        Self { width, height, turn, planes }
    }

    fn size(&self) -> Size {
        Size { width: self.width, height: self.height }
    }

    fn display_size(&self) -> (usize, usize) {
        match self.turn {
            Turn::None | Turn::Half => (self.width, self.height),
            Turn::Quarter | Turn::ThreeQuarters => (self.height, self.width),
        }
    }

    fn upright(&self, column: usize, row: usize) -> u8 {
        let (x, y) = match self.turn {
            Turn::None => (column, row),
            Turn::Quarter => (row, self.height - 1 - column),
            Turn::Half => (self.width - 1 - column, self.height - 1 - row),
            Turn::ThreeQuarters => (self.width - 1 - row, column),
        };
        self.planes[y * self.width + x]
    }
}

fn fill_decoration(rgba: [u8; 4]) -> (Vec<u8>, Vec<u8>) {
    let image = |width: usize, height: usize| {
        let mut pixels = Vec::with_capacity(width * height * 4);
        for _ in 0..width * height / 2 {
            pixels.extend_from_slice(&rgba);
        }
        pixels.resize(width * height * 4, 0);
        pixels
    };
    (image(60, 60), image(30, 60))
}

fn render_circle(
    camera: &CameraFrame,
    side: usize,
    color: Color,
    decoration: Option<(&[u8], &[u8])>,
    frame: usize,
) -> Vec<u8> {
    let deco = decoration.map(|(watermark, planes)| Decoration {
        watermark: Picture { size: Size { width: 60, height: 60 }, rgba: watermark },
        planes: Picture { size: Size { width: 30, height: 60 }, rgba: planes },
        frames: 2,
    });
    let mut circle = Circle::new(side, color, deco).unwrap();
    circle.aim(camera.size(), camera.turn, frame).unwrap();
    let mut output = vec![0; side * side * 3 / 2];
    circle.draw(&camera.planes, &mut output).unwrap();
    output
}

fn pixel_rgb(color: Color, planes: &[u8], side: usize, column: usize, row: usize) -> [i32; 3] {
    let mut rgba = vec![0; side * side * 4];
    color.pixels(planes, Size { width: side, height: side }, telegram_media_mix::Order::Rgba, 1, &mut rgba).unwrap();
    let start = (row * side + column) * 4;
    [i32::from(rgba[start]), i32::from(rgba[start + 1]), i32::from(rgba[start + 2])]
}

#[test]
fn the_circle_is_the_mirrored_middle_of_the_camera() {
    let mut circle = Circle::new(200, COLOR, None).unwrap();
    let mut output = vec![0; 200 * 200 * 3 / 2];
    for (width, height) in [(200, 200), (320, 200), (200, 320)] {
        for turn in [Turn::None, Turn::Quarter, Turn::Half, Turn::ThreeQuarters] {
            let camera =
                CameraFrame::new(width, height, turn, |column, row| (16 + (column * 7 + row * 13) % 200) as u8, |_, _| (128, 128));
            circle.aim(camera.size(), camera.turn, 0).unwrap();
            circle.draw(&camera.planes, &mut output).unwrap();
            let (display_width, display_height) = camera.display_size();
            let (shift_x, shift_y) = ((display_width - 200) / 2, (display_height - 200) / 2);
            for (column, row) in [(100, 100), (99, 100), (30, 100), (170, 60), (100, 5), (100, 190), (60, 160)] {
                assert_eq!(
                    output[row * 200 + column],
                    camera.upright(shift_x + 199 - column, shift_y + row),
                    "{width}x{height} {column} {row}"
                );
            }
        }
    }
}

#[test]
fn every_size_keeps_its_colors_and_has_a_dark_surround() {
    for (width, height, full_range) in [(1280, 720, false), (641, 483, true), (64, 48, false), (16, 16, true)] {
        for matrix in [Matrix::Bt601, Matrix::Bt709] {
            let color = Color { matrix, full_range };
            let camera = CameraFrame::new(width, height, Turn::None, |_, _| 176, |_, _| (88, 200));
            let rendered = render_circle(&camera, 300, color, None, 0);
            let black = if full_range { 0 } else { 16 };
            let middle = 150 * 300 + 150;
            let chroma = 90_000;
            assert_eq!([rendered[middle], rendered[chroma + 75 * 151], rendered[chroma + 22_500 + 75 * 151]], [176, 88, 200]);
            assert_eq!(i32::from(rendered[0]), black + (176 - black) / 4);
            assert_eq!([rendered[chroma], rendered[chroma + 22_500]], [118, 146]);
        }
    }
}

#[test]
fn a_scaled_picture_is_the_average_of_the_camera() {
    let camera = CameraFrame::new(600, 600, Turn::None, |column, row| if (column + row) % 2 == 0 { 20 } else { 220 }, |_, _| (128, 128));
    let rendered = render_circle(&camera, 300, COLOR, None, 0);
    assert!(rendered[150 * 300 + 50..150 * 300 + 250].iter().all(|&value| value == 120));
    let edge = CameraFrame::new(1280, 720, Turn::None, |column, _| if column < 640 { 40 } else { 200 }, |_, _| (128, 128));
    let halves = render_circle(&edge, 300, COLOR, None, 0);
    assert_eq!([100, 149, 150, 200].map(|column| halves[150 * 300 + column]), [200, 200, 40, 40]);
}

#[test]
fn the_surround_carries_the_logo_and_the_moving_plane() {
    let camera = CameraFrame::new(320, 200, Turn::None, |_, _| 124, |_, _| (128, 128));
    let (watermark, planes) = fill_decoration([255, 0, 0, 255]);
    let first = render_circle(&camera, 200, COLOR, Some((&watermark, &planes)), 2);
    let second = render_circle(&camera, 200, COLOR, Some((&watermark, &planes)), 3);
    for (column, row, source, is_red) in [
        (195, 155, &first, true),
        (195, 195, &first, false),
        (3, 190, &first, true),
        (3, 190, &second, false),
        (3, 3, &first, false),
        (195, 3, &first, false),
    ] {
        let rgb = pixel_rgb(COLOR, source, 200, column, row);
        assert_eq!(rgb[0] > 240 && rgb[1] < 12 && rgb[2] < 12, is_red, "{column} {row} {rgb:?}");
        if !is_red {
            assert_eq!(rgb, [31, 31, 31]);
        }
    }
    assert_eq!(first[100 * 200 + 100], 124);
}

#[test]
fn every_turn_and_size_keeps_its_exact_pixels() {
    let mut state: u32 = 7;
    let next = |state: &mut u32| {
        *state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (*state >> 24) as u8
    };
    let (watermark, planes) = fill_decoration([255, 0, 0, 255]);
    let mut sums = Vec::new();
    for (width, height, side) in [(320usize, 200usize, 120usize), (97, 131, 64), (40, 30, 90), (363, 482, 120)] {
        for turn in [Turn::None, Turn::Quarter, Turn::Half, Turn::ThreeQuarters] {
            let columns = width.div_ceil(2);
            let rows = height.div_ceil(2);
            let pairs: Vec<(u8, u8)> = (0..columns * rows).map(|_| (next(&mut state), next(&mut state))).collect();
            let mut cam_planes = Vec::with_capacity(width * height + columns * rows * 2);
            for _ in 0..width * height {
                cam_planes.push(next(&mut state));
            }
            cam_planes.extend(pairs.iter().map(|pair| pair.0));
            cam_planes.extend(pairs.iter().map(|pair| pair.1));
            let camera = CameraFrame { width, height, turn, planes: cam_planes };
            let rendered = render_circle(&camera, side, COLOR, Some((&watermark, &planes)), 3);
            let hash = rendered.iter().fold(2_166_136_261u32, |acc, &byte| (acc ^ u32::from(byte)).wrapping_mul(16_777_619));
            sums.push(hash);
        }
    }
    assert_eq!(
        sums,
        [
            1_523_584_348, 1_390_807_559, 4_085_677_267, 1_375_290_853,
            599_795_873, 474_788_451, 958_178_024, 595_892_246,
            126_546_276, 3_039_135_132, 3_822_748_534, 1_837_584_134,
            1_247_798_356, 3_174_368_445, 3_981_085_670, 1_953_591_166,
        ]
    );
}

#[test]
fn the_picture_has_the_colors_of_the_frame() {
    let wanted = [200u8, 40, 90, 255];
    let (watermark, planes) = fill_decoration(wanted);
    for (matrix, full_range) in [(Matrix::Bt601, false), (Matrix::Bt601, true), (Matrix::Bt709, false), (Matrix::Bt709, true)] {
        let color = Color { matrix, full_range };
        let camera = CameraFrame::new(200, 200, Turn::None, |_, _| 124, |_, _| (128, 128));
        let rendered = render_circle(&camera, 200, color, Some((&watermark, &planes)), 0);
        for (column, row) in [(195, 155), (3, 190)] {
            let rgb = pixel_rgb(color, &rendered, 200, column, row);
            assert!(rgb.iter().zip(wanted).all(|(&got, expected)| (got - i32::from(expected)).abs() <= 2));
        }
    }
}
