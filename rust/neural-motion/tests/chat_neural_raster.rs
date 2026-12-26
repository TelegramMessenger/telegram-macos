#![allow(non_snake_case)]

use telegram_neural_motion::{ChatNeuralCloud, ChatNeuralFrame, ChatNeuralMask, NeuralMosaic, NeuralRaster, Rect, Size};

const WHITE: [f32; 4] = [1.0, 1.0, 1.0, 1.0];
const COLOR: [f32; 4] = [0.2, 0.4, 0.8, 0.5];

fn assert_rect(actual: Rect, expected: Rect) {
    assert_eq!(actual.x, expected.x);
    assert_eq!(actual.y, expected.y);
    assert_eq!(actual.width, expected.width);
    assert_eq!(actual.height, expected.height);
}

fn alpha(frame: &ChatNeuralFrame, width: usize, height: usize, scale: usize) -> Vec<Vec<u8>> {
    let mut raster = NeuralRaster::new();
    let output = raster.render(frame, WHITE, WHITE, Size::new(width as f64, height as f64), scale as f64, None);
    let pixels = output.pixels.unwrap();
    (0..pixels.height).map(|y| (0..pixels.width).map(|x| pixels.bytes[(y * pixels.width + x) * 4 + 3]).collect()).collect()
}

fn decode_base64(input: &str) -> Vec<u8> {
    let table = |c: u8| -> Option<u32> {
        match c {
            b'A'..=b'Z' => Some(u32::from(c - b'A')),
            b'a'..=b'z' => Some(u32::from(c - b'a' + 26)),
            b'0'..=b'9' => Some(u32::from(c - b'0' + 52)),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    };
    let mut out = Vec::new();
    let mut buf = 0u32;
    let mut bits = 0u32;
    for b in input.bytes() {
        if b == b'=' {
            break;
        }
        if let Some(val) = table(b) {
            buf = (buf << 6) | val;
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                out.push(((buf >> bits) & 0xFF) as u8);
            }
        }
    }
    out
}

#[test]
fn testMaskSamplesPixelCentersAndTransparentEdges() {
    let mask = ChatNeuralMask::new(2, 2, vec![0, 255, 255, 0]).unwrap();
    assert_eq!(mask.sample(0.5, 0.5), 0.0);
    assert_eq!(mask.sample(1.5, 0.5), 1.0);
    assert_eq!(mask.sample(1.0, 1.0), 0.5);
    assert_eq!(mask.sample(2.0, 0.5), 0.5);
    assert_eq!(mask.sample(3.0, 0.5), 0.0);
    assert!(ChatNeuralMask::new(2, 2, vec![0]).is_none());
    assert!(ChatNeuralMask::new(0, 2, vec![]).is_none());
}

#[test]
fn testEmptyFrameAndPremultipliedCorePixel() {
    let mut raster = NeuralRaster::new();
    let size = Size::new(1.0, 1.0);
    let empty = raster.render(&ChatNeuralFrame::new(), COLOR, WHITE, size, 1.0, None);
    assert_eq!(empty.pixels.unwrap().bytes, vec![0, 0, 0, 0]);
    assert_rect(empty.rect, Rect::new(0.0, 0.0, 1.0, 1.0));
    let large_empty = raster.render(&ChatNeuralFrame::new(), COLOR, WHITE, Size::new(200.0, 200.0), 1.0, None);
    assert!(large_empty.pixels.is_none());
    assert_rect(large_empty.rect, Rect::ZERO);
    let mut frame = ChatNeuralFrame::new();
    frame.core = [0.5, 0.5, 1.0, 1.0];
    let output = raster.render(&frame, COLOR, WHITE, size, 1.0, None);
    let pixels = output.pixels.unwrap();
    assert_rect(output.rect, Rect::new(0.0, 0.0, 1.0, 1.0));
    assert_eq!(pixels.bytes, vec![66, 33, 17, 83]);
    assert!(!output.uses_srgb);
}

#[test]
fn testFlareSelectsSRGBOnlyForBrightTint() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [12.0, 12.0, 4.0, 0.8];
    frame.disk = [12.0, 12.0, 6.0, 0.7];
    frame.flare = [0.2, 0.4, 0.3, 1.4];
    let size = Size::new(24.0, 24.0);
    let mut raster = NeuralRaster::new();
    let bright = raster.render(&frame, COLOR, WHITE, size, 2.0, None);
    let dark = raster.render(&frame, COLOR, COLOR, size, 2.0, None);
    assert!(bright.uses_srgb);
    assert!(!dark.uses_srgb);
    assert_ne!(bright.pixels.unwrap().bytes, dark.pixels.unwrap().bytes);
    assert_rect(bright.rect, dark.rect);
}

#[test]
fn testMaskCutsOutTheMorphAtTheCenter() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [2.5, 2.5, 1.0, 0.0];
    frame.disk = [2.5, 2.5, 2.0, 1.0];
    frame.mark = [1.0, 0.0, 1.0, 0.0];
    let size = Size::new(5.0, 5.0);
    let mask = ChatNeuralMask::new(5, 5, vec![255; 25]).unwrap();
    let mut raster = NeuralRaster::new();
    let solid = raster.render(&frame, WHITE, WHITE, size, 1.0, None).pixels.unwrap();
    let cutout = raster.render(&frame, WHITE, WHITE, size, 1.0, Some(&mask)).pixels.unwrap();
    assert_eq!(solid.bytes[(2 * 5 + 2) * 4 + 3], 255);
    assert_eq!(cutout.bytes[(2 * 5 + 2) * 4 + 3], 0);
}

#[test]
fn testBufferReuseDoesNotLeakPreviousFrame() {
    let mut raster = NeuralRaster::new();
    let size = Size::new(240.0, 160.0);
    let mut cloud = ChatNeuralCloud::new(71);
    cloud.step(0.0, size);
    cloud.step(1.0, size);
    let mut frame = cloud.frame(1.0, size);
    frame.flare = [0.2, 0.4, 0.3, 1.4];
    let large = raster.render(&frame, COLOR, WHITE, size, 2.0, None);
    assert!(large.pixels.is_some());
    let mut small = ChatNeuralFrame::new();
    small.core = [12.0, 12.0, 3.0, 0.8];
    let little = Size::new(24.0, 24.0);
    let actual = raster.render(&small, COLOR, WHITE, little, 1.0, None);
    let expected = NeuralRaster::new().render(&small, COLOR, WHITE, little, 1.0, None);
    assert_rect(actual.rect, expected.rect);
    assert_eq!(actual.pixels.unwrap().bytes, expected.pixels.unwrap().bytes);
    let repeated = raster.render(&frame, COLOR, WHITE, size, 2.0, None);
    assert_eq!(repeated.pixels.unwrap().bytes, large.pixels.unwrap().bytes);
}

#[test]
fn testARingHasTheSameLightInRowsOfEveryLength() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [30.0, 30.0, 0.0, 0.0];
    frame.rings = vec![[30.0, 30.0, 10.0, 0.8]];
    frame.ring_info = vec![[0.37, 0.0, 0.0, 0.0]];
    let whole = alpha(&frame, 96, 60, 1);
    assert!(whole[30][20..44].iter().copied().max().unwrap_or(0) > 40);
    for width in 33..=40 {
        for height in 33..=36 {
            let cut = alpha(&frame, width, height, 1);
            for y in 0..height {
                assert_eq!(cut[y], whole[y][..width], "{width} {height} {y}");
            }
        }
    }
}

#[test]
fn testARingFollowsItsFormulaAlsoInItsCenter() {
    let seed = 0.37_f32;
    let radius = 5.0_f32;
    let strength = 0.8_f32;
    let mut frame = ChatNeuralFrame::new();
    frame.core = [12.5, 12.5, 0.0, 0.0];
    frame.rings = vec![[12.5, 12.5, radius, strength]];
    frame.ring_info = vec![[seed, 0.0, 0.0, 0.0]];
    let seen = alpha(&frame, 25, 25, 1);
    for y in 5..20 {
        for x in 5..20 {
            let dx = x as f32 - 12.0;
            let dy = y as f32 - 12.0;
            let length = (dx * dx + dy * dy).sqrt();
            let angle = dy.atan2(dx);
            let width = 0.7_f32;
            let wobble = 0.08 * (angle * 5.0 + seed * 6.3).sin() + 0.05 * (angle * 9.0 - seed * 11.0 + radius * 0.4).sin();
            let distance = length - radius * (1.0 + wobble);
            let arcs =
                NeuralMosaic::smoothstep(-0.3, 0.9, (angle * 3.0 + seed * 13.0).sin() * 0.6 + (angle * 7.0 - seed * 5.0).sin() * 0.4);
            let wide = (-distance * distance / (width * width * 14.0)).exp();
            let light = strength * (0.25 + 0.75 * arcs) * (wide.powf(14.0) * 0.7 + 0.35 * wide);
            let expected = (1.0 - (-light * 1.05).exp()) * 255.0;
            assert!((f32::from(seen[y][x]) - expected).abs() <= 0.6, "{x} {y}");
        }
    }
}

#[test]
fn testAGlintFollowsItsFormula() {
    let radius = 3.0_f32;
    let strength = 0.5_f32;
    let turn = 0.3_f32;
    let mut frame = ChatNeuralFrame::new();
    frame.core = [20.5, 20.5, 0.0, 0.0];
    frame.glints = vec![[20.5, 20.5, radius, strength]];
    frame.glint_info = vec![[turn, 0.4, 0.0, 0.0]];
    let seen = alpha(&frame, 41, 41, 1);
    for y in 6..35 {
        for x in 6..35 {
            let dx = x as f32 - 20.0;
            let dy = y as f32 - 20.0;
            let square = dx * dx + dy * dy;
            let rays = (0.5 + 0.5 * ((dy.atan2(dx) + turn) * 6.0).cos()).powf(5.0);
            let outline = radius * (0.4 + rays * 0.9);
            let star = 1.0 - NeuralMosaic::smoothstep(outline - 0.5, outline + 0.5, square.sqrt());
            let light = strength
                * (star * 1.5 + (-square / (radius * radius * 0.32)).exp() * 1.8 + (-square / (radius * radius * 7.0)).exp() * 0.45);
            let expected = (1.0 - (-light * 1.05).exp()) * 255.0;
            assert!((f32::from(seen[y][x]) - expected).abs() <= 0.6, "{x} {y}");
        }
    }
}

#[test]
fn testAMarkOutsideTheDiskChangesNothing() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [12.0, 12.0, 4.0, 0.3];
    frame.disk = [12.0, 12.0, 5.0, 1.0];
    frame.mark = [1.0, 0.0, 1.0, 0.0];
    frame.flare = [0.1, 0.0, 0.5, 2.0];
    let size = Size::new(24.0, 24.0);
    let mask = ChatNeuralMask::new(24, 24, vec![255; 576]).unwrap();
    let mut raster = NeuralRaster::new();
    let plain = raster.render(&frame, WHITE, COLOR, size, 1.0, None).pixels.unwrap().bytes;
    let marked = raster.render(&frame, WHITE, COLOR, size, 1.0, Some(&mask)).pixels.unwrap().bytes;
    for y in 0..24 {
        for x in 0..24 {
            let dx = x as f32 - 11.5;
            let dy = y as f32 - 11.5;
            let distance = (dx * dx + dy * dy).sqrt();
            let place = (y * 24 + x) * 4 + 3;
            if distance > 5.6 {
                assert_eq!(plain[place], marked[place], "{x} {y}");
            }
            if distance < 4.4 {
                assert!(marked[place] < plain[place], "{x} {y}");
            }
        }
    }
}

fn check_fixed_picture(morphing: bool, expected: &str) {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [6.0, 5.0, 3.0, 0.2];
    frame.particles = vec![[2.3, 2.1, 0.6, 0.9], [9.6, 0.4, 0.9, 0.5], [12.4, 8.8, 0.4, 1.2]];
    frame.segments = vec![[1.0, 8.0, 6.0, 6.0], [8.0, 1.0, 13.0, 4.0]];
    frame.segment_info = vec![[0.7, 0.2, 0.8, 0.3], [0.5, 0.3, 0.7, 0.0]];
    frame.rings = vec![[7.5, 5.5, 2.5, 0.6]];
    frame.ring_info = vec![[0.37, 0.0, 0.0, 0.0]];
    frame.glints = vec![[4.4, 3.7, 0.8, 0.6]];
    frame.glint_info = vec![[0.3, 1.1, 0.0, 0.0]];
    if morphing {
        frame.disk = [6.0, 5.0, 3.0, 0.8];
        frame.mark = [0.5, 0.0, 1.0, 0.0];
        frame.flare = [0.3, 0.4, 0.5, 1.3];
    }
    let mask = ChatNeuralMask::new(14, 10, (0..140).map(|i| ((i % 3) * 127) as u8).collect()).unwrap();
    let bright = [1.0, 0.9, 0.8, 0.9];
    let output = NeuralRaster::new().render(&frame, COLOR, bright, Size::new(14.0, 10.0), 1.0, Some(&mask));
    let seen = output.pixels.unwrap().bytes;
    let known = decode_base64(expected);
    assert_eq!(seen.len(), known.len());
    for (index, (&a, &b)) in seen.iter().zip(known.iter()).enumerate() {
        assert!((i32::from(a) - i32::from(b)).abs() <= 1, "byte {index}: {a}, not {b}");
    }
}

#[test]
fn testAFixedThinkingPictureKeepsItsBytes() {
    check_fixed_picture(
        false,
        concat!(
            "AAAAAAAAAAAAAAAAAQAAAQIBAAICAQEDAgEBAwcDAggFAgEGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAQCCi0WCzgPCAQTDwgEEw4HBBIMBgMPGg0GIEMhEVM4HA5G",
            "CAQCCQAAAAAAAAAAAAAAAAEBAAIcDgcjQSAQURoNByEcDgckGw4HIhYLBhwbDgciKBQKMisWCzZDIhFUGg0HIQEAAAEAAAAAAgEBAwkEAgsUCgUZIBAIKFgsFm8rFQs2",
            "JBIJLRgMBh4xGQw+FgsGHBEIBBUyGQw+JxMKMAAAAAADAQEDCQUCDBYLBhwkEgktMhkNPyoVCzUeDwgmFQsFGxMKBRghEQgqEQgEFQcDAggSCQQWAwEBAwIBAQMHBAIJ",
            "EgkFFyEQCCk3HA5FRSIRVjAYDDwTCQUXDgcDEQ4HBBIPCAQTBQMBBgMBAQMAAAAAAgEBAwkEAgsXCwYcNBoNQU4nE2FGIxJYJRMJLhQKBRkVCwUbJhMJLwoFAw0EAgEF",
            "AQEAAgAAAAAPBwQTOx0PSUckElkvFww6Gw0HIh8QCCcXDAYdHQ4HJCERCCkdDwckEAgEFAYDAggAAAAAAAAAAAAAAAALBQMNCQUCDAgEAgoKBQIMCwUDDQ4HAxERCAQV",
            "KhUKNA0GAxAEAgEFAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEBAAICAQEDAgEBAwIBAQMCAQACAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        ),
    );
}

#[test]
fn testAFixedChangeToTheMarkKeepsItsBytes() {
    check_fixed_picture(
        true,
        concat!(
            "AAAAAAAAAAAAAAAAAQEBAQMEBAQEBQUFBAUFBQwNDw8JCgsLAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADhAREVBaY2UeISUmMDU7PUhQWVs6QUlKO0JJSn2NnZ1kcX19",
            "Dg8REQAAAAAAAAAAAAAAAAMDAwMxOD4+coCOkkpSXGCUpbi9n7LGyKK2ysuhtcnJY298fE9YYmJ5iJeXLzU7OwEBAQEAAAAABAUFBRASFBR+jZ2hl6i7wbm53+ChtMnL",
            "n7PHyJ2wxMSgtMjJNz5FRR4iJiZaZXBwRk5XVwAAAQEFBgYGERMVFUpTXGCdr8PGo7fLzqG0yct2hZSVmq7BwaG1yclygI6PICQoKAwODw8gJCgoBQYGBgQEBQUNDxER",
            "VF5pa2JuensnKzAxqr3T1mRwfX8HCAkJobXJylZga20cHyMjCQoMDAUFBgYAAAAABAQFBQ8RExNAR09SqbrO1Glten8aHB8gn7LGyFFbZWU1O0JCTVdgYBMVFxcHCAkJ",
            "AgMDAwAAAAAaHB8hbWBthJJtfqFsb3uMkaO1uVVga2sRExUVlae6um16iIg1PENDHSElJQsNDg4BAQEBAAAAAAEBAQETFBcYEBIUFQ4QEhIgJCgofo6dnj1ETEwsMjc3",
            "TVZgYBcaHBwHCAgIAAABAQAAAAAAAAAAAAAAAAAAAAAAAAAAAQEBAQIDAwMFBQYGBAUFBQQFBQUDBAQEAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        ),
    );
}

#[test]
fn testRadialOnlyRingMatchesFormulaAndHole() {
    let radius = 15.0_f32;
    let strength = 1.2_f32;
    let ring_width = 0.7_f32;
    let mut frame = ChatNeuralFrame::new();
    frame.core = [20.5, 20.5, 0.0, 0.0];
    frame.rings = vec![[20.5, 20.5, radius, strength]];
    frame.ring_info = vec![[0.1, 1.0, ring_width, 0.0]];
    let seen = alpha(&frame, 41, 41, 1);
    let far = 1.0 / (ring_width * ring_width * 14.0);
    let spread = ring_width * 14.0_f32.sqrt() * (strength * 1.05 / NeuralMosaic::CUTOFF).ln().sqrt();
    for y in 0..41 {
        for x in 0..41 {
            let dx = x as f32 - 20.0;
            let dy = y as f32 - 20.0;
            let d = (dx * dx + dy * dy).sqrt() - radius;
            let wide = (-d * d * far).exp();
            let inside_annulus = d.abs() <= spread;
            let light = if inside_annulus { strength * (wide.powf(14.0) * 0.7 + 0.35 * wide) } else { 0.0 };
            let ex = dx / 20.5;
            let ey = dy / 20.5;
            let spread_edge = ex * ex + ey * ey;
            let edge = if spread_edge <= 0.6084 { 1.0 } else { 1.0 - NeuralMosaic::smoothstep(0.78, 1.0, spread_edge.sqrt()) };
            let expected = (1.0 - (-light * 1.05).exp()) * edge * 255.0;
            assert!((f32::from(seen[y][x]) - expected).abs() <= 0.6, "{x} {y}");
        }
    }
    assert_eq!(seen[20][20], 0);
    assert!(seen[20][35] > 100);
}

#[test]
fn testSolidDiskMorphHandlesBoundNegativeStarExtremeAndZeroFlare() {
    let size = Size::new(39.0, 37.0);
    let w = 78usize;
    let h = 74usize;
    let mut mask_bytes = vec![0u8; w * h];
    for y in 18..56 {
        for x in 20..58 {
            if (x + y) % 3 != 0 {
                mask_bytes[y * w + x] = (((x * 7 + y * 13) % 200) + 55) as u8;
            }
        }
    }
    let mask = ChatNeuralMask::new(w, h, mask_bytes).unwrap();
    let mut raster = NeuralRaster::new();
    let mut bound_frame = ChatNeuralFrame::new();
    bound_frame.core = [19.5, 18.5, 4.0, 0.4];
    bound_frame.disk = [19.5, 18.5, 13.0, 1.0];
    bound_frame.mark = [0.55, 0.0, 1.0, 0.0];
    bound_frame.flare = [0.3, -0.25, 0.4, 1.5];
    bound_frame.bound = 9.5;
    let bound_out = raster.render(&bound_frame, COLOR, WHITE, size, 2.0, Some(&mask)).pixels.unwrap();
    for y in 0..bound_out.height {
        let dy = (y as f32 + 0.5) / 2.0 - 18.5;
        for x in 0..bound_out.width {
            let dx = (x as f32 + 0.5) / 2.0 - 19.5;
            if dx * dx + dy * dy > 9.5 * 9.5 + 0.01 {
                let p = (y * bound_out.width + x) * 4;
                assert_eq!(bound_out.bytes[p + 3], 0, "{x} {y}");
            }
        }
    }

    let mut extreme_flare = ChatNeuralFrame::new();
    extreme_flare.core = [19.5, 18.5, 3.0, 0.0];
    extreme_flare.disk = [19.5, 18.5, 6.0, 1.0];
    extreme_flare.mark = [0.5, 0.0, 1.0, 0.0];
    extreme_flare.flare = [1e11, 0.0, 0.0, 1.4];
    let extreme_out = raster.render(&extreme_flare, WHITE, WHITE, size, 1.0, None).pixels.unwrap();
    let far_rim_alpha = extreme_out.bytes[(18 * extreme_out.width + 31) * 4 + 3];
    assert!(far_rim_alpha > 10);

    let mut zero_halo = ChatNeuralFrame::new();
    zero_halo.core = [19.5, 18.5, 3.0, 0.0];
    zero_halo.disk = [19.5, 18.5, 6.0, 1.0];
    zero_halo.mark = [0.5, 0.0, 1.0, 0.0];
    zero_halo.flare = [0.0, 0.0, 0.0, 1.4];
    let zero_out = raster.render(&zero_halo, WHITE, WHITE, size, 1.0, None).pixels.unwrap();
    assert_eq!(zero_out.bytes[(18 * zero_out.width + 19) * 4 + 3], 255);
    assert_eq!(zero_out.bytes[(18 * zero_out.width + 32) * 4 + 3], 0);
}

#[test]
fn testRotatedSpritesCoverAllModesAndEdgeFade() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [30.0, 30.0, 0.0, 0.0];
    frame.sprites = vec![
        [10.0, 10.0, 3.2, 0.9],
        [0.6, 0.8, 2.8, 2.0],
        [32.0, 30.0, 4.0, 0.85],
        [-0.5, 0.8660254, 1.7, 1.0],
        [44.0, 34.0, 3.5, 0.95],
        [0.8, -0.6, 2.1, 0.0],
    ];
    let size = Size::new(60.0, 60.0);
    let scale = 2.0_f32;
    let px = 1.0 / scale;
    let out = NeuralRaster::new().render(&frame, COLOR, WHITE, size, f64::from(scale), None).pixels.unwrap();
    let w = out.width;
    let h = out.height;
    let mut expected = vec![0u8; w * h * 4];
    for pair in frame.sprites.chunks_exact(2) {
        let item = pair[0];
        let pose = pair[1];
        let extent_x = item[2] * pose[2];
        let extent_y = item[2];
        let limit_x = extent_x + px;
        let limit_y = extent_y + px;
        let det = pose[0] * pose[0] + pose[1] * pose[1];
        let ux = pose[0] / det;
        let uy = pose[1] / det;
        let min_extent = extent_x.min(extent_y);
        for y in 0..h {
            let py = (y as f32 + 0.5) * px;
            let qy = py - item[1];
            for x in 0..w {
                let pxv = (x as f32 + 0.5) * px;
                let qx = pxv - item[0];
                let lx = ux * qx + uy * qy;
                let ly = -uy * qx + ux * qy;
                if !(lx.abs() <= limit_x && ly.abs() <= limit_y) {
                    continue;
                }
                let cover = if pose[3] > 1.5 {
                    let ax = (lx.abs() - (extent_x - extent_y)).max(0.0);
                    1.0 - NeuralMosaic::smoothstep(-px * 0.6, px * 0.6, (ax * ax + ly * ly).sqrt() - extent_y)
                } else if pose[3] > 0.0 {
                    let nx = lx / extent_x;
                    let ny = ly / extent_y;
                    let r2 = nx * nx + ny * ny;
                    (-r2 * 3.2).exp() * (1.0 - NeuralMosaic::smoothstep(0.75, 1.0, r2.sqrt()))
                } else {
                    let nx = lx / extent_x;
                    let ny = ly / extent_y;
                    1.0 - NeuralMosaic::smoothstep(-px * 0.6, px * 0.6, ((nx * nx + ny * ny).sqrt() - 1.0) * min_extent)
                };
                let gap = pxv.min(60.0 - pxv).min(py.min(60.0 - py));
                let alpha = (cover * item[3] * NeuralMosaic::smoothstep(0.0, 26.0, gap)).max(0.0).min(1.0) * COLOR[3];
                if !(alpha > 0.0) {
                    continue;
                }
                let p = (y * w + x) * 4;
                let keep = 1.0 - alpha;
                expected[p] = ((COLOR[2] * alpha + f32::from(expected[p]) / 255.0 * keep) * 255.0 + 0.5).clamp(0.0, 255.0) as u8;
                expected[p + 1] = ((COLOR[1] * alpha + f32::from(expected[p + 1]) / 255.0 * keep) * 255.0 + 0.5).clamp(0.0, 255.0) as u8;
                expected[p + 2] = ((COLOR[0] * alpha + f32::from(expected[p + 2]) / 255.0 * keep) * 255.0 + 0.5).clamp(0.0, 255.0) as u8;
                expected[p + 3] = ((alpha + f32::from(expected[p + 3]) / 255.0 * keep) * 255.0 + 0.5).clamp(0.0, 255.0) as u8;
            }
        }
    }
    assert_eq!(out.bytes, expected);
}

#[test]
fn testOutOfUnitAndNegativeColorsClampSafely() {
    let mut frame = ChatNeuralFrame::new();
    frame.core = [8.5, 8.5, 3.0, 2.0];
    let weird = [-0.3, 1.5, 0.6, 1.4];
    let size = Size::new(16.0, 16.0);
    let out = NeuralRaster::new().render(&frame, weird, weird, size, 1.0, None).pixels.unwrap();
    let center = (8 * 16 + 8) * 4;
    assert_eq!(out.bytes[center + 2], 0);
    assert_eq!(out.bytes[center + 1], 255);
    assert_eq!(out.bytes[center + 3], 255);
    frame.disk = [8.5, 8.5, 5.0, 1.0];
    frame.mark = [-0.4, 0.0, 1.0, 0.0];
    let morph_out = NeuralRaster::new().render(&frame, weird, weird, size, 1.0, None).pixels.unwrap();
    assert_eq!(morph_out.bytes[center + 2], 0);
    assert_eq!(morph_out.bytes[center + 1], 255);
    assert_eq!(morph_out.bytes[center + 3], 255);
}
