#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use std::f64::consts::PI;
use telegram_assistant_motion::{
    AIDuckBubblePhysics, AIFloatingPhysics, MAX_DEFORMATION, MAX_SUBSTEPS, NODE_COUNT, Point, Rect, SUBSTEP, Size, Vector,
};

const BUBBLE_BOUNDS: Rect = Rect::new(0.0, 0.0, 1512.0, 945.0);
const BUBBLE_MIDDLE: Point = Point::new(700.0, 400.0);
const FLOAT_SCREEN: Rect = Rect::new(-1440.0, 0.0, 1440.0, 900.0);
const FLOAT_SIZE: Size = Size::new(56.0, 56.0);

fn advance(physics: &mut AIDuckBubblePhysics, seconds: f64, fps: f64) {
    let steps = (seconds * fps) as usize;
    for _ in 0..steps {
        physics.advance(1.0 / fps);
    }
}

fn settled(members: &[i64], seconds: f64) -> AIDuckBubblePhysics {
    let mut physics = AIDuckBubblePhysics::new(BUBBLE_MIDDLE, 26.0, members, BUBBLE_BOUNDS, false);
    advance(&mut physics, seconds, 120.0);
    physics
}

#[test]
fn testIdleOrbitIsCalm() {
    assert!(settled(&[1, 2, 3], 2.0).is_calm());
}

#[test]
fn testBusyCoreIsNotCalmUntilItFades() {
    let mut physics = settled(&[1, 2, 3], 2.0);
    physics.busy = true;
    assert!(!physics.is_calm());
    advance(&mut physics, 2.0, 120.0);
    assert!(!physics.is_calm());
    physics.busy = false;
    advance(&mut physics, 0.5, 120.0);
    assert!(!physics.is_calm());
    advance(&mut physics, 3.0, 120.0);
    assert!(physics.is_calm());
}

#[test]
fn testJoiningAndLeavingMembersAreNotCalm() {
    let mut physics = settled(&[1, 2, 3], 2.0);
    physics.set_members(&[1, 2, 3, 4]);
    let joining = physics.avatars.iter().find(|a| a.id == 4).expect("joining member");
    assert!((joining.velocity.length_sqrt() - 30.0).abs() <= 1e-9);
    assert!(!physics.is_calm());
    advance(&mut physics, 3.0, 120.0);
    assert!(physics.is_calm());
    physics.set_members(&[1, 2]);
    assert!(!physics.is_calm());
    advance(&mut physics, 3.0, 120.0);
    assert!(physics.is_calm());
}

#[test]
fn testMovingDuckIsNotCalm() {
    let mut physics = settled(&[1, 2, 3], 2.0);
    for step in 1..=30 {
        physics.duck_center = Point::new(BUBBLE_MIDDLE.x - (step as f64) * 3.0, BUBBLE_MIDDLE.y);
        physics.advance(1.0 / 120.0);
        assert!(!physics.is_calm());
    }
    physics.advance(1.0 / 120.0);
    assert!(!physics.is_calm());
    advance(&mut physics, 3.0, 120.0);
    assert!(physics.is_calm());
}

#[test]
fn testReducedRateShowsTheSameSimulation() {
    let mut full = settled(&[1, 2, 3], 2.0);
    let mut slow = full.clone();
    let mut compared = 0usize;
    for frame in 1..=1200 {
        full.advance(1.0 / 120.0);
        if frame % 3 == 0 {
            slow.advance(3.0 / 120.0);
            if (full.time - slow.time).abs() >= 1e-9 {
                continue;
            }
            compared += 1;
            for (a, b) in full.nodes.iter().zip(slow.nodes.iter()) {
                assert!((a.x - b.x).abs() <= 1e-6);
                assert!((a.y - b.y).abs() <= 1e-6);
            }
            let (full_positions, slow_positions) = (full.avatar_screen_positions(), slow.avatar_screen_positions());
            assert_eq!(full_positions.len(), 3);
            assert_eq!(full_positions.len(), slow_positions.len());
            for (a, b) in full_positions.iter().zip(slow_positions.iter()) {
                assert!((a.x - b.x).abs() <= 1e-6);
                assert!((a.y - b.y).abs() <= 1e-6);
            }
        }
    }
    assert!(compared > 300);
}

#[test]
fn testReleaseCarriesMomentumFromTheLastTimedDrag() {
    let mut physics = AIFloatingPhysics::new(Point::new(-700.0, 400.0));
    physics.begin_drag();
    physics.drag(Point::new(-680.0, 390.0), 0.1);
    physics.drag(Point::new(-678.0, 389.0), 0.0);
    physics.release(FLOAT_SCREEN, FLOAT_SIZE, 16.0);
    let target = physics.target.expect("target");
    assert!((target.x - (-663.7)).abs() <= 1e-9);
    assert!((target.y - 381.85).abs() <= 1e-9);
    physics.begin_drag();
    assert_eq!(physics.target, None);
    for _ in 0..6 {
        physics.step(1.0 / 120.0);
    }
    physics.release(FLOAT_SCREEN, FLOAT_SIZE, 16.0);
    assert_eq!(physics.target, Some(physics.position));
}

#[test]
fn testReleaseStopsInsideTheSecondaryScreenAtBothFrameRates() {
    for fps in [60, 120] {
        let mut physics = AIFloatingPhysics::new(Point::new(-700.0, 400.0));
        physics.begin_drag();
        physics.drag(Point::new(-50.0, 890.0), 1.0 / (fps as f64));
        physics.release(FLOAT_SCREEN, FLOAT_SIZE, 16.0);
        assert_eq!(physics.target, Some(Point::new(-44.0, 856.0)));
        for _ in 0..(5 * fps) {
            physics.step(1.0 / (fps as f64));
        }
        assert_eq!(Some(physics.position), physics.target);
        assert!(physics.is_at_rest());
    }
}

#[test]
fn testVerticalJoltStretchesThenReturnsToRestWithoutMoving() {
    let origin = Point::new(FLOAT_SCREEN.x, FLOAT_SCREEN.y);
    let mut physics = AIFloatingPhysics::new(origin);
    physics.jolt(Vector::new(0.0, 7.0));
    assert!(physics.step(1.0 / 120.0));
    let shape = physics.deformation();
    assert!((shape.angle - PI / 2.0).abs() <= 1e-9);
    assert!(shape.along > 1.0);
    assert!((shape.across - 1.0 / shape.along.sqrt()).abs() <= 1e-9);
    for _ in 0..600 {
        physics.step(1.0 / 120.0);
    }
    assert_eq!(physics, AIFloatingPhysics::new(origin));
}

#[test]
fn testLimitsAndDamagedInputsNeverPanic() {
    assert_eq!(NODE_COUNT, 40);
    assert_eq!(MAX_SUBSTEPS, 96);
    assert!((MAX_DEFORMATION - 0.42).abs() <= 1e-12);

    let mut p = AIDuckBubblePhysics::new(BUBBLE_MIDDLE, 26.0, &[1, 2, 3, 4], BUBBLE_BOUNDS, true);
    p.advance(-1.0);
    assert_eq!(p.time, 0.0);
    p.advance(f64::NAN);
    assert_eq!(p.time, 0.0);
    p.advance(f64::NEG_INFINITY);
    assert_eq!(p.time, 0.0);
    p.advance(100.0);
    assert!((p.time - 24.0 * SUBSTEP).abs() <= 1e-12);
    p.advance(f64::INFINITY);
    assert!((p.time - 48.0 * SUBSTEP).abs() <= 1e-12);

    p.duck_center = Point::new(1e30, -1e30);
    p.advance(0.05);
    p.duck_center = Point::new(f64::NAN, f64::INFINITY);
    p.advance(0.05);
    let _ = p.contains(Point::new(f64::NAN, f64::NEG_INFINITY));
    let _ = p.is_calm();

    let mut teleport = AIDuckBubblePhysics::new(Point::new(200.0, 200.0), 26.0, &[1], BUBBLE_BOUNDS, false);
    teleport.advance(0.01);
    let before_x = teleport.position.0;
    teleport.duck_center = Point::new(1200.0, 200.0);
    teleport.advance(0.01);
    assert!(teleport.position.0 - before_x > 800.0);

    let tiny = Rect::new(10.0, 20.0, 4.0, 6.0);
    let clamped = AIFloatingPhysics::clamp(Point::new(500.0, -500.0), tiny, FLOAT_SIZE, 16.0);
    assert_eq!(clamped, Point::new(12.0, 23.0));

    let mut f = AIFloatingPhysics::new(Point::new(0.0, 0.0));
    f.begin_drag();
    f.drag(Point::new(f64::NAN, f64::INFINITY), f64::NAN);
    f.release(FLOAT_SCREEN, FLOAT_SIZE, f64::INFINITY);
    let _ = f.step(f64::NAN);
    let _ = f.step(f64::INFINITY);
    let _ = f.step(-1.0);
    let _ = f.deformation();
}
