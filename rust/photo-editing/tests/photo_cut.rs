#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use telegram_photo_editing::{PhotoCut, Rect, Size, Turn};

const TURNS: [Option<Turn>; 4] = [None, Some(Turn::Right), Some(Turn::Down), Some(Turn::Left)];

fn channels(first: u8) -> [u8; 4] {
    [first, first + 50, first + 100, first + 150]
}

fn picture(width: usize, height: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(width * height * 4);
    for idx in 0..(width * height) {
        out.extend_from_slice(&channels(idx as u8));
    }
    out
}

fn shown(turn: Option<Turn>, is_mirrored: bool, crop: Option<Rect>) -> Option<Vec<u8>> {
    let cut = PhotoCut::new(3, 2, turn, is_mirrored, crop)?;
    let part = cut.pixels(&picture(3, 2))?;
    assert_eq!(part.len(), (cut.columns * cut.rows * 4) as usize);
    let first: Vec<u8> = part.chunks_exact(4).map(|c| c[0]).collect();
    let expected: Vec<u8> = first.iter().flat_map(|&f| channels(f)).collect();
    assert_eq!(part, expected);
    let mut result = first;
    result.push(cut.columns as u8);
    Some(result)
}

#[test]
fn testEveryTurnKeepsThePixels() {
    assert_eq!(shown(None, false, None), Some(vec![0, 1, 2, 3, 4, 5, 3]));
    assert_eq!(shown(None, true, None), Some(vec![2, 1, 0, 5, 4, 3, 3]));
    assert_eq!(shown(Some(Turn::Right), false, None), Some(vec![2, 5, 1, 4, 0, 3, 2]));
    assert_eq!(shown(Some(Turn::Right), true, None), Some(vec![5, 2, 4, 1, 3, 0, 2]));
    assert_eq!(shown(Some(Turn::Down), false, None), Some(vec![5, 4, 3, 2, 1, 0, 3]));
    assert_eq!(shown(Some(Turn::Down), true, None), Some(vec![3, 4, 5, 0, 1, 2, 3]));
    assert_eq!(shown(Some(Turn::Left), false, None), Some(vec![3, 0, 4, 1, 5, 2, 2]));
    assert_eq!(shown(Some(Turn::Left), true, None), Some(vec![0, 3, 1, 4, 2, 5, 2]));
}

#[test]
fn testTheCropIsAPartOfTheTurnedPicture() {
    assert_eq!(shown(None, false, Some(Rect::new(1.0, 0.0, 2.0, 2.0))), Some(vec![1, 2, 4, 5, 2]));
    assert_eq!(shown(Some(Turn::Right), false, Some(Rect::new(0.0, 1.0, 2.0, 2.0))), Some(vec![1, 4, 0, 3, 2]));
    assert_eq!(shown(Some(Turn::Left), true, Some(Rect::new(1.0, 2.0, 1.0, 1.0))), Some(vec![5, 1]));
    assert_eq!(shown(None, false, Some(Rect::new(1.2, 0.4, 0.6, 0.2))), Some(vec![1, 1]));
    assert_eq!(shown(None, false, Some(Rect::new(0.5, 0.0, 1.0, 1.0))), Some(vec![0, 1, 2]));
}

#[test]
fn testACropOutsideThePictureIsRefused() {
    let crops = [
        Rect::new(2.0, 0.0, 2.0, 2.0),
        Rect::new(0.0, 1.0, 1.0, 2.0),
        Rect::new(-1.0, 0.0, 2.0, 2.0),
        Rect::new(0.0, -0.1, 1.0, 1.0),
        Rect::new(0.0, 0.0, 0.0, 1.0),
        Rect::new(0.0, 0.0, 3.1, 1.0),
        Rect::ZERO,
        Rect::NULL,
        Rect::new(f64::NAN, 0.0, 1.0, 1.0),
        Rect::new(0.0, 0.0, f64::NAN, 1.0),
        Rect::new(0.0, 0.0, f64::INFINITY, 1.0),
        Rect::new(1e300, 0.0, 1.0, 1.0),
    ];
    for crop in crops {
        for turn in TURNS {
            assert!(PhotoCut::new(2, 2, turn, false, Some(crop)).is_none());
        }
    }
    assert!(PhotoCut::new(3, 2, Some(Turn::Right), false, Some(Rect::new(0.0, 0.0, 3.0, 2.0))).is_none());
    assert!(PhotoCut::new(3, 2, Some(Turn::Right), false, Some(Rect::new(0.0, 0.0, 2.0, 3.0))).is_some());
}

#[test]
fn testAPictureWithoutPixelsOrWithTheWrongSizeIsRefused() {
    for (width, height) in [(0, 1), (1, 0), (-1, -1), (i64::MAX, 1), (i64::MAX / 4, 2)] {
        assert!(PhotoCut::new(width, height, None, false, None).is_none());
    }
    let cut = PhotoCut::new(3, 2, None, false, None).unwrap();
    assert!(cut.pixels(&[]).is_none());
    assert!(cut.pixels(&picture(3, 1)).is_none());
    assert!(cut.pixels(&picture(3, 3)).is_none());
}

#[test]
fn testDrawingWithTheTransformShowsTheSamePixels() {
    let (width, height) = (5_usize, 3_usize);
    let source = picture(width, height);
    for turn in TURNS {
        for is_mirrored in [false, true] {
            let full = PhotoCut::size(Size::new(width as f64, height as f64), turn);
            let crops = [None, Some(Rect::new(1.0, 2.0, 2.0, 1.0)), Some(Rect::new(0.0, 1.0, full.width, 2.0))];
            for crop in crops {
                let cut = PhotoCut::new(width as i64, height as i64, turn, is_mirrored, crop).unwrap();
                let back = cut.transform().inverted().unwrap();
                assert_eq!(cut.full_size(), full);
                let frame = cut.frame();
                assert_eq!(Size::new(frame.width, frame.height), Size::new(cut.columns as f64, cut.rows as f64));
                let mut drawn = Vec::new();
                for row in 0..cut.rows {
                    for col in 0..cut.columns {
                        let (px, py) = back.transform_point(
                            frame.x + (col as f64) + 0.5,
                            (frame.y + frame.height) - (row as f64) - 0.5,
                        );
                        let sx = px - 0.5;
                        let sy = (height as f64) - 0.5 - py;
                        assert_eq!(sx.trunc(), sx);
                        assert_eq!(sy.trunc(), sy);
                        let ix = sx as usize;
                        let iy = sy as usize;
                        assert!(ix < width && iy < height);
                        let start = (iy * width + ix) * 4;
                        drawn.extend_from_slice(&source[start..start + 4]);
                    }
                }
                assert_eq!(Some(drawn), cut.pixels(&source));
            }
        }
    }
}

#[test]
fn testTheSelectionIsScaledToThePictureAndStaysInside() {
    let shown = Size::new(300.0, 200.0);
    let size = Size::new(600.0, 800.0);
    assert_eq!(
        PhotoCut::crop(Rect::new(30.0, 20.0, 150.0, 100.0), shown, size),
        Some(Rect::new(60.0, 80.0, 300.0, 400.0))
    );
    assert_eq!(
        PhotoCut::crop(Rect::new(-30.0, 150.0, 100.0, 100.0), shown, size),
        Some(Rect::new(0.0, 600.0, 140.0, 200.0))
    );
    for selection in
        [Rect::ZERO, Rect::NULL, Rect::INFINITE, Rect::new(300.0, 0.0, 10.0, 10.0), Rect::new(0.0, 0.0, f64::NAN, 1.0)]
    {
        assert!(PhotoCut::crop(selection, shown, size).is_none());
    }
    assert!(PhotoCut::crop(Rect::new(0.0, 0.0, 1.0, 1.0), Size::ZERO, size).is_none());
    assert!(PhotoCut::crop(Rect::new(0.0, 0.0, 1.0, 1.0), shown, Size::ZERO).is_none());
    assert!(PhotoCut::crop(Rect::new(0.0, 0.0, 1.0, 1.0), Size::new(1e-300, 1.0), Size::new(1e300, 1.0)).is_none());
}

#[test]
fn testTiledTransposeMatchesTransformOnMultiTileSizes() {
    for (width, height) in [(31_usize, 33_usize), (32, 32), (33, 31), (65, 67)] {
        let mut source = vec![0_u8; width * height * 4];
        for (i, b) in source.iter_mut().enumerate() {
            *b = ((i * 29 + 11) & 0xFF) as u8;
        }
        for turn in TURNS {
            for is_mirrored in [false, true] {
                let full = PhotoCut::size(Size::new(width as f64, height as f64), turn);
                let crop = Rect::new(3.0, 5.0, full.width - 7.0, full.height - 9.0);
                let cut = PhotoCut::new(width as i64, height as i64, turn, is_mirrored, Some(crop)).unwrap();
                let back = cut.transform().inverted().unwrap();
                let frame = cut.frame();
                let out = cut.pixels(&source).unwrap();
                for row in 0..cut.rows {
                    for col in 0..cut.columns {
                        let (px, py) = back.transform_point(
                            frame.x + (col as f64) + 0.5,
                            (frame.y + frame.height) - (row as f64) - 0.5,
                        );
                        let ix = (px - 0.5) as usize;
                        let iy = ((height as f64) - 0.5 - py) as usize;
                        let s = (iy * width + ix) * 4;
                        let d = ((row * cut.columns + col) * 4) as usize;
                        assert_eq!(&out[d..d + 4], &source[s..s + 4]);
                    }
                }
            }
        }
    }
}

#[test]
fn testEveryThreadCountCutsTheSamePixels() {
    let (width, height) = (2051, 1031);
    let source: Vec<u8> = (0..width * height * 4).map(|at| (at * 7 / 13) as u8).collect();
    for turn in TURNS {
        for is_mirrored in [false, true] {
            let crop = Some(Rect::new(3.0, 5.0, 1001.0, 997.0));
            let cut = PhotoCut::new(width as i64, height as i64, turn, is_mirrored, crop).unwrap();
            let one = cut.pixels_on(&source, 1).unwrap();
            for threads in [0, 2, 3, 8, 64, 2000] {
                assert_eq!(cut.pixels_on(&source, threads).unwrap(), one, "{turn:?} {is_mirrored} {threads}");
            }
        }
    }
}
