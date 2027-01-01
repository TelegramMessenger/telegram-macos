use super::cases::{Case, Kind};
use telegram_svg::{Command, Error, Picture, Playback, is_acceptable, layout_of_slots, prepare, prepared_size};

pub fn answer(case: &Case) -> Vec<u8> {
    match case.kind {
        Kind::Text => of_text(case),
        Kind::Prepared => of_prepared(&case.data),
    }
}

fn status<T>(result: &Result<T, Error>, limit: Option<usize>) -> u8 {
    match result {
        Ok(_) => 1,
        Err(Error::MemoryLimit) if limit.is_some() => 2,
        Err(_) => 0,
    }
}

fn of_text(case: &Case) -> Vec<u8> {
    let data = &case.data;
    let limit = (case.limit > 0).then_some(case.limit as usize);
    let mut result = vec![is_acceptable(data, false) as u8, is_acceptable(data, true) as u8];
    let prepared = prepare(data, limit);
    result.push(status(&prepared, limit));
    plain(&prepared.unwrap_or_default(), &mut result);
    let picture = Picture::read_without_slots(data, limit);
    result.push(status(&picture, limit));
    if let Ok(picture) = picture {
        draw(&picture, &mut result);
    }
    let layout = layout_of_slots(data, case.size[0], case.size[1], limit);
    result.push(status(&layout, limit));
    if let Ok(layout) = layout {
        put([layout.scale, layout.x, layout.y], &mut result);
        for slot in layout.slots {
            put([slot.x, slot.y, slot.width, slot.height], &mut result);
        }
    }
    result
}

fn put<const COUNT: usize>(values: [f64; COUNT], result: &mut Vec<u8>) {
    result.extend(values.iter().flat_map(|value| if value.is_nan() { f64::NAN } else { *value }.to_le_bytes()));
}

fn floats(values: &[f32], result: &mut Vec<u8>) {
    result.extend(values.iter().flat_map(|value| if value.is_nan() { f32::NAN } else { *value }.to_le_bytes()));
}

fn plain(prepared: &[u8], result: &mut Vec<u8>) {
    let (size, mut rest) = prepared.split_at(prepared.len().min(8));
    result.extend(size);
    while let Some(&command) = rest.first() {
        let (before, count, after) = match command {
            1 => (2, 0, 0),
            2 => (2, 2, 2),
            4 | 5 => (1, 2, 0),
            6 => (1, 6, 0),
            _ => (1, 0, 0),
        };
        let (part, next) = rest.split_at(before + count * 4 + after);
        let (values, _) = part[before..].as_chunks::<4>();
        result.extend(&part[..before]);
        floats(&values[..count].iter().copied().map(f32::from_le_bytes).collect::<Vec<_>>(), result);
        result.extend(&part[part.len() - after..]);
        rest = next;
    }
}

fn draw(picture: &Picture, result: &mut Vec<u8>) {
    put([picture.width.into(), picture.height.into()], result);
    for slot in &picture.slots {
        put([slot.x, slot.y, slot.width, slot.height], result);
    }
    for shape in &picture.shapes {
        let paths = &picture.paths[shape.paths.clone()];
        result.extend([shape.has_fill, shape.has_stroke, shape.is_even_odd].map(u8::from));
        result.extend([shape.cap, shape.join, paths.len() as u8]);
        floats(&[shape.fill_opacity, shape.stroke_width, shape.miter_limit], result);
        for path in paths {
            result.push(path.is_closed.into());
            floats(&picture.points[path.points.clone()], result);
        }
    }
}

fn of_prepared(data: &[u8]) -> Vec<u8> {
    let mut result = vec![prepared_size(data).is_some() as u8];
    let Some(mut playback) = Playback::new(data) else {
        return result;
    };
    put([playback.width.into(), playback.height.into()], &mut result);
    let mut write = |command: u8, values: &[f32]| {
        result.push(command);
        floats(values, &mut result);
    };
    for command in playback.by_ref() {
        match command {
            Command::FillStyle(opacity) => write(1, &[opacity.into()]),
            Command::StrokeStyle { opacity, miter_limit, width, cap, join } => {
                write(2, &[opacity.into(), miter_limit, width, cap.into(), join.into()]);
            }
            Command::BeginPath => write(3, &[]),
            Command::Move(point) => write(4, &point),
            Command::Line(point) => write(5, &point),
            Command::Curve(curve) => write(6, &curve),
            Command::Close => write(7, &[]),
            Command::EvenOddFill => write(8, &[]),
            Command::Fill => write(9, &[]),
            Command::Stroke => write(10, &[]),
        }
    }
    result.push(playback.is_at_end().into());
    result
}
