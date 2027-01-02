use std::cell::Cell;

use telegram_pdf::{
    budget::{Budget, MOST_HELD, PAGE_WORK},
    jpeg::decode,
};

fn gray(side: u16, scans: usize) -> Vec<u8> {
    let [hi, lo] = side.to_be_bytes();
    let mut bytes = vec![255, 216, 255, 194, 0, 11, 8, hi, lo, hi, lo, 1, 1, 17, 0, 255, 196, 0, 20, 0, 1];
    bytes.extend([0; 16]);
    for _ in 0..scans {
        bytes.extend([255, 218, 0, 8, 1, 1, 0, 0, 0, 0]);
    }
    bytes.extend([255, 217]);
    bytes
}

#[test]
fn each_scan_costs_work_and_the_frame_releases_its_hold() {
    for scans in [1, 2, 100] {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let image = decode(&gray(8, scans), None, &mut budget).expect("DC-only image");
        assert_eq!(image.samples, [128; 64]);
        assert_eq!(budget.data(), MOST_HELD - 64);
        assert_eq!(budget.left(), PAGE_WORK - 64 - (1 << 14) - scans * 32 - 64 - 256);
        assert!(budget.hold(MOST_HELD).is_some());
    }
}

#[test]
fn pixel_work_and_held_memory_limits_apply_before_output() {
    let input = gray(8, 1);
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let hold = budget.hold(MOST_HELD - 127).expect("reserved space");
    assert!(decode(&input, None, &mut budget).is_none());
    drop(hold);
    assert!(decode(&gray(u16::MAX, 1), None, &mut budget).is_none());
    assert!(decode(&gray(0, 1), None, &mut budget).is_none());
    assert!(decode(&gray(8, 0), None, &mut budget).is_none());
    assert!(decode(&input, None, &mut Budget::new(16_800, &|| false)).is_none());
    assert!(decode(&input, None, &mut Budget::new(16_801, &|| false)).is_some());
    assert!(budget.take(MOST_HELD - 255));
    assert!(decode(&input, None, &mut budget).is_none());
}

#[test]
fn repeated_progressive_scans_observe_cancellation() {
    let checks = Cell::new(0);
    let stop = || {
        checks.set(checks.get() + 1);
        checks.get() == 3
    };
    let mut budget = Budget::new(PAGE_WORK, &stop);
    assert!(decode(&gray(2048, 2000), None, &mut budget).is_none());
    assert!(budget.stopped());
    assert_eq!(checks.get(), 3);
    assert!(budget.hold(MOST_HELD).is_some());
}

#[test]
fn invalid_code_lengths_and_missing_symbols_are_rejected() {
    let mut input = gray(8, 1);
    input[20] = 3;
    input[18] = 22;
    input.splice(37..37, [1, 2]);
    assert!(decode(&input, None, &mut Budget::new(PAGE_WORK, &|| false)).is_none());
    input[18] = 20;
    assert!(decode(&input, None, &mut Budget::new(PAGE_WORK, &|| false)).is_none());
}

#[test]
fn a_scan_without_its_end_marker_keeps_the_last_partial_row() {
    let mut input = vec![255, 216, 255, 219, 0, 67, 0];
    input.extend([1; 64]);
    input.extend([255, 192, 0, 11, 8, 0, 9, 0, 1, 1, 1, 17, 0, 255, 196, 0, 39]);
    let mut dc = [0; 18];
    dc[13] = 1;
    dc[17] = 10;
    let mut ac = [0; 19];
    ac[0] = 16;
    ac[10] = 2;
    ac[18] = 10;
    input.extend(dc);
    input.extend(ac);
    input.extend([255, 218, 0, 8, 1, 1, 0, 0, 63, 0, 0, 5, 0, 0, 128]);
    let image = decode(&input, None, &mut Budget::new(PAGE_WORK, &|| false)).unwrap();
    assert_eq!((image.samples[0], image.samples[8]), (31, 80));
}
