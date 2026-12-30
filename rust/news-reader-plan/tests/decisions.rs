use telegram_news_reader_plan::*;

#[test]
fn invalid_inputs_leave_output_unchanged() {
    let mut out = [99; 2];
    assert!(!prepare(&[0, 8], 0, false, false, false, &mut out));
    assert_eq!(out, [99; 2]);
    assert!(!prepare(&[0, 0], 2, false, false, false, &mut out));
    assert!(!prepare(&[0], 0, false, false, false, &mut out));
    assert_eq!(out, [99; 2]);
    assert!(prepare(&[], 0, false, false, false, &mut []));
}

#[test]
fn urgent_window_and_restore_precedence() {
    let mut out = [0; 25];
    let mut flags = [0; 25];
    flags[10] = ROW_READY;
    flags[24] = ROW_NO_IDENTITY;
    assert!(prepare(&flags, 7, true, false, false, &mut out));
    assert_eq!(out[3], LATER);
    assert_eq!(out[4], CREATE);
    assert_eq!(out[10], READY);
    assert_eq!(out[18], CREATE);
    assert_eq!(out[19], LATER);
    assert_eq!(out[24], CREATE);
    assert!(prepare(&flags, 7, true, false, true, &mut out));
    assert_eq!(out[3], BACKGROUND);
    assert_eq!(out[19], BACKGROUND);
    assert!(prepare(&flags, 7, false, true, true, &mut out));
    assert!(out.iter().all(|&state| state == CREATE || state == READY));
}

#[test]
fn small_change_and_stable_nearest_order() {
    let mut out = [READY; 121];
    let mut flags = [ROW_READY; 121];
    flags[..12].fill(0);
    assert!(prepare(&flags, 60, false, false, false, &mut out));
    assert_eq!(&out[..12], &[BACKGROUND; 12]);

    flags.fill(0);
    flags[60] = ROW_READY;
    assert!(prepare(&flags, 60, false, false, false, &mut out));
    assert_eq!(out.iter().filter(|&&state| state == BACKGROUND).count(), 60);
    assert_eq!(out[29], LATER);
    assert_eq!(out[30], BACKGROUND);
    assert_eq!(out[60], READY);
    assert_eq!(out[90], BACKGROUND);
    assert_eq!(out[91], LATER);

    flags.fill(0);
    assert!(prepare(&flags, 60, false, false, false, &mut out));
    assert_eq!(out[30], BACKGROUND);
    assert_eq!(out[90], LATER);
    assert_eq!(out.iter().filter(|&&state| state == BACKGROUND).count(), 60);
}

#[test]
fn evicts_oldest_non_kept_and_preserves_ties() {
    let values = [
        cache_stamp(8, false).unwrap(),
        cache_stamp(2, false).unwrap(),
        cache_stamp(1, true).unwrap(),
        cache_stamp(2, false).unwrap(),
        cache_stamp(9, false).unwrap(),
    ];
    let mut out = [99; 5];
    assert_eq!(eviction_indices(&values, 3, 1, &mut out), Some(2));
    assert_eq!(&out[..2], &[1, 3]);
    assert_eq!(eviction_indices(&values, 3, 7, &mut out), Some(0));
    assert_eq!(eviction_indices(&values, 0, 0, &mut out), Some(4));
    assert_eq!(&out[..4], &[1, 3, 0, 4]);
    assert_eq!(eviction_indices(&values, 0, 0, &mut [99; 3]), None);
    assert_eq!(cache_stamp(1 << 63, false), None);
}

#[test]
fn one_eviction_keeps_the_first_tie_and_handles_an_absent_candidate() {
    let entries = [cache_stamp(1, true).unwrap(), 9, 2, 2, 8];
    let mut out = [99; 2];
    assert_eq!(eviction_indices(&entries, 4, 1, &mut out), Some(1));
    assert_eq!(out, [2, 99]);
    assert_eq!(eviction_indices(&entries, 4, 1, &mut []), None);
    let kept = [cache_stamp(1, true).unwrap(), cache_stamp(2, true).unwrap()];
    assert_eq!(eviction_indices(&kept, 1, 0, &mut []), Some(0));
    assert_eq!(eviction_indices(&kept, 1, 0, &mut out), Some(0));
    assert_eq!(out, [2, 99]);
}
