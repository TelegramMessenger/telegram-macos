#![forbid(unsafe_code)]

pub mod decoded;
pub mod pcm;
pub mod player;

const GAP: f64 = 0.5;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Part {
    pub start: f64,
    pub clipped_start: Option<f64>,
    pub end: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Selected {
    /// The place of the part in the list of the call that made the choice. A previous choice that still holds is
    /// returned unchanged, also when the list has changed since: the caller keeps the files of that list with it.
    pub index: usize,
    pub clipped_start: Option<f64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Selection {
    pub parts: Vec<Selected>,
    /// The end of the last chosen part, so that nothing has to be looked up in a list that may have changed.
    pub end: Option<f64>,
    pub is_playing: bool,
    pub valid_from: f64,
    pub valid_until: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Buffer {
    pub duration: f64,
    pub end: Option<f64>,
}

fn larger(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

fn smaller(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

/// The order of the parts by their start, or `None` when a start is not a number.
pub fn order(parts: &[Part]) -> Option<Vec<usize>> {
    if parts.iter().any(|part| part.start.is_nan()) {
        return None;
    }
    let mut order: Vec<usize> = (0..parts.len()).collect();
    if parts.windows(2).any(|pair| pair[1].start < pair[0].start) {
        order.sort_by(|&a, &b| parts[a].start.partial_cmp(&parts[b].start).unwrap_or(std::cmp::Ordering::Equal));
    }
    Some(order)
}

#[inline(never)]
fn skip_expired_blocks(mut parts: &[Part], timestamp: f64) -> &[Part] {
    while let Some((group, rest)) = parts.split_first_chunk::<16>() {
        if group.iter().fold(false, |any, part| any | (timestamp < part.end + GAP)) {
            break;
        }
        parts = rest;
    }
    parts
}

#[inline]
pub fn playback_parts(parts: &[Part], timestamp: f64, is_playing: bool, previous: Option<&Selection>) -> Selection {
    if let Some(previous) = previous
        && previous.is_playing == is_playing
        && timestamp >= previous.valid_from
        && timestamp < previous.valid_until
    {
        return previous.clone();
    }
    if parts.len() < 32 {
        return select_parts(parts, timestamp, is_playing, 0);
    }
    let pending = skip_expired_blocks(parts, timestamp);
    select_parts(pending, timestamp, is_playing, parts.len() - pending.len())
}

fn select_parts(parts: &[Part], timestamp: f64, is_playing: bool, skipped: usize) -> Selection {
    let mut selected: Vec<Selected> = Vec::new();
    let mut valid_until = f64::INFINITY;
    let mut end: Option<f64> = None;
    let mut earliest_start = 0.0;
    for (offset, part) in parts.iter().enumerate() {
        let start = larger(earliest_start, part.start);
        if !(start < part.end && timestamp < part.end + GAP) {
            continue;
        }
        let is_ahead = timestamp < start - GAP;
        if is_ahead {
            valid_until = smaller(valid_until, start - GAP);
            let follows = end.is_some_and(|last| start <= last + GAP);
            if !(is_playing && follows) {
                break;
            }
        }
        valid_until = smaller(valid_until, part.end + GAP);
        let clipped = (start != part.start).then_some(start);
        // Swift keeps the part itself when the two are equal, so its own zero keeps its sign.
        let clipped_start = if clipped == part.clipped_start { part.clipped_start } else { clipped };
        selected.push(Selected { index: skipped + offset, clipped_start });
        end = Some(part.end);
        if is_ahead {
            break;
        }
        earliest_start = part.end;
    }
    Selection { parts: selected, end, is_playing, valid_from: timestamp, valid_until }
}

/// What is left of a selection while the player waits for the picture at `target`.
pub fn for_seek(selection: Selection, target: f64, duration: f64) -> Selection {
    match selection.end {
        Some(end) if end <= target && end < duration - GAP => {
            Selection { parts: Vec::new(), end: None, valid_from: target, ..selection }
        }
        _ => selection,
    }
}

#[inline]
pub fn playable_buffer(parts: &[Part], timestamp: f64) -> Buffer {
    if parts.len() < 32 {
        return measure_buffer(parts, timestamp);
    }
    measure_buffer(skip_expired_blocks(parts, timestamp), timestamp)
}

fn measure_buffer(parts: &[Part], timestamp: f64) -> Buffer {
    let mut duration = 0.0;
    let mut end: Option<f64> = None;
    for part in parts {
        if !(part.start < part.end && timestamp < part.end + GAP) {
            continue;
        }
        match end {
            Some(last) if last > timestamp => {
                if part.start > last + GAP {
                    break;
                }
                if part.end <= last {
                    continue;
                }
                duration += part.end - larger(last, part.start);
            }
            _ => {
                if part.start > timestamp + GAP {
                    break;
                }
                if part.end <= end.unwrap_or(0.0) {
                    continue;
                }
                duration = larger(0.0, part.end - larger(timestamp, part.start));
            }
        }
        end = Some(part.end);
    }
    Buffer { duration, end }
}

/// `now` is read only when the answer depends on the clock, as in the app.
pub fn should_buffer(
    playable_duration: f64,
    minimum_playable_duration: f64,
    has_started_since_seek: bool,
    start_not_before: Option<f64>,
    now: impl FnOnce() -> f64,
) -> bool {
    if playable_duration < minimum_playable_duration {
        return true;
    }
    match start_not_before {
        Some(start) if !has_started_since_seek => now() < start,
        _ => false,
    }
}
