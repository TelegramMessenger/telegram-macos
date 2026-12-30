#![forbid(unsafe_code)]

pub const READY: u8 = 0;
pub const CREATE: u8 = 1;
pub const LATER: u8 = 2;
pub const BACKGROUND: u8 = 3;

pub const ROW_READY: u8 = 1;
pub const ROW_NO_IDENTITY: u8 = 2;
pub const ROW_PRIORITY: u8 = 4;

const FIRST_WINDOW: usize = 15;
const SMALL_CHANGE: usize = 12;
const BATCH: usize = 60;
const KEPT: u64 = 1 << 63;

pub fn prepare(
    flags: &[u8],
    anchor: usize,
    windowed: bool,
    switching: bool,
    restores_all: bool,
    output: &mut [u8],
) -> bool {
    if output.len() != flags.len()
        || anchor > flags.len()
        || (!flags.is_empty() && anchor == flags.len())
        || flags.iter().any(|flag| flag & !(ROW_READY | ROW_NO_IDENTITY | ROW_PRIORITY) != 0)
    {
        return false;
    }
    let urgent = windowed || switching;
    let start = if windowed { anchor.saturating_sub(3) } else { 0 };
    let end = if windowed {
        start.saturating_add(FIRST_WINDOW)
    } else {
        0
    };
    let mut changed = 0usize;
    for (index, (&flag, state)) in flags.iter().zip(output.iter_mut()).enumerate() {
        if flag & ROW_READY != 0 {
            *state = READY;
        } else {
            changed += 1;
            *state = if switching
                || flag & (ROW_NO_IDENTITY | ROW_PRIORITY) != 0
                || (start..end).contains(&index)
            {
                CREATE
            } else if restores_all {
                BACKGROUND
            } else {
                LATER
            };
        }
    }
    if restores_all || urgent {
        return true;
    }
    if changed <= SMALL_CHANGE {
        for state in output {
            if *state == LATER {
                *state = BACKGROUND;
            }
        }
        return true;
    }

    let mut left = anchor;
    let mut right = anchor;
    for _ in 0..BATCH {
        while left > 0 && output[left - 1] != LATER {
            left -= 1;
        }
        while right < output.len() && output[right] != LATER {
            right += 1;
        }
        if left == 0 && right == output.len() {
            break;
        }
        if left > 0
            && (right == output.len() || anchor - (left - 1) <= right - anchor)
        {
            left -= 1;
            output[left] = BACKGROUND;
        } else {
            output[right] = BACKGROUND;
            right += 1;
        }
    }
    true
}

pub fn cache_stamp(stamp: u64, kept: bool) -> Option<u64> {
    (stamp < KEPT).then_some(stamp | if kept { KEPT } else { 0 })
}

pub fn eviction_indices(
    entries: &[u64],
    cache_limit: usize,
    kept_count: usize,
    output: &mut [usize],
) -> Option<usize> {
    let excess = entries.len().saturating_sub(cache_limit.max(kept_count));
    if excess == 0 {
        return Some(0);
    }
    if excess == 1 {
        return evict_one(entries, output);
    }
    evict_many(entries, excess, output)
}

#[inline(never)]
fn evict_many(entries: &[u64], excess: usize, output: &mut [usize]) -> Option<usize> {
    let mut candidates: Vec<_> = entries
        .iter()
        .enumerate()
        .filter_map(|(index, &stamp)| (stamp & KEPT == 0).then_some((stamp, index)))
        .collect();
    let count = excess.min(candidates.len());
    if output.len() < count {
        return None;
    }
    if count < candidates.len() {
        candidates.select_nth_unstable(count);
        candidates.truncate(count);
    }
    candidates.sort_unstable();
    for (to, (_, index)) in output.iter_mut().zip(candidates) {
        *to = index;
    }
    Some(count)
}

#[inline(never)]
fn evict_one(entries: &[u64], output: &mut [usize]) -> Option<usize> {
    let oldest = entries
        .iter()
        .enumerate()
        .filter_map(|(index, &stamp)| (stamp & KEPT == 0).then_some((stamp, index)))
        .min();
    if let Some((_, index)) = oldest {
        *output.first_mut()? = index;
        return Some(1);
    }
    Some(0)
}
