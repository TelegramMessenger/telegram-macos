use crate::{Monitor, Rect};

const MOST_PASSES: usize = 1024;

/// The places of the list in the order of the screens: by corner and name, the primary one moved to the front.
pub(crate) fn ordered(monitors: &[Monitor]) -> Vec<usize> {
    let mut order: Vec<usize> = (0..monitors.len()).filter(|&at| !monitors[at].bounds.is_empty()).collect();
    order.sort_by_key(|&at| (monitors[at].bounds.left, monitors[at].bounds.top, monitors[at].identifier));
    let primary = order
        .iter()
        .position(|&at| monitors[at].is_primary)
        .or_else(|| order.iter().position(|&at| monitors[at].bounds.contains(0, 0)));
    if let Some(primary) = primary {
        order[..=primary].rotate_right(1);
    }
    order
}

pub(crate) fn ids(monitors: &[Monitor]) -> Vec<u32> {
    let mut order: Vec<usize> = (0..monitors.len()).collect();
    order.sort_by_key(|&at| monitors[at].identifier);
    let mut ids = vec![0; monitors.len()];
    let mut used = std::collections::HashSet::new();
    for at in order {
        let mut id = monitors[at]
            .identifier
            .bytes()
            .fold(2_166_136_261_u32, |id, byte| (id ^ u32::from(byte.to_ascii_lowercase())).wrapping_mul(16_777_619));
        while !used.insert(id) {
            id = id.wrapping_add(1);
        }
        ids[at] = id;
    }
    ids
}

/// Top-left corners in points with y down. Each monitor keeps touching the neighbor it was reached from.
pub(crate) fn origins(monitors: &[Monitor]) -> Vec<(f64, f64)> {
    let Some(primary) = monitors.first() else { return Vec::new() };
    let main = primary.bounds;
    let gap = |low: i32, high: i32| i64::from(low) - i64::from(high);
    let distance = |at: usize| {
        let rect = monitors[at].bounds;
        let across = gap(main.left, rect.right).max(gap(rect.left, main.right)).max(0);
        let down = gap(main.top, rect.bottom).max(gap(rect.top, main.bottom)).max(0);
        (across as f64).hypot(down as f64)
    };
    let mut origins = vec![(0.0, 0.0); monitors.len()];
    let mut pending: Vec<bool> = (0..monitors.len()).map(|at| at > 0).collect();
    let mut reached = vec![0];
    let mut corners: Vec<(usize, (f64, f64))> = Vec::new();
    let mut next = 0;
    while next < monitors.len() {
        if next == reached.len() {
            let mut seed: Option<(f64, usize)> = None;
            for at in (0..monitors.len()).filter(|&at| pending[at]) {
                let distance = distance(at);
                if seed.is_none_or(|(least, _)| distance < least) {
                    seed = Some((distance, at));
                }
            }
            if let Some((_, seed)) = seed {
                let (monitor, rect) = (&monitors[seed], monitors[seed].bounds);
                let anchor = |start: i32, end: i32, base: i32| {
                    if end <= base {
                        gap(end, base) as f64 / primary.scale - gap(end, start) as f64 / monitor.scale
                    } else {
                        gap(start, base) as f64 / primary.scale
                    }
                };
                origins[seed] = (anchor(rect.left, rect.right, main.left), anchor(rect.top, rect.bottom, main.top));
                pending[seed] = false;
                reached.push(seed);
            }
        }
        let Some(&parent) = reached.get(next) else { break };
        next += 1;
        let origin = origins[parent];
        for child in 0..monitors.len() {
            if !pending[child] {
                continue;
            }
            let Some(offset) = offset(&monitors[child], &monitors[parent]) else { continue };
            let position = (origin.0 + offset.0, origin.1 + offset.1);
            let contact = monitors[parent].bounds.intersection(monitors[child].bounds);
            if contact.width() == 0 && contact.height() == 0 {
                corners.push((child, position));
                continue;
            }
            origins[child] = position;
            pending[child] = false;
            reached.push(child);
        }
        if next == reached.len()
            && let Some(&(child, position)) = corners.iter().find(|&&(child, _)| pending[child])
        {
            origins[child] = position;
            pending[child] = false;
            reached.push(child);
        }
    }
    origins
}

/// Pushes apart the frames that overlap in points although their monitors don't, and puts the first at zero.
pub(crate) fn separated(origins: &[(f64, f64)], monitors: &[Monitor]) -> Option<Vec<(f64, f64)>> {
    let size = |monitor: &Monitor| {
        (monitor.bounds.width() as f64 / monitor.scale, monitor.bounds.height() as f64 / monitor.scale)
    };
    let sizes: Vec<(f64, f64)> = monitors.iter().map(size).collect();
    let mut frames = origins.to_vec();
    let mut is_moving = true;
    let mut passes = 0;
    while is_moving {
        passes += 1;
        if passes > MOST_PASSES {
            return None;
        }
        is_moving = false;
        for (a, first) in monitors.iter().enumerate() {
            for (b, second) in monitors.iter().enumerate() {
                let right = frames[a].0 + sizes[a].0 - frames[b].0;
                let down = frames[a].1 + sizes[a].1 - frames[b].1;
                let is_right = first.bounds.right <= second.bounds.left;
                let is_below = first.bounds.bottom <= second.bounds.top;
                let overlap = right
                    .min(down)
                    .min(frames[b].0 + sizes[b].0 - frames[a].0)
                    .min(frames[b].1 + sizes[b].1 - frames[a].1);
                if !(is_right || is_below) || overlap <= 0.01 {
                    continue;
                }
                if is_right && (!is_below || right <= down) {
                    frames[b].0 = frames[a].0 + sizes[a].0;
                } else {
                    frames[b].1 = frames[a].1 + sizes[a].1;
                }
                is_moving = true;
            }
        }
    }
    let first = frames.first().copied().unwrap_or_default();
    Some(frames.iter().map(|frame| (frame.0 - first.0, frame.1 - first.1)).collect())
}

fn offset(child: &Monitor, parent: &Monitor) -> Option<(f64, f64)> {
    let (a, b): (Rect, Rect) = (parent.bounds, child.bounds);
    let along = |from: i32, to: i32| {
        let distance = i64::from(to) - i64::from(from);
        distance as f64 / if distance < 0 { child.scale } else { parent.scale }
    };
    if a.top <= b.bottom && b.top <= a.bottom {
        if b.left == a.right {
            return Some((a.width() as f64 / parent.scale, along(a.top, b.top)));
        }
        if b.right == a.left {
            return Some((-(b.width() as f64) / child.scale, along(a.top, b.top)));
        }
    }
    if a.left <= b.right && b.left <= a.right {
        if b.top == a.bottom {
            return Some((along(a.left, b.left), a.height() as f64 / parent.scale));
        }
        if b.bottom == a.top {
            return Some((along(a.left, b.left), -(b.height() as f64) / child.scale));
        }
    }
    None
}
