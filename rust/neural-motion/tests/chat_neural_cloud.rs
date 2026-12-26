#![allow(non_snake_case)]

use telegram_neural_motion::{ChatNeuralCloud, ChatNeuralFrame, Size};

const SIZE: Size = Size::new(200.0, 120.0);

fn frame(cloud: &mut ChatNeuralCloud, start: f64, end: f64) -> ChatNeuralFrame {
    let mut time = start;
    while time < end {
        cloud.step(time, SIZE);
        time += 1.0 / 60.0;
    }
    cloud.step(end, SIZE);
    cloud.frame(end, SIZE)
}

fn assert_finite(frame: &ChatNeuralFrame) {
    let fixed = [frame.core, frame.disk, frame.mark, frame.flare];
    let all = frame
        .particles
        .iter()
        .chain(&frame.segments)
        .chain(&frame.segment_info)
        .chain(&frame.rings)
        .chain(&frame.ring_info)
        .chain(&frame.glints)
        .chain(&frame.glint_info)
        .chain(&frame.sprites)
        .chain(fixed.iter());
    assert!(all.cloned().all(|v| (v[0] + v[1] + v[2] + v[3]).is_finite()));
    assert_eq!(frame.segments.len(), frame.segment_info.len());
    assert_eq!(frame.rings.len(), frame.ring_info.len());
    assert_eq!(frame.glints.len(), frame.glint_info.len());
}

#[test]
fn testTheSameSeedGivesTheSameFrames() {
    let mut first = ChatNeuralCloud::new(7);
    let mut second = ChatNeuralCloud::new(7);
    let mut other = ChatNeuralCloud::new(8);
    let a = frame(&mut first, 0.0, 3.0);
    let b = frame(&mut second, 0.0, 3.0);
    let c = frame(&mut other, 0.0, 3.0);
    assert_eq!(a.particles, b.particles);
    assert_eq!(a.segments, b.segments);
    assert_ne!(a.segments, c.segments);
    assert_finite(&a);
}

#[test]
fn testAnIdleCloudStaysInsideItsView() {
    let mut cloud = ChatNeuralCloud::new(1);
    let f = frame(&mut cloud, 0.0, 5.0);
    assert!(!f.particles.is_empty());
    assert!(f.particles.iter().all(|p| p[0] > 0.0 && p[0] < 200.0 && p[1] > 0.0 && p[1] < 120.0));
    assert_eq!(f.core[0], 100.0);
    assert_eq!(f.core[1], 60.0);
    assert!(!cloud.engaged());
}

#[test]
fn testTheAnchorMovesTheCloud() {
    let mut cloud = ChatNeuralCloud::new(1);
    cloud.anchor = Some([30.0, 40.0]);
    let f = frame(&mut cloud, 0.0, 1.0);
    assert_eq!(f.core[0], 30.0);
    assert_eq!(f.core[1], 40.0);
}

#[test]
fn testGrabNeedsAViewAndAPointOnTheCloud() {
    let mut cloud = ChatNeuralCloud::new(3);
    let _ = frame(&mut cloud, 0.0, 1.0);
    assert!(!cloud.grab([100.0, 60.0], 1.0, Size::ZERO));
    assert!(!cloud.engaged());
    assert!(cloud.drag([120.0, 60.0], SIZE).is_none());
    assert!(cloud.grab([100.0, 60.0], 1.0, SIZE));
    assert!(cloud.engaged());
    let short = cloud.drag([105.0, 60.0], SIZE).unwrap();
    let long = cloud.drag([120.0, 60.0], SIZE).unwrap();
    assert!(short < long);
}

#[test]
fn testPullingTooFarBurstsOnceAndTheCloudReturns() {
    let mut cloud = ChatNeuralCloud::new(3);
    let _ = frame(&mut cloud, 0.0, 1.0);
    assert!(cloud.grab([100.0, 60.0], 1.0, SIZE));
    let _ = cloud.drag([4000.0, 60.0], SIZE);
    assert_finite(&frame(&mut cloud, 1.0, 1.6));
    cloud.release(1.6);
    assert_finite(&frame(&mut cloud, 1.6, 2.2));
    assert_eq!(cloud.bursts(), 1);
    assert_finite(&frame(&mut cloud, 2.2, 14.0));
    assert_eq!(cloud.bursts(), 1);
    assert!(!cloud.engaged());
}

#[test]
fn testAMorphStartsOnceAndBlocksAGrab() {
    let mut cloud = ChatNeuralCloud::new(5);
    assert_eq!(frame(&mut cloud, 0.0, 1.0).disk, [0.0; 4]);
    cloud.begin_morph(1.0, 22.0);
    assert!(!cloud.grab([100.0, 60.0], 1.0, SIZE));
    cloud.begin_morph(1.5, 50.0);
    let end = frame(&mut cloud, 1.0, 1.0 + ChatNeuralCloud::MORPH_DURATION);
    assert_finite(&end);
    assert!(end.disk[3] > 0.99);
    assert!(end.disk[2] < 50.0);
}

#[test]
fn testAPauseDoesNotBreakTheSimulation() {
    let mut cloud = ChatNeuralCloud::new(9);
    let _ = frame(&mut cloud, 0.0, 1.0);
    cloud.step(5000.0, SIZE);
    assert_finite(&cloud.frame(5000.0, SIZE));
}
