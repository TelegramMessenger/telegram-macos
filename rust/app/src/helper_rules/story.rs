#![forbid(unsafe_code)]

#[cfg(test)]
mod tests;

fn lower(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn upper(a: f64, b: f64) -> f64 {
    if b > a { b } else { a }
}

fn origin(x: f64, space: f64) -> f64 {
    lower(upper(lower(0., space), x), upper(0., space))
}

fn crop(w: f64, h: f64, zoom: f64, x: f64, y: f64, landscape: bool) -> [f64; 4] {
    let width = if landscape { w } else { lower(w, h * 0.5625) } / zoom;
    let height = width / 0.5625;
    [
        origin((w - width) / 2. + x * width, w - width),
        origin((h - height) / 2. + y * height, h - height),
        width,
        height,
    ]
}

fn reframe([w, h, z, x, y, landscape, dx, dy, scale, ax, ay]: [f64; 11]) -> [f64; 3] {
    let [left, top, width, height] = crop(w, h, z, x, y, landscape != 0.);
    let zoom = lower(4., upper(1., z * scale));
    let axis = |start: f64, old: f64, size: f64, anchor: f64, delta: f64| {
        let new = old * z / zoom;
        let start = origin(start + anchor * (old - new) - delta * new, size - new);
        (start - (size - new) / 2.) / new
    };
    [
        zoom,
        axis(left, width, w, ax, dx),
        axis(top, height, h, ay, dy),
    ]
}

fn gates(flags: &[u8]) -> Option<Vec<u8>> {
    let [
        busy,
        note,
        closing,
        sharing,
        adjustments,
        sound,
        canvas,
        collage,
        editor,
        inset,
        enhancing,
        framing,
        caption,
        confirming,
    ] = *flags
    else {
        return None;
    };
    if flags.iter().any(|&v| v > 1) {
        return None;
    }
    let edit = busy | note == 0;
    let selection = edit && closing | sharing | adjustments | sound | canvas | collage == 0;
    let frame = editor == 1 && selection && inset | enhancing | framing == 0;
    let play = busy | closing | sharing | canvas | adjustments | enhancing | framing | inset == 0;
    let mention =
        caption & editor == 1 && adjustments | sharing | closing | confirming | canvas == 0;
    Some(
        [edit, selection, frame, play, mention]
            .map(u8::from)
            .to_vec(),
    )
}

fn tile([w, h, vw, vh, z, x, y, dx, dy, scale, ax, ay]: [f64; 12]) -> [f64; 3] {
    if !(w > 0. && h > 0. && vw > 0. && vh > 0.) {
        return [1., 0., 0.];
    }
    let constrain = |zoom: f64, x: f64, y: f64| {
        let zoom = if zoom.is_finite() {
            zoom.clamp(1., 4.)
        } else {
            1.
        };
        let scale = upper(vw / w, vh / h) * zoom;
        let bounded = |value: f64, ratio: f64| {
            let limit = upper(0., (ratio - 1.) / 2.);
            if value.is_finite() {
                lower(limit, upper(-limit, value))
            } else {
                0.
            }
        };
        [zoom, bounded(x, w * scale / vw), bounded(y, h * scale / vh)]
    };
    let [old, x, y] = constrain(z, x, y);
    let zoom = lower(4., upper(1., old * scale));
    let factor = zoom / old;
    constrain(
        zoom,
        ax + (x - ax) * factor + dx,
        ay + (y - ay) * factor + dy,
    )
}

fn inset([w, h, x, y, fraction, constrained]: [f64; 6]) -> [f64; 3] {
    if !(w > 0. && h > 0.) {
        return [0.; 3];
    }
    let fraction = if fraction.is_finite() { fraction } else { 0.3 };
    let width = w * if constrained == 1. {
        fraction.clamp(0.15, 0.65)
    } else {
        upper(0., fraction)
    };
    let side = if constrained == 1. {
        lower(h, width)
    } else {
        width
    };
    let place = |ratio: f64, fallback: f64, size: f64| {
        let origin = (if ratio.is_finite() { ratio } else { fallback }) * size - side / 2.;
        if constrained == 1. {
            lower(size - side, upper(0., origin))
        } else {
            origin
        }
    };
    [place(x, 0.805, w), place(y, 0.204375, h), side]
}

fn cube<const N: usize>(tables: [[f32; N]; 3], out: &mut Vec<u8>) {
    out.reserve(N * N * N * 16);
    for blue in tables[2] {
        for green in tables[1] {
            for red in tables[0] {
                for channel in [red, green, blue, 1.] {
                    out.extend(channel.to_le_bytes());
                }
            }
        }
    }
}

fn tint(channel: f64, color: f64, intensity: f64, shift: u32, highlights: bool) -> f64 {
    if color < 0. || !(intensity > 0.) {
        return channel;
    }
    let component = f64::from(((color as u32 >> shift) & 255) as u8) / 255.;
    let (value, weight) = if highlights {
        (1. - channel, 1. - component)
    } else {
        (channel, component)
    };
    let raised = ((-0.003671 * value + 0.3842) * value + 0.3764) * value + 0.2515;
    let tinted = (value + (raised - value) * weight * intensity.min(1.) * 2.).clamp(0., 1.);
    if highlights { 1. - tinted } else { tinted }
}

fn cubes(values: &[f64]) -> Option<Vec<u8>> {
    let (curves, tints) = values.split_at_checked(15)?;
    let &[dark, di, light, li] = tints else {
        return None;
    };
    let rgb = curves
        .chunks_exact(5)
        .any(|p| p != [0., 0.25, 0.5, 0.75, 1.]);
    let toned = (dark >= 0. && di > 0.) || (light >= 0. && li > 0.);
    let mut result = vec![u8::from(rgb), u8::from(toned)];
    if rgb {
        cube::<16>(
            std::array::from_fn(|c| {
                let points = &curves[c * 5..][..5];
                std::array::from_fn(|i| {
                    let coordinate = i as f64 / 15. * 4.;
                    let lo = (coordinate as usize).min(3);
                    (points[lo] + (points[lo + 1] - points[lo]) * (coordinate - lo as f64)) as f32
                })
            }),
            &mut result,
        );
    }
    if toned {
        cube::<16>(
            [16, 8, 0].map(|shift| {
                std::array::from_fn(|i| {
                    let shaded = tint(i as f64 / 15., dark, di, shift, false);
                    tint(shaded, light, li, shift, true) as f32
                })
            }),
            &mut result,
        );
    }
    Some(result)
}

fn numbers(op: u8, values: &[f64]) -> Option<Vec<f64>> {
    Some(match (op, values) {
        (1, &[duration, start, end]) => {
            let available = if duration.is_finite() {
                upper(0., duration)
            } else {
                0.
            };
            let from = lower(upper(0., start), upper(0., available - 0.01));
            let to = upper(
                lower(available, from + 0.01),
                lower(lower(available, from + 60.), end),
            );
            vec![from, to]
        }
        (2, _) => reframe(values.try_into().ok()?).to_vec(),
        (3, _) => tile(values.try_into().ok()?).to_vec(),
        (4, &[start, lo, hi, delta, left, right]) => vec![lower(
            upper(left, right - (hi - lo)),
            upper(left, start + delta),
        )],
        (5, &[start, end, lo, hi]) => {
            let from = upper(lo, start);
            let to = lower(hi, end);
            if to > from { vec![from, to] } else { vec![] }
        }
        (6, &[a, b, start, end]) => {
            let mut out = Vec::new();
            for (lo, hi, show) in [(start, a, 0.), (a, b, 1.), (b, end, 0.)] {
                if hi > lo {
                    out.extend([lo, hi, show]);
                }
            }
            out
        }
        (7, &[start, lo, hi, duration]) => {
            let from = lower(duration, upper(0., lo));
            let to = lower(duration, upper(from, hi));
            if start.is_finite() && start >= 0. && to > from {
                vec![from, to]
            } else {
                vec![]
            }
        }
        (8, &[start, lo, hi, left, right, source]) => {
            let from = upper(left, start);
            let to = lower(right, start + (hi - lo));
            if to > from {
                vec![source + lo + from - start, to - from, from - left]
            } else {
                vec![]
            }
        }
        (9, &[cx, cy, fraction, x, y]) => {
            let [left, top, size] = inset([9., 16., cx, cy, fraction, 1.]);
            vec![f64::from(
                (x * 9. - (left + size / 2.)).hypot(y * 16. - (top + size / 2.)) <= size / 2.,
            )]
        }
        (11, _) => inset(values.try_into().ok()?).to_vec(),
        _ => return None,
    })
}

pub(super) fn answer(input: &[u8]) -> Option<Vec<u8>> {
    let (&op, body) = input.split_first()?;
    if op == 0 {
        return gates(body);
    }
    if body.len() > 19 * 8 || body.len() % 8 != 0 {
        return None;
    }
    let mut values = [0.; 19];
    for (slot, word) in values.iter_mut().zip(body.chunks_exact(8)) {
        *slot = f64::from_le_bytes(word.try_into().ok()?);
    }
    let values = &values[..body.len() / 8];
    if op == 10 {
        return cubes(values);
    }
    Some(
        numbers(op, values)?
            .into_iter()
            .flat_map(f64::to_le_bytes)
            .collect(),
    )
}
