#![allow(non_snake_case)]

use telegram_neural_motion::{ChatNeuralMask, Rect};

fn values(coverage: &[u8], width: usize, height: usize, target: Rect, canvas: (usize, usize)) -> Option<Vec<i32>> {
    ChatNeuralMask::from_coverage(coverage, width, height, target, canvas.0, canvas.1).map(|mask| {
        let mut out = Vec::with_capacity(canvas.0 * canvas.1);
        for y in 0..canvas.1 {
            for x in 0..canvas.0 {
                out.push((mask.sample(x as f32 + 0.5, y as f32 + 0.5) * 255.0).round() as i32);
            }
        }
        out
    })
}

#[test]
fn testKeepsPixelsAtTheirPlace() {
    assert_eq!(values(&[10, 20, 30, 40], 2, 2, Rect::new(1.0, 0.0, 2.0, 2.0), (3, 2)), Some(vec![0, 10, 20, 0, 30, 40]));
}

#[test]
fn testAveragesWhenShrinkingAndSplitsBetweenPixels() {
    assert_eq!(values(&[0, 100, 200, 100], 2, 2, Rect::new(0.0, 0.0, 1.0, 1.0), (1, 1)), Some(vec![100]));
    assert_eq!(values(&[200], 1, 1, Rect::new(0.5, 0.0, 1.0, 1.0), (2, 1)), Some(vec![100, 100]));
}

#[test]
fn testCutsTheTargetAtTheCanvas() {
    assert_eq!(values(&[10, 20, 30, 40], 2, 2, Rect::new(-1.0, -1.0, 2.0, 2.0), (1, 1)), Some(vec![40]));
    assert_eq!(values(&[255], 1, 1, Rect::new(40.0, 40.0, 1.0, 1.0), (2, 1)), Some(vec![0, 0]));
    assert_eq!(values(&[255], 1, 1, Rect::new(0.0, 0.0, 0.0, 1.0), (2, 1)), None);
    assert_eq!(values(&[255], 2, 1, Rect::new(0.0, 0.0, 1.0, 1.0), (2, 1)), None);
}
