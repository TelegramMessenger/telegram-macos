use telegram_neural_motion::{ChatNeuralCloud, ChatNeuralFrame, NeuralPixels, NeuralRaster, Size};

#[test]
fn pixels_need_matching_bytes_and_never_overflow() {
    assert!(NeuralPixels::new(vec![], usize::MAX, usize::MAX).is_none());
    assert!(NeuralPixels::new(vec![], usize::MAX / 2, 4).is_none());
    assert!(NeuralPixels::new(vec![0, 0, 0], 1, 1).is_none());
    assert!(NeuralPixels::new(vec![], 0, 4).is_none());
    assert!(NeuralPixels::new(vec![1, 2, 3, 4], 1, 1).is_some());
}

#[test]
fn extreme_frame_and_cloud_inputs_never_panic() {
    let mut cloud = ChatNeuralCloud::new(7);
    cloud.excite(0.0);
    cloud.step(0.0, Size::new(100.0, 100.0));
    cloud.step(0.3, Size::new(100.0, 100.0));
    for t in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1e20, 1e25] {
        let _ = cloud.frame(t, Size::new(100.0, 100.0));
    }
    cloud.side = Some(f32::NAN);
    cloud.reach = Some(0.0);
    cloud.anchor = Some([f32::INFINITY, f32::NEG_INFINITY]);
    cloud.step(f64::NAN, Size::new(f64::NAN, f64::INFINITY));
    cloud.step(f64::INFINITY, Size::new(-10.0, 0.0));
    let _ = cloud.grab([f32::NAN, f32::INFINITY], f64::NAN, Size::new(100.0, 100.0));
    let _ = cloud.drag([f32::INFINITY, f32::NEG_INFINITY], Size::ZERO);
    cloud.begin_morph(f64::NAN, 0.0);
    let _ = cloud.frame(f64::NAN, Size::ZERO);

    let mut wild = ChatNeuralFrame::new();
    wild.core = [f32::NAN, f32::INFINITY, f32::MAX, f32::INFINITY];
    wild.particles = vec![[f32::INFINITY, f32::NEG_INFINITY, f32::MAX, f32::NAN], [1e30, -1e30, 1e20, 1e20]];
    wild.segments = vec![[f32::NAN, 0.0, f32::INFINITY, -1e30]];
    wild.segment_info = vec![[1e30, 1e20, 0.0, f32::NAN]];
    wild.rings = vec![[f32::INFINITY, f32::NAN, 1e30, 1e30]];
    wild.ring_info = vec![[f32::NAN, f32::INFINITY, -1.0, 0.0]];
    wild.glints = vec![[1e30, -1e30, f32::INFINITY, f32::NAN]];
    wild.glint_info = vec![[f32::NAN, f32::INFINITY, 0.0, 0.0]];
    wild.sprites = vec![[f32::NAN, f32::INFINITY, 1e30, 1e30], [f32::INFINITY, 0.0, 1e30, 2.0]];
    wild.bound = f32::INFINITY;

    let mut raster = NeuralRaster::new();
    let _ = raster.render(&wild, [f32::NAN, f32::INFINITY, -1e30, 1e30], [1.0; 4], Size::new(16.0, 16.0), 2.0);
    wild.disk = [f32::NAN, f32::INFINITY, 1e30, 1.0];
    wild.flare = [f32::INFINITY, f32::NAN, -f32::INFINITY, f32::INFINITY];
    wild.mark = [f32::NAN, 0.0, 0.0, 0.0];
    for (sz, sc) in [
        (Size::new(16.0, 16.0), 2.0),
        (Size::new(f64::INFINITY, 10.0), 1.0),
        (Size::new(10.0, 10.0), 0.0),
        (Size::new(10.0, 10.0), f64::NAN),
        (Size::new(10.0, 10.0), f64::INFINITY),
        (Size::new(10.0, 10.0), -2.0),
    ] {
        let _ = raster.render(&wild, [1.0; 4], [1.0; 4], sz, sc);
    }
}

#[test]
fn a_disk_far_from_the_light_never_panics() {
    let mut raster = NeuralRaster::new();
    let mut frame = ChatNeuralFrame::new();
    frame.disk = [50.0, 50.0, 20.0, 1.0];
    for core_x in [-400.0, 50.0, 400.0, 1e6] {
        frame.core = [core_x, 50.0, 10.0, 1.0];
        let picture = raster.render(&frame, [1.0; 4], [1.0; 4], Size::new(100.0, 100.0), 1.0);
        assert!(picture.pixels.is_some(), "{core_x}");
    }
}
