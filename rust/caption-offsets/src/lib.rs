#![forbid(unsafe_code)]

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Item {
    pub start: i64,
    pub end: i64,
    pub emoji: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Plan {
    pub start: i64,
    pub end: i64,
    pub selected: bool,
    pub replacement: bool,
}

#[derive(Clone, Copy)]
struct Change {
    start: i64,
    end: i64,
    delta: i64,
}

pub fn offsets(length: i64, items: &[Item]) -> Option<Vec<Plan>> {
    if !(0..=i32::MAX as i64).contains(&length) || items.len() > 1 << 20
        || !items.windows(2).all(|p| p[0].start >= p[1].start)
        || items.iter().any(|i| i.start > i.end) {
        return None;
    }
    let mut changes = Vec::<Change>::new();
    let mut selected = vec![false; items.len()];
    for (index, item) in items.iter().enumerate().rev() {
        let last = changes.last();
        if item.emoji && item.start >= last.map_or(0, |c| c.end)
            && item.end <= length && item.start < item.end {
            let delta = last.map_or(0, |c| c.delta) + 2 - (item.end - item.start);
            changes.push(Change { start: item.start, end: item.end, delta });
            selected[index] = true;
        }
    }
    if changes.is_empty() {
        return Some(items.iter().map(|item| Plan {
            start: item.start.clamp(0, length), end: item.end.clamp(0, length),
            selected: false, replacement: false,
        }).collect());
    }
    let mapped = |offset: i64, i: usize| {
        let pos = offset.clamp(0, length);
        let Some(last) = i.checked_sub(1).map(|p| changes[p]) else { return pos; };
        if offset < last.end {
            pos + i.checked_sub(2).map_or(0, |p| changes[p].delta) + last.start - offset
        } else {
            pos + last.delta
        }
    };
    let mut i = changes.len();
    Some(items.iter().zip(selected).map(|(item, selected)| {
        while i > 0 && changes[i - 1].start >= item.start { i -= 1; }
        let replacement = item.emoji && changes.get(i).is_some_and(|c| c.start == item.start && c.end == item.end);
        let end_i = if changes.get(i).is_some_and(|c| c.start < item.end) {
            i + 1 + changes[i + 1..].partition_point(|c| c.start < item.end)
        } else { i };
        Plan { start: mapped(item.start, i), end: mapped(item.end, end_i), selected, replacement }
    }).collect())
}
