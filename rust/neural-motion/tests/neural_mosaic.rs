#![allow(non_snake_case)]

use std::collections::HashSet;

use telegram_neural_motion::{ChatNeuralCloud, ChatNeuralFrame, NeuralMosaic, NeuralPixels, Size};

const SIZE: Size = Size::new(40.0, 40.0);
const CENTER: [f32; 2] = [20.0, 20.0];

fn pixels(color: [u8; 4], side: usize) -> NeuralPixels {
    let mut bytes = Vec::with_capacity(side * side * 4);
    for _ in 0..side * side {
        bytes.extend_from_slice(&color);
    }
    NeuralPixels::new(bytes, side, side).unwrap()
}

fn render(mosaic: &mut NeuralMosaic, frame: &ChatNeuralFrame, settling: f32, scale: f64) -> Option<NeuralPixels> {
    let homes = NeuralMosaic::homes(SIZE, 16.0, 4.0);
    mosaic.render(frame, &homes, 2.0, settling, CENTER, 16.0, 4.0, SIZE, scale)
}

fn pixel(image: &NeuralPixels, x: usize, y: usize) -> [u8; 4] {
    let p = (y * image.width + x) * 4;
    [image.bytes[p], image.bytes[p + 1], image.bytes[p + 2], image.bytes[p + 3]]
}

#[test]
fn testPixelsNeedMatchingBytes() {
    assert!(NeuralPixels::new(vec![0, 0, 0], 1, 1).is_none());
    assert!(NeuralPixels::new(vec![], 0, 4).is_none());
    assert!(NeuralPixels::new(vec![1, 2, 3, 4], 1, 1).is_some());
}

#[test]
fn testHomesFillTheDiscInARowPattern() {
    let homes = NeuralMosaic::homes(SIZE, 16.0, 4.0);
    assert!(!homes.is_empty());
    let unique: HashSet<(u32, u32)> = homes.iter().map(|p| (p[0].to_bits(), p[1].to_bits())).collect();
    assert_eq!(unique.len(), homes.len());
    assert!(homes.iter().all(|p| (p[0] - 20.0) * (p[0] - 20.0) + (p[1] - 20.0) * (p[1] - 20.0) < 14.4 * 14.4));
    assert!(homes.contains(&[22.0, 22.0]));
    assert!(homes.contains(&[20.0, 26.0]));
    assert!(NeuralMosaic::homes(SIZE, 16.0, 0.0).is_empty());
}

#[test]
fn testNothingIsDrawnWithoutASourceOrHomes() {
    let mut mosaic = NeuralMosaic::new();
    let empty = ChatNeuralFrame::new();
    assert!(render(&mut mosaic, &empty, 0.0, 2.0).is_none());
    mosaic.set_source(Some(pixels([255, 0, 0, 255], 8)));
    assert!(render(&mut mosaic, &empty, 0.0, 2.0).is_some());
    assert!(mosaic.render(&empty, &[], 0.0, 0.0, CENTER, 16.0, 4.0, SIZE, 1.0).is_none());
}

#[test]
fn testTilesTakeTheColorOfTheImageAsBGRA() {
    let mut mosaic = NeuralMosaic::new();
    mosaic.set_source(Some(pixels([255, 0, 0, 255], 8)));
    let image = render(&mut mosaic, &ChatNeuralFrame::new(), 0.0, 2.0).unwrap();
    assert_eq!([image.width, image.height], [80, 80]);
    let tile = pixel(&image, 44, 44);
    assert_eq!(tile[0], 0);
    assert_eq!(tile[1], 0);
    assert_eq!(tile[2], 153);
    assert_eq!(tile[3], 255);
    assert_eq!(pixel(&image, 0, 0), [0, 0, 0, 0]);
}

#[test]
fn testANewSourceReplacesTheTiles() {
    let mut mosaic = NeuralMosaic::new();
    let empty = ChatNeuralFrame::new();
    mosaic.set_source(Some(pixels([255, 0, 0, 255], 8)));
    let _ = render(&mut mosaic, &empty, 0.0, 2.0);
    mosaic.set_source(Some(pixels([0, 0, 255, 255], 8)));
    let tile = pixel(&render(&mut mosaic, &empty, 0.0, 2.0).unwrap(), 44, 44);
    assert_eq!(tile[2], 0);
    assert!(tile[0] > 0);
}

#[test]
fn testColorsStayPremultipliedWhileTilesFly() {
    let mut mosaic = NeuralMosaic::new();
    mosaic.set_source(Some(pixels([250, 200, 90, 255], 8)));
    let mut cloud = ChatNeuralCloud::new(4);
    for index in 0..=120 {
        cloud.step(index as f64 / 60.0, Size::ZERO);
    }
    let still = render(&mut mosaic, &ChatNeuralFrame::new(), 0.0, 2.0).unwrap();
    let flying = render(&mut mosaic, &cloud.frame(2.0, SIZE), 1.0, 2.0).unwrap();
    assert_ne!(still.bytes, flying.bytes);
    for image in [&still, &flying] {
        assert!(image.bytes.chunks_exact(4).all(|p| p[0].max(p[1]).max(p[2]) <= p[3]));
    }
    assert_eq!(render(&mut mosaic, &ChatNeuralFrame::new(), 0.0, 2.0).unwrap().bytes, still.bytes);
}

#[test]
fn testDimensionSwapAndOffscreenPiecesDoNotLeakOrTrap() {
    let mut source_bytes = vec![0u8; 16 * 16 * 4];
    for i in 0..16 * 16 {
        source_bytes[i * 4] = ((i * 19 + 40) & 255) as u8;
        source_bytes[i * 4 + 1] = ((i * 37 + 90) & 255) as u8;
        source_bytes[i * 4 + 2] = ((i * 71 + 130) & 255) as u8;
        source_bytes[i * 4 + 3] = 255;
    }
    let source = NeuralPixels::new(source_bytes, 16, 16).unwrap();
    let mut reused = NeuralMosaic::new();
    reused.set_source(Some(source.clone()));
    let mut cloud = ChatNeuralCloud::new(11);
    for step in 0..=60 {
        cloud.step(step as f64 / 60.0, Size::new(120.0, 120.0));
    }
    let wide_frame = cloud.frame(1.0, Size::new(120.0, 120.0));
    let sizes = [Size::new(30.0, 60.0), Size::new(60.0, 30.0), Size::new(37.0, 41.0), Size::new(30.0, 60.0)];
    let empty = ChatNeuralFrame::new();
    for (index, box_size) in sizes.iter().copied().enumerate() {
        let homes = NeuralMosaic::homes(box_size, 14.0, 3.5);
        let mid = [box_size.width as f32 * 0.5, box_size.height as f32 * 0.5];
        let active = index % 2 == 0;
        let frame = if active { &wide_frame } else { &empty };
        let settling = if active { 1.0 } else { 0.0 };
        let actual = reused.render(frame, &homes, 1.5, settling, mid, 14.0, 3.5, box_size, 2.0).unwrap();
        let mut fresh = NeuralMosaic::new();
        fresh.set_source(Some(source.clone()));
        let expected = fresh.render(frame, &homes, 1.5, settling, mid, 14.0, 3.5, box_size, 2.0).unwrap();
        assert_eq!(actual.bytes, expected.bytes, "step {index}");
    }
}
