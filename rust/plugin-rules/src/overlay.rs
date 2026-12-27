pub fn valid_target(raw: &str) -> bool {
    if matches!(raw, "window" | "chat" | "chatList" | "leftColumn" | "rightColumn" | "profile") {
        return true;
    }
    let Some(id) = raw.strip_prefix("screen:") else { return false };
    (1..=100).contains(&id.len())
        && id.as_bytes()[0].is_ascii_lowercase()
        && !id.ends_with('.')
        && id.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

pub struct Node<'a> {
    pub wrapper_children: Option<&'a [i32]>,
}

pub fn roots(nodes: &[Node<'_>], root: i32) -> Vec<usize> {
    let mut pending = vec![root];
    let mut visited = vec![false; nodes.len()];
    let mut result = Vec::new();
    while let Some(index) = pending.pop() {
        let i = index as usize;
        if i >= nodes.len() || visited[i] {
            break;
        }
        visited[i] = true;
        result.push(i);
        if let Some(children) = nodes[i].wrapper_children {
            pending.extend_from_slice(children);
        }
    }
    result
}

fn symbol(name: &str) -> bool {
    matches!(
        name,
        "snowflake"
            | "sparkle"
            | "sparkles"
            | "star"
            | "star.fill"
            | "heart"
            | "heart.fill"
            | "circle"
            | "circle.fill"
            | "leaf"
            | "leaf.fill"
            | "drop"
            | "drop.fill"
            | "cloud.fill"
            | "bolt.fill"
            | "flame.fill"
            | "moon.fill"
            | "sun.max.fill"
            | "music.note"
            | "music.quarternote.3"
            | "gift.fill"
            | "balloon.fill"
            | "seal.fill"
            | "suit.heart.fill"
            | "diamond.fill"
    )
}

pub type Fields<'a> = &'a [(&'a str, Value<'a>)];

pub enum Value<'a> {
    Number(f64),
    Text(&'a str, Option<f64>),
    Record,
    Cells(&'a [Option<Fields<'a>>]),
    Other,
}

pub struct Emitter<'a> {
    pub fields: Option<Fields<'a>>,
    pub particle_image: Option<Option<&'a str>>,
    pub repeated: bool,
}

#[derive(Debug, PartialEq)]
pub enum Refusal<'a> {
    Literal,
    Image,
    Cells,
    Cell,
    Symbol,
    Text(&'a str),
    Number(&'a str, u16),
    Unsupported(&'a str),
    Malformed,
    Emitters,
    Particles(u32),
    Shaders,
    Scenes,
    Repeated,
}

#[derive(Clone, Copy)]
struct Rates {
    birth: f64,
    lifetime: f64,
    range: f64,
}

pub fn load<'a>(fields: Fields<'a>) -> Result<f64, Refusal<'a>> {
    options(fields, None)
}

fn options<'a>(fields: Fields<'a>, inherited: Option<Rates>) -> Result<f64, Refusal<'a>> {
    let mut rates = inherited.unwrap_or(Rates { birth: 10., lifetime: 2., range: 0. });
    let mut cells = None;
    for (i, &(key, ref value)) in fields.iter().enumerate() {
        if !key.is_ascii() || fields[..i].iter().any(|&(k, _)| k == key) {
            return Err(Refusal::Malformed);
        }
        match key {
            "cells" => match value {
                Value::Cells(list) if inherited.is_none() && (1..=4).contains(&list.len()) => cells = Some(*list),
                _ => return Err(Refusal::Cells),
            },
            "image" => {
                if !matches!(value, Value::Text(name, _) if symbol(name)) {
                    return Err(Refusal::Symbol);
                }
            }
            "color" | "shape" | "mode" | "renderMode" => {
                if !matches!(value, Value::Text(..) | Value::Record) {
                    return Err(Refusal::Text(key));
                }
            }
            _ => {
                let max = match key {
                    "birthRate" => 60,
                    "lifetime" => 12,
                    "lifetimeRange" | "scale" | "scaleRange" => 4,
                    "size" => 48,
                    "velocity" | "velocityRange" | "direction" | "emissionRange" | "spin" | "spinRange"
                    | "scaleSpeed" | "alphaSpeed" | "alphaRange" | "xAcceleration" | "yAcceleration" | "colorRange"
                    | "x" | "y" | "width" | "height" => 1000,
                    _ => return Err(Refusal::Unsupported(key)),
                };
                let n = match value {
                    Value::Number(n) | Value::Text(_, Some(n)) if n.abs() <= f64::from(max) => *n,
                    _ => return Err(Refusal::Number(key, max)),
                };
                match key {
                    "birthRate" => rates.birth = n,
                    "lifetime" => rates.lifetime = n,
                    "lifetimeRange" => rates.range = n,
                    _ => {}
                }
            }
        }
    }
    if let Some(cells) = cells {
        let mut total = 0.;
        for cell in cells {
            total += options(cell.ok_or(Refusal::Cell)?, Some(rates))?;
        }
        Ok(total)
    } else {
        let birth = if rates.birth < 0. { 0. } else { rates.birth };
        Ok(birth * (rates.lifetime + rates.range.max(0.)).max(0.01))
    }
}

pub fn validate<'a>(emitters: &[Emitter<'a>], shaders: usize, scenes: usize) -> Result<(), Refusal<'a>> {
    let mut live = 0.;
    for emitter in emitters {
        let fields = emitter.fields.ok_or(Refusal::Literal)?;
        if let Some(image) = emitter.particle_image
            && !image.is_some_and(|s| s.is_empty() || symbol(s))
        {
            return Err(Refusal::Image);
        }
        live += load(fields)?;
    }
    if emitters.len() > 4 {
        Err(Refusal::Emitters)
    } else if live > 500. {
        Err(Refusal::Particles(live.round() as u32))
    } else if shaders > 2 {
        Err(Refusal::Shaders)
    } else if scenes > 1 {
        Err(Refusal::Scenes)
    } else if emitters.iter().any(|e| e.repeated) {
        Err(Refusal::Repeated)
    } else {
        Ok(())
    }
}
