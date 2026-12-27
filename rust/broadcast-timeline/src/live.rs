// Ported with the Swift from hls.js v1.7.3 (src/controller/latency-controller.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

pub const PART_DURATION_MS: i64 = 1000;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Format {
    Listener,
    Unified,
}

/// The live edge: the server's time for a listener, the end of the newest part for a stream.
pub fn edge_ms(format: Format, reported_ms: i64) -> i64 {
    match format {
        Format::Listener => reported_ms,
        Format::Unified => reported_ms.saturating_add(PART_DURATION_MS),
    }
}

pub fn target_latency_ms(live_sync_duration_count: f64, stall_count: i64, live_sync_on_stall_increase: f64) -> i64 {
    let target = PART_DURATION_MS as f64;
    let base = live_sync_duration_count * target;
    let increase = stall_count.max(0) as f64 * live_sync_on_stall_increase * 1000.0;
    let increase = if target < increase { target } else { increase };
    (base + increase).round() as i64
}

pub fn live_sync_position_ms(edge_ms: i64, target_latency_ms: i64, window_ms: i64) -> i64 {
    let wanted = edge_ms.saturating_sub(target_latency_ms);
    let minimum = edge_ms.saturating_sub(window_ms);
    let maximum = edge_ms.saturating_sub(PART_DURATION_MS);
    wanted.max(minimum).min(maximum)
}

/// The start of the part that holds `position_ms`.
pub fn part_timestamp(position_ms: i64) -> i64 {
    position_ms.div_euclid(PART_DURATION_MS).saturating_mul(PART_DURATION_MS)
}
