#![forbid(unsafe_code)]

use std::collections::BTreeSet;
use telegram_picture_filters::{Reduction, ReductionAxis, TileKey, Tiles};

fn make_stripes(width: usize, height: usize, across: bool) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(width * height * 4);
    for y in 0..height {
        for x in 0..width {
            let v = if (if across { x } else { y }) % 2 == 0 { 0 } else { 255 };
            bytes.extend_from_slice(&[v, v, v, 255]);
        }
    }
    bytes
}

fn check_range(bytes: &[u8], width: usize, height: usize, low: u8, high: u8, edge: usize) {
    let mut values: BTreeSet<u8> = BTreeSet::new();
    for y in edge..height - edge {
        for x in edge..width - edge {
            let at = (y * width + x) * 4;
            values.extend(&bytes[at..at + 3]);
        }
    }
    assert!(*values.first().unwrap() >= low && *values.last().unwrap() <= high, "{values:?}");
    assert!(bytes.chunks_exact(4).all(|px| px[3] == 255));
}

#[test]
fn stripes_become_gray_at_each_width() {
    for across in [true, false] {
        let source = make_stripes(400, 300, across);
        for (width, height) in [(128, 96), (100, 75), (80, 60)] {
            let mut out = vec![0u8; width * height * 4];
            assert!(Reduction::reduce_rgba_into(&source, 400, 300, 400 * 4, &mut out, width, height, width * 4));
            check_range(&out, width, height, 126, 129, 4);
        }
    }
}

#[test]
fn three_tall_layers_stay_in_the_cache() {
    let mut tiles = Tiles::new();
    let x = ReductionAxis::new(0.0, 2.0, 0.5, 0.0, true).unwrap();
    let y = ReductionAxis::new(0.0, 4_096.0, 0.5, 0.0, true).unwrap();
    let mut reads = 0usize;
    let mut layers: Vec<Reduction> = (0..3).map(|_| Reduction::new(x, y, false, 1, &mut tiles)).collect();
    let pass = |layers: &mut [Reduction], tiles: &mut Tiles, reads: &mut usize| {
        for layer in layers.iter_mut() {
            let mut row = 1usize;
            while row < 4_096 {
                let sample = layer.sample(
                    1.0,
                    row as f64,
                    tiles,
                    &mut |_| true,
                    &mut |_, _, _| {
                        *reads += 1;
                        [1.0; 4]
                    },
                    None,
                );
                assert!((sample[3] - 1.0).abs() <= 1e-5);
                row += 16;
            }
        }
    };
    pass(&mut layers, &mut tiles, &mut reads);
    let first = reads;
    pass(&mut layers, &mut tiles, &mut reads);
    assert_eq!(reads, first);
}

#[test]
fn a_reduction_stops_when_its_source_fails() {
    let mut tiles = Tiles::new();
    let axis = ReductionAxis::new(0.0, 100.0, 0.1, 0.0, true).unwrap();
    let mut asked = 0usize;
    let mut reduction = Reduction::new(axis, axis, false, 1, &mut tiles);
    let out = reduction.sample(
        5.0,
        5.0,
        &mut tiles,
        &mut |_| true,
        &mut |_, _, failed| {
            asked += 1;
            *failed = true;
            [0.0; 4]
        },
        None,
    );
    assert_eq!(out, [0.0; 4]);
    assert_eq!(asked, 100);
}

#[test]
fn the_tile_cache_keeps_only_the_newest_tiles() {
    for limit in [2, 3, Tiles::LIMIT] {
        let mut tiles = if limit == Tiles::LIMIT { Tiles::new() } else { Tiles::limited(limit) };
        let mut made = 0usize;
        let ask = |tiles: &mut Tiles, made: &mut usize, column: i64| {
            tiles
                .tile(TileKey { owner: 1, column, row: 0 }, |_| {
                    *made += 1;
                    Some(vec![[column as f32; 4]])
                })
                .map(|t| t[0])
        };
        for column in 0..=limit as i64 {
            assert_eq!(ask(&mut tiles, &mut made, column), Some([column as f32; 4]));
        }
        assert_eq!(ask(&mut tiles, &mut made, 1), Some([1.0; 4]));
        assert_eq!(made, limit + 1);
        assert_eq!(ask(&mut tiles, &mut made, 0), Some([0.0; 4]));
        assert_eq!(made, limit + 2);
        assert!(tiles.tile(TileKey { owner: 2, column: 0, row: 0 }, |_| None).is_none());
        assert!(ask(&mut tiles, &mut made, 5000).is_none());
    }
}

fn lanczos(center: f64, step: f64, length: usize) -> Vec<f64> {
    let mut result = vec![0.0f64; length];
    for i in -(4 * length as isize)..=(5 * length as isize) {
        let x = ((i as f64 + 0.5 - center) / step) * std::f64::consts::PI;
        if x.abs() < 3.0 * std::f64::consts::PI {
            let slot = i.clamp(0, length as isize - 1) as usize;
            result[slot] += if x == 0.0 { 1.0 } else { (x.sin() / x) * ((x / 3.0).sin() / (x / 3.0)) };
        }
    }
    let sum: f64 = result.iter().sum();
    result.into_iter().map(|v| v / sum).collect()
}

#[test]
fn random_pixels_match_a_direct_sum() {
    let mut state: u32 = 7;
    let mut random = |limit: usize| -> usize {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        ((state >> 16) as usize) % (limit + 1)
    };
    let width = 97usize;
    let height = 61usize;
    let mut pixels = Vec::with_capacity(width * height * 4);
    for _ in 0..width * height {
        let alpha = random(255);
        pixels.extend_from_slice(&[random(alpha) as u8, random(alpha) as u8, random(alpha) as u8, alpha as u8]);
    }
    let weights = |index: usize, count: usize, length: usize| {
        let step = length as f64 / count as f64;
        lanczos((index as f64 + 0.5) * step, step, length)
    };
    for (columns, rows) in [(70, 45), (31, 20), (9, 50)] {
        let mut found = vec![0u8; columns * rows * 4];
        assert!(Reduction::reduce_rgba_into(&pixels, width, height, width * 4, &mut found, columns, rows, columns * 4));
        let across: Vec<Vec<f64>> = (0..columns).map(|i| weights(i, columns, width)).collect();
        let down: Vec<Vec<f64>> = (0..rows).map(|i| weights(i, rows, height)).collect();
        for y in 0..rows {
            for x in 0..columns {
                let mut sum = [0.0f64; 4];
                for j in 0..height {
                    let wy = down[y][j];
                    if wy == 0.0 {
                        continue;
                    }
                    for i in 0..width {
                        let wx = across[x][i];
                        if wx == 0.0 {
                            continue;
                        }
                        let w = wx * wy;
                        let at = (j * width + i) * 4;
                        for c in 0..4 {
                            sum[c] += f64::from(pixels[at + c]) * w;
                        }
                    }
                }
                let alpha = sum[3].clamp(0.0, 255.0);
                let over = (sum[3] / 255.0).max(1.0);
                let at = (y * columns + x) * 4;
                for c in 0..4 {
                    assert!((f64::from(found[at + c]) - (sum[c] / over).clamp(0.0, alpha)).abs() <= 0.51);
                }
            }
        }
    }
}

#[test]
fn a_flat_picture_stays_flat_at_the_edges() {
    let mut source = Vec::with_capacity(200 * 100 * 4);
    for _ in 0..200 * 100 {
        source.extend_from_slice(&[90, 140, 30, 200]);
    }
    for (width, height) in [(1, 1), (3, 2), (77, 41), (150, 80)] {
        let mut out = vec![0u8; width * height * 4];
        assert!(Reduction::reduce_rgba_into(&source, 200, 100, 200 * 4, &mut out, width, height, width * 4));
        for px in out.chunks_exact(4) {
            assert_eq!(px, &[90, 140, 30, 200]);
        }
    }
}

#[test]
fn a_picture_larger_than_the_tiles_has_no_seams() {
    let mut source = Vec::with_capacity(700 * 420 * 4);
    for y in 0..420 {
        for x in 0..700 {
            source.extend_from_slice(&[(x * 255 / 699) as u8, (y * 255 / 419) as u8, 0, 255]);
        }
    }
    let mut result = vec![0u8; 350 * 210 * 4];
    assert!(Reduction::reduce_rgba_into(&source, 700, 420, 700 * 4, &mut result, 350, 210, 350 * 4));
    for y in 2..208 {
        for x in 2..348 {
            let at = (y * 350 + x) * 4;
            assert!((f64::from(result[at]) - ((x as f64 * 2.0 + 0.5) * 255.0 / 699.0 - 0.25)).abs() <= 1.1);
            assert!((f64::from(result[at + 1]) - ((y as f64 * 2.0 + 0.5) * 255.0 / 419.0 - 0.25)).abs() <= 1.1);
        }
    }
}

#[test]
fn transparent_pixels_do_not_change_the_color() {
    let mut source = Vec::with_capacity(400 * 40 * 4);
    for _ in 0..40 {
        for x in 0..400 {
            source.extend_from_slice(if x < 200 { &[255, 0, 0, 255] } else { &[0, 0, 0, 0] });
        }
    }
    let mut result = vec![0u8; 100 * 10 * 4];
    assert!(Reduction::reduce_rgba_into(&source, 400, 40, 400 * 4, &mut result, 100, 10, 100 * 4));
    for px in result.chunks_exact(4) {
        assert_eq!(px[0], px[3]);
        assert_eq!(px[1], 0);
        assert_eq!(px[2], 0);
    }
    assert_eq!([result[3], result[399]], [255, 0]);
}

#[test]
fn too_much_work_and_extreme_axes_are_rejected() {
    let mut tiles = Tiles::new();
    let ax = ReductionAxis::new(0.0, 1e6, 10.0 / 1e6, 0.0, true).unwrap();
    let mut red = Reduction::new(ax, ax, false, 1, &mut tiles);
    assert_eq!(red.sample(5.0, 5.0, &mut tiles, &mut |_| true, &mut |_, _, _| [1.0; 4], None), [0.0; 4]);
    assert!(tiles.failed);
    assert!(ReductionAxis::new(0.0, 10.0, 0.0, 0.0, true).is_none());
    assert!(ReductionAxis::new(10.0, 10.0, 0.5, 0.0, true).is_none());
    assert!(ReductionAxis::new(f64::NAN, 10.0, 0.5, 0.0, true).is_none());
    assert!(ReductionAxis::new(-1e15, 1e15, 0.5, 0.0, true).is_none());
}
