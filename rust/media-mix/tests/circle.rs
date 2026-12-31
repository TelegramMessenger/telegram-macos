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
