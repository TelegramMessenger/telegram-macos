use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::array::{from_mut, from_ref};
use std::sync::Mutex;
use telegram_picture_filters::{
    AdjustmentFilter, ColorCube, Curve, Enhancement, Gaussian, HighlightsAndShadows, Ink,
    PictureAdjustments, Rect, Reduction, ReductionAxis, Tiles, VignetteAndGrain, WhiteBalance,
    averaged_into, srgb_decode, srgb_decode_all, srgb_encode, srgb_encode_all,
};

const RUN: usize = 16;

struct Placed<T> {
    filter: T,
    bounds: Rect,
}

struct Flagged<T> {
    filter: T,
    linear: bool,
    convert_p3: bool,
}

enum RowFilter {
    Enhancement(Enhancement),
    Cube(ColorCube),
    Hs(Flagged<HighlightsAndShadows>),
    Wb(Flagged<WhiteBalance>),
    Curve(Flagged<Curve>),
}

enum PlacedFilter {
    Adjustments(Placed<AdjustmentFilter>),
    Vignette(Mutex<Placed<VignetteAndGrain>>),
}

struct Blur {
    gaussian: Gaussian,
    src_width: usize,
    src_height: usize,
}

struct BlurStream {
    gaussian: Gaussian,
    src_width: usize,
    grid: Vec<Ink>,
}

fn f64s(input: &[u8]) -> Option<Vec<f64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| f64::from_ne_bytes(c)).collect())
}

fn i64s(input: &[u8]) -> Option<Vec<i64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| i64::from_ne_bytes(c)).collect())
}

fn read_ink(bytes: &[u8; 16]) -> Ink {
    let (chunks, []) = bytes.as_chunks::<4>() else {
        unreachable!()
    };
    [
        f32::from_ne_bytes(chunks[0]),
        f32::from_ne_bytes(chunks[1]),
        f32::from_ne_bytes(chunks[2]),
        f32::from_ne_bytes(chunks[3]),
    ]
}

fn write_ink(ink: Ink, dst: &mut [u8; 16]) {
    dst[0..4].copy_from_slice(&ink[0].to_ne_bytes());
    dst[4..8].copy_from_slice(&ink[1].to_ne_bytes());
    dst[8..12].copy_from_slice(&ink[2].to_ne_bytes());
    dst[12..16].copy_from_slice(&ink[3].to_ne_bytes());
}

fn read_inks(input: &[u8]) -> Option<Vec<Ink>> {
    let (chunks, []) = input.as_chunks::<16>() else {
        return None;
    };
    Some(chunks.iter().map(read_ink).collect())
}

fn write_inks(inks: &[Ink], output: &mut [u8]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    if chunks.len() != inks.len() {
        return false;
    }
    for (dst, &ink) in chunks.iter_mut().zip(inks.iter()) {
        write_ink(ink, dst);
    }
    true
}

fn map_inks(input: &[u8], output: &mut [u8], mut f: impl FnMut(usize, Ink) -> Ink) -> bool {
    if input.len() != output.len() {
        return false;
    }
    let (src, []) = input.as_chunks::<16>() else {
        return false;
    };
    let (dst, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    for (i, (s, d)) in src.iter().zip(dst.iter_mut()).enumerate() {
        write_ink(f(i, read_ink(s)), d);
    }
    true
}

fn run_rgba_flat(
    input: &[u8],
    output: &mut [u8],
    apply: impl Fn(&mut [u8], usize, usize, usize) -> bool,
) -> bool {
    if input.len() != output.len() || input.len() % 4 != 0 {
        return false;
    }
    output.copy_from_slice(input);
    let pixels = output.len() / 4;
    if pixels == 0 {
        return true;
    }
    let width = pixels.min(1024);
    let rows = pixels / width;
    let body = rows * width * 4;
    if !apply(&mut output[..body], width, rows, width * 4) {
        return false;
    }
    let rest = pixels - rows * width;
    if rest > 0 {
        return apply(&mut output[body..], rest, 1, rest * 4);
    }
    true
}

fn rect_sides(bounds: Rect, byte_len: usize) -> Option<(usize, usize)> {
    if !(bounds.width > 0.0 && bounds.height > 0.0)
        || bounds.width != bounds.width.trunc()
        || bounds.height != bounds.height.trunc()
        || bounds.width > 16_384.0
        || bounds.height > 16_384.0
    {
        return None;
    }
    let (width, height) = (bounds.width as usize, bounds.height as usize);
    let expected = width.checked_mul(height)?.checked_mul(4)?;
    (expected == byte_len).then_some((width, height))
}

fn colored(pixel: Ink, transform: impl FnOnce(Ink) -> Ink) -> Ink {
    let a = pixel[3];
    if a > 0.0 {
        let out = transform([pixel[0] / a, pixel[1] / a, pixel[2] / a, 1.0]);
        [out[0] * a, out[1] * a, out[2] * a, out[3] * a]
    } else {
        [0.0; 4]
    }
}

fn to_srgb(c: Ink) -> Ink {
    [
        1.22494018 * c[0] - 0.22494018 * c[1],
        -0.04205695 * c[0] + 1.04205695 * c[1],
        -0.01963755 * c[0] - 0.07863605 * c[1] + 1.09827360 * c[2],
        1.0,
    ]
}

fn to_p3(c: Ink) -> Ink {
    [
        0.82246197 * c[0] + 0.17753803 * c[1],
        0.03319420 * c[0] + 0.96680580 * c[1],
        0.01708263 * c[0] + 0.07239744 * c[1] + 0.91051993 * c[2],
        1.0,
    ]
}

fn tone_row(curve: &Flagged<Curve>, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != output.len() {
        return false;
    }
    let (src, []) = input.as_chunks::<16>() else {
        return false;
    };
    let (dst, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    let ((src, src_rest), (dst, dst_rest)) = (src.as_chunks::<RUN>(), dst.as_chunks_mut::<RUN>());
    for (s, d) in src.iter().zip(dst) {
        tone(curve, s, d);
    }
    for (s, d) in src_rest.iter().zip(dst_rest) {
        tone(curve, from_ref(s), from_mut(d));
    }
    true
}

fn tone<const N: usize>(curve: &Flagged<Curve>, src: &[[u8; 16]; N], dst: &mut [[u8; 16]; N]) {
    let pixels = src.each_ref().map(read_ink);
    let mut channels = [[0.0; N]; 3];
    for (lane, px) in pixels.iter().enumerate().filter(|(_, px)| px[3] > 0.0) {
        let c = px.map(|c| c / px[3]);
        let c = if curve.convert_p3 { to_srgb(c) } else { c };
        for (channel, value) in channels.iter_mut().zip(c) {
            channel[lane] = value;
        }
    }
    for channel in &mut channels {
        srgb_encode_all(channel);
        for c in channel.iter_mut() {
            let v = curve.filter.value(*c);
            let raised = if v > 0.0 { v } else { 0.0 };
            *c = if raised < 1.0 { raised } else { 1.0 };
        }
        srgb_decode_all(channel);
    }
    let [r, g, b] = channels;
    for (lane, (px, d)) in pixels.iter().zip(dst).enumerate() {
        let c = [r[lane], g[lane], b[lane], 1.0];
        let c = if curve.convert_p3 { to_p3(c) } else { c };
        let c = if px[3] > 0.0 { c.map(|c| c * px[3]) } else { [0.0; 4] };
        write_ink(c, d);
    }
}

pub fn averaged(key: u64, input: &[u8], output: &mut [u8]) -> bool {
    if (key >> 63) != 0 {
        return false;
    }
    let src_w = (key & 0x7FFF_FFFF) as usize;
    let dst_w = ((key >> 31) & 0x7FFF_FFFF) as usize;
    let rounded = ((key >> 62) & 1) != 0;
    let (Some(src_row), Some(dst_row)) = (src_w.checked_mul(4), dst_w.checked_mul(4)) else {
        return false;
    };
    if src_row == 0 || dst_row == 0 || input.len() % src_row != 0 || output.len() % dst_row != 0 {
        return false;
    }
    let (src_h, dst_h) = (input.len() / src_row, output.len() / dst_row);
    averaged_into(
        input,
        (src_w, src_h),
        src_row,
        output,
        (dst_w, dst_h),
        dst_row,
        rounded,
    )
}

pub fn adjustments_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let v = f64s(input)?;
            if v.len() != 20 {
                return None;
            }
            let extent = Rect::new(v[0], v[1], v[2], v[3]);
            let values = PictureAdjustments {
                shadows: v[4],
                highlights: v[5],
                contrast: v[6],
                fade: v[7],
                saturation: v[8],
                exposure: v[9],
                warmth: v[10],
                vignette: v[11],
                shadows_tint: v[12],
                highlights_tint: v[13],
                shadows_color: [v[14], v[15], v[16]],
                highlights_color: [v[17], v[18], v[19]],
            };
            let filter = AdjustmentFilter::new(extent, values)?;
            Some(PlacedFilter::Adjustments(Placed {
                filter,
                bounds: extent.normalized(),
            }))
        },
    )
}

pub fn vignette_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let v = f64s(input)?;
            if v.len() != 6 {
                return None;
            }
            let extent = Rect::new(v[0], v[1], v[2], v[3]);
            let filter = VignetteAndGrain::new(extent, v[4], v[5])?;
            Some(PlacedFilter::Vignette(Mutex::new(Placed {
                filter,
                bounds: extent.normalized(),
            })))
        },
    )
}

pub fn placed_row(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((header, pixels)) = input.split_at_checked(32) else {
        return false;
    };
    let Some(h) = f64s(header) else {
        return false;
    };
    let Some(placed) = find::<PlacedFilter>(id) else {
        return false;
    };
    let (x, y, step) = (h[0], h[1], h[2]);
    match &*placed {
        PlacedFilter::Adjustments(p) => {
            if step == 0.0 {
                map_inks(pixels, output, |_, px| p.filter.apply(px, x, y))
            } else {
                map_inks(pixels, output, |i, px| {
                    p.filter.apply(px, (x + i as f64) + 0.5, y)
                })
            }
        }
        PlacedFilter::Vignette(lock) => {
            let Ok(mut p) = lock.lock() else {
                return false;
            };
            if step == 0.0 {
                map_inks(pixels, output, |_, px| p.filter.apply(px, x, y))
            } else {
                map_inks(pixels, output, |i, px| {
                    p.filter.apply(px, (x + i as f64) + 0.5, y)
                })
            }
        }
    }
}

pub fn placed_rgba(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(placed) = find::<PlacedFilter>(id) else {
        return false;
    };
    if input.len() != output.len() {
        return false;
    }
    match &*placed {
        PlacedFilter::Adjustments(p) => {
            let Some((width, height)) = rect_sides(p.bounds, input.len()) else {
                return false;
            };
            output.copy_from_slice(input);
            p.filter.apply_rgba(output, width, height, width * 4)
        }
        PlacedFilter::Vignette(lock) => {
            let Ok(p) = lock.lock() else {
                return false;
            };
            let Some((width, height)) = rect_sides(p.bounds, input.len()) else {
                return false;
            };
            output.copy_from_slice(input);
            p.filter.apply_rgba(output, width, height, width * 4)
        }
    }
}

pub fn enhancement_open(sides: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let width = (sides & 0xFFFF_FFFF) as usize;
            let height = (sides >> 32) as usize;
            Enhancement::new(input, width, height, srgb_encode, srgb_decode)
                .map(RowFilter::Enhancement)
        },
    )
}

pub fn cube_open(dimension: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            usize::try_from(dimension)
                .ok()
                .and_then(|d| ColorCube::new(input, d))
                .map(RowFilter::Cube)
        },
    )
}

pub fn cube_colors(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<RowFilter>(id)?;
        let RowFilter::Cube(cube) = &*kept else {
            return None;
        };
        let colors = cube.colors();
        let mut out = vec![0u8; colors.len().checked_mul(16)?];
        write_inks(colors, &mut out).then_some(out)
    })
}

pub fn cube_lookup(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<RowFilter>(id) else {
        return false;
    };
    let RowFilter::Cube(cube) = &*kept else {
        return false;
    };
    map_inks(input, output, |_, px| cube.lookup(px))
}

pub fn hs_open(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if flags > 3 {
                return None;
            }
            let v = f64s(input)?;
            if v.len() != 2 {
                return None;
            }
            let filter = HighlightsAndShadows::new(v[0], v[1])?;
            Some(RowFilter::Hs(Flagged {
                filter,
                linear: (flags & 1) != 0,
                convert_p3: (flags & 2) != 0,
            }))
        },
    )
}

pub fn wb_open(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if flags > 3 {
                return None;
            }
            let v = f64s(input)?;
            if v.len() != 2 {
                return None;
            }
            let filter = WhiteBalance::new(v[0], v[1])?;
            Some(RowFilter::Wb(Flagged {
                filter,
                linear: (flags & 1) != 0,
                convert_p3: (flags & 2) != 0,
            }))
        },
    )
}

pub fn curve_open(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if flags > 3 {
                return None;
            }
            let (chunks, []) = input.as_chunks::<4>() else {
                return None;
            };
            if chunks.len() != 5 {
                return None;
            }
            let p = [
                f32::from_ne_bytes(chunks[0]),
                f32::from_ne_bytes(chunks[1]),
                f32::from_ne_bytes(chunks[2]),
                f32::from_ne_bytes(chunks[3]),
                f32::from_ne_bytes(chunks[4]),
            ];
            if !p.iter().all(|v| (0.0..=1.0).contains(v)) {
                return None;
            }
            Some(RowFilter::Curve(Flagged {
                filter: Curve::new(p[0], p[1], p[2], p[3], p[4]),
                linear: (flags & 1) != 0,
                convert_p3: (flags & 2) != 0,
            }))
        },
    )
}

pub fn filter_row(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<RowFilter>(id) else {
        return false;
    };
    match &*kept {
        RowFilter::Enhancement(enh) => {
            map_inks(input, output, |_, px| colored(px, |c| enh.apply(c)))
        }
        RowFilter::Cube(cube) => map_inks(input, output, |_, px| colored(px, |c| cube.lookup(c))),
        RowFilter::Hs(hs) => map_inks(input, output, |_, px| {
            colored(px, |c| {
                if hs.convert_p3 {
                    to_p3(hs.filter.apply(to_srgb(c), hs.linear))
                } else {
                    hs.filter.apply(c, hs.linear)
                }
            })
        }),
        RowFilter::Wb(wb) => map_inks(input, output, |_, px| {
            colored(px, |c| {
                if wb.convert_p3 {
                    to_p3(wb.filter.apply(to_srgb(c), wb.linear))
                } else {
                    wb.filter.apply(c, wb.linear)
                }
            })
        }),
        RowFilter::Curve(curve) => tone_row(curve, input, output),
    }
}

pub fn filter_rgba(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<RowFilter>(id) else {
        return false;
    };
    match &*kept {
        RowFilter::Enhancement(enh) => {
            run_rgba_flat(input, output, |buf, w, h, rb| enh.apply_rgba(buf, w, h, rb))
        }
        RowFilter::Cube(cube) => run_rgba_flat(input, output, |buf, w, h, rb| {
            cube.apply_rgba(buf, w, h, rb)
        }),
        RowFilter::Hs(hs) => run_rgba_flat(input, output, |buf, w, h, rb| {
            hs.filter.apply_rgba(buf, w, h, rb, false)
        }),
        RowFilter::Wb(wb) => run_rgba_flat(input, output, |buf, w, h, rb| {
            wb.filter.apply_rgba(buf, w, h, rb, false)
        }),
        RowFilter::Curve(_) => false,
    }
}

pub fn gaussian_plan(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let v = i64s(input)?;
        if v.len() != 4 {
            return None;
        }
        let width = usize::try_from(v[0]).ok()?;
        let height = usize::try_from(v[1]).ok()?;
        let sigma = f64::from_bits(v[2] as u64);
        let cost = usize::try_from(v[3]).ok()?;
        let candidates = Gaussian::candidates(width, height, sigma, cost);
        let mut out = Vec::with_capacity(candidates.len() * 24);
        for (step, b, work) in candidates {
            out.extend((step as u64).to_ne_bytes());
            out.extend((b as u64).to_ne_bytes());
            out.extend((work as u64).to_ne_bytes());
        }
        Some(out)
    })
}

pub fn gaussian_open(step: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let v = i64s(input)?;
            if v.len() != 4 {
                return None;
            }
            let src_width = usize::try_from(v[0]).ok()?;
            let src_height = usize::try_from(v[1]).ok()?;
            let sigma = f64::from_bits(v[2] as u64);
            let cost = usize::try_from(v[3]).ok()?;
            let target_step = usize::try_from(step).ok()?;
            let mut candidates =
                Gaussian::candidates(src_width, src_height, sigma, cost).into_iter();
            let (_, chosen_bytes, chosen_work) = candidates.find(|&(s, _, _)| s == target_step)?;
            let gaussian = Gaussian::new(src_width, src_height, sigma, cost, |b, w| {
                b == chosen_bytes && w == chosen_work
            })?;
            Some(Blur {
                gaussian,
                src_width,
                src_height,
            })
        },
    )
}

pub fn gaussian_meta(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let blur = find::<Blur>(id)?;
        let g = &blur.gaussian;
        let weights = g.weights();
        let mut out = Vec::with_capacity(32 + weights.len() * 4);
        for n in [g.width(), g.height(), g.step(), g.border()] {
            out.extend((n as u64).to_ne_bytes());
        }
        for &w in weights {
            out.extend(w.to_ne_bytes());
        }
        Some(out)
    })
}

pub fn gaussian_slice(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(blur) = find::<Blur>(id) else {
        return false;
    };
    let Some(src) = read_inks(input) else {
        return false;
    };
    let Some(result) = blur
        .gaussian
        .apply_slice(&src, blur.src_width, blur.src_height)
    else {
        return false;
    };
    write_inks(&result, output)
}

pub fn gaussian_downsample(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(blur) = find::<Blur>(id) else {
        return false;
    };
    let Some(src) = read_inks(input) else {
        return false;
    };
    let Some(count) = blur.gaussian.width().checked_mul(blur.gaussian.height()) else {
        return false;
    };
    let mut grid = vec![[0.0; 4]; count];
    if !blur
        .gaussian
        .downsample_slice_into(&src, blur.src_width, blur.src_height, &mut grid)
    {
        return false;
    }
    write_inks(&grid, output)
}

pub fn gaussian_rgba(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(blur) = find::<Blur>(id) else {
        return false;
    };
    let Some(row_bytes) = blur.src_width.checked_mul(4) else {
        return false;
    };
    blur.gaussian
        .blur_rgba_into(input, output, blur.src_width, blur.src_height, row_bytes)
}

pub fn gaussian_stream(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let blur = find::<Blur>(id)?;
            let count = blur.gaussian.width().checked_mul(blur.gaussian.height())?;
            Some(Mutex::new(BlurStream {
                gaussian: blur.gaussian.clone(),
                src_width: blur.src_width,
                grid: vec![[0.0; 4]; count],
            }))
        },
    )
}

pub fn gaussian_row(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let Some((header, pixels)) = input.split_at_checked(16) else {
        return false;
    };
    let Some(h) = i64s(header) else {
        return false;
    };
    let Some(kept) = find::<Mutex<BlurStream>>(id) else {
        return false;
    };
    let Ok(mut stream) = kept.lock() else {
        return false;
    };
    let (Ok(row), Ok(dy)) = (isize::try_from(h[0]), usize::try_from(h[1])) else {
        return false;
    };
    let Some(line) = read_inks(pixels) else {
        return false;
    };
    if line.len() != stream.src_width {
        return false;
    }
    let BlurStream { gaussian, grid, .. } = &mut *stream;
    gaussian.downsample_row(row, dy, &line, grid)
}

pub fn gaussian_finish(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<BlurStream>>(id) else {
        return false;
    };
    let Ok(mut stream) = kept.lock() else {
        return false;
    };
    let BlurStream { gaussian, grid, .. } = &mut *stream;
    gaussian.blur_grid(grid) && write_inks(grid, output)
}

pub fn reduce_rgba(widths: u64, input: &[u8], output: &mut [u8]) -> bool {
    let src_w = (widths & 0xFFFF_FFFF) as usize;
    let dst_w = (widths >> 32) as usize;
    let (Some(src_row), Some(dst_row)) = (src_w.checked_mul(4), dst_w.checked_mul(4)) else {
        return false;
    };
    if src_row == 0 || dst_row == 0 || input.len() % src_row != 0 || output.len() % dst_row != 0 {
        return false;
    }
    let (src_h, dst_h) = (input.len() / src_row, output.len() / dst_row);
    Reduction::reduce_rgba_into(input, src_w, src_h, src_row, output, dst_w, dst_h, dst_row)
}

pub fn axis_open(filters: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if filters > 1 {
                return None;
            }
            let v = f64s(input)?;
            if v.len() != 4 {
                return None;
            }
            ReductionAxis::new(v[0], v[1], v[2], v[3], filters != 0)
        },
    )
}

pub fn axis_meta(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let axis = find::<ReductionAxis>(id)?;
        let mut out = Vec::with_capacity(16);
        out.extend(axis.cells_low.to_ne_bytes());
        out.extend(axis.cells_high.to_ne_bytes());
        Some(out)
    })
}

pub fn reduction_open(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if flags > 1 {
                return None;
            }
            let v = i64s(input)?;
            if v.len() != 3 {
                return None;
            }
            let x = *find::<ReductionAxis>(v[0] as u64)?;
            let y = *find::<ReductionAxis>(v[1] as u64)?;
            let cost = usize::try_from(v[2]).ok()?;
            let mut tiles = Tiles::new();
            Some(Mutex::new(Reduction::new(
                x,
                y,
                flags != 0,
                cost,
                &mut tiles,
            )))
        },
    )
}

pub fn reduction_plan(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let v = i64s(input)?;
        if v.len() != 3 || (v[2] != 0 && v[2] != 1) {
            return None;
        }
        let kept = find::<Mutex<Reduction>>(id)?;
        let mut reduction = kept.lock().ok()?;
        let plan = reduction.plan_tile(v[0], v[1], v[2] != 0)?;
        let mut out = Vec::with_capacity(40 + (plan.centers.len() + plan.ys.len()) * 8);
        for n in [
            plan.work as i64,
            plan.first,
            plan.end,
            plan.bottom,
            plan.top,
        ] {
            out.extend(n.to_ne_bytes());
        }
        for c in plan.centers {
            out.extend(c.to_ne_bytes());
        }
        for y in plan.ys {
            out.extend(y.to_ne_bytes());
        }
        Some(out)
    })
}

pub fn reduction_tile(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((header, pixels)) = input.split_at_checked(32) else {
        return false;
    };
    let Some(h) = i64s(header) else {
        return false;
    };
    if (h[2] != 0 && h[2] != 1) || h[3] != 0 {
        return false;
    }
    let Some(kept) = find::<Mutex<Reduction>>(id) else {
        return false;
    };
    let Ok(mut reduction) = kept.lock() else {
        return false;
    };
    let Some(src) = read_inks(pixels) else {
        return false;
    };
    let mut tile = vec![[0.0; 4]; 68 * 65];
    reduction.build_tile(h[0], h[1], &src, h[2] != 0, &mut tile) && write_inks(&tile, output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn f64_bytes(values: &[f64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn invalid_inputs_and_handles_are_refused() {
        assert!(!averaged(0, &[0; 16], &mut [0; 4]));
        assert!(!averaged(1u64 << 63 | 1 | (1 << 31), &[0; 4], &mut [0; 4]));
        assert!(!averaged(2 | (1 << 31), &[0; 7], &mut [0; 4]));
        assert!(id(adjustments_open(0, &[0; 159])).is_none());
        assert!(id(vignette_open(0, &[0; 40])).is_none());
        assert!(id(enhancement_open(0, &[])).is_none());
        assert!(id(cube_open(1, &[0; 16])).is_none());
        assert!(id(hs_open(4, &f64_bytes(&[0.5, 0.5]))).is_none());
        assert!(id(wb_open(0, &f64_bytes(&[100.0, 6500.0]))).is_none());
        assert!(id(curve_open(0, &[0; 16])).is_none());
        assert!(id(axis_open(2, &f64_bytes(&[0.0, 10.0, 0.5, 0.0]))).is_none());
        assert!(!reduce_rgba(0, &[0; 16], &mut [0; 4]));
        assert!(!placed_row(u64::MAX, &[0; 32], &mut []));
        assert!(!placed_rgba(u64::MAX, &[0; 4], &mut [0; 4]));
        assert!(!filter_row(u64::MAX, &[0; 16], &mut [0; 16]));
        assert!(!filter_rgba(u64::MAX, &[0; 4], &mut [0; 4]));
        assert!(!gaussian_slice(u64::MAX, &[0; 16], &mut [0; 16]));
        assert!(!reduction_tile(u64::MAX, &[0; 32], &mut [0; 68 * 65 * 16]));
    }

    #[test]
    fn average_and_filter_roundtrips_check_lengths() {
        let src = [10u8, 20, 30, 255, 30, 40, 50, 255];
        let mut out = [0u8; 4];
        assert!(averaged(2 | (1 << 31), &src, &mut out));
        assert_eq!(out, [20, 30, 40, 255]);
        let wb = id(wb_open(0, &f64_bytes(&[6500.0, 4200.0]))).unwrap();
        let mut rgba = [0u8; 8];
        assert!(filter_rgba(wb, &src, &mut rgba));
        assert!(!filter_rgba(wb, &src, &mut [0u8; 4]));
        assert!(!filter_rgba(wb, &[0u8; 5], &mut [0u8; 5]));
    }

    #[test]
    fn a_tone_curve_changes_a_row_as_it_changes_every_pixel_alone() {
        let points = [0.0f32, 0.2, 0.55, 0.8, 1.0];
        let input: Vec<u8> = points.iter().flat_map(|p| p.to_ne_bytes()).collect();
        let curve = Curve::new(points[0], points[1], points[2], points[3], points[4]);
        let tone = |c: f32| srgb_decode(curve.value(srgb_encode(c)).clamp(0.0, 1.0));
        let pixels: Vec<Ink> = (0..1000)
            .map(|i| {
                let a = [1.0, 1.0, 0.4, 0.0][i % 4];
                let [r, g, b] = [0.0, 0.31, 0.73].map(|start| (i as f32 * 0.0037 + start) % 1.1 - 0.05);
                [r * a, g * a, b * a, a]
            })
            .collect();
        for flags in 0..4 {
            let id = id(curve_open(flags, &input)).unwrap();
            let expected: Vec<u8> = pixels
                .iter()
                .flat_map(|&px| {
                    colored(px, |c| {
                        let c = if flags & 2 != 0 { to_srgb(c) } else { c };
                        let c = [tone(c[0]), tone(c[1]), tone(c[2]), 1.0];
                        if flags & 2 != 0 { to_p3(c) } else { c }
                    })
                })
                .flat_map(f32::to_ne_bytes)
                .collect();
            let row: Vec<u8> = pixels.iter().flatten().flat_map(|v| v.to_ne_bytes()).collect();
            for count in (0..40).chain([1000]) {
                let mut output = vec![7; count * 16];
                assert!(filter_row(id, &row[..count * 16], &mut output));
                assert_eq!(output, expected[..count * 16], "{flags} {count}");
            }
            assert!(!filter_row(id, &row[..32], &mut [0; 16]));
            assert!(!filter_row(id, &row[..20], &mut [0; 20]));
        }
    }
}
