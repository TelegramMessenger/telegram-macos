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
    let mapped = |offset: i64| {
        let pos = offset.clamp(0, length);
        let i = changes.partition_point(|c| c.start < offset);
        let Some(last) = i.checked_sub(1).map(|p| changes[p]) else { return pos; };
        if offset < last.end {
            pos + i.checked_sub(2).map_or(0, |p| changes[p].delta) + last.start - offset
        } else {
            pos + last.delta
        }
    };
    Some(items.iter().zip(selected).map(|(item, selected)| {
        let i = changes.partition_point(|c| c.start < item.start);
        let replacement = item.emoji && changes.get(i).is_some_and(|c| c.start == item.start && c.end == item.end);
        Plan { start: mapped(item.start), end: mapped(item.end), selected, replacement }
    }).collect())
}
