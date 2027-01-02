#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use std::sync::atomic::{AtomicBool, AtomicI64, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;
use telegram_media_checks::{
    AUDIO_RESERVED_STREAMS, Conversion, FrameFormat, FramePlan, MAXIMUM_PIXELS, MAXIMUM_SIDE, MAXIMUM_STREAMS,
    MAXIMUM_SURFACE_BYTES, MAXIMUM_TIME_SECONDS, MediaDecodePlane, PortableMediaTime, Size, StreamBudget,
    SurfaceBudget, SurfaceBudgetCore, accepts_audio_format, accepts_time, admits, valid_dimensions, valid_plane,
    valid_planes, valid_reply,
};

const MEBIBYTE: i64 = 1024 * 1024;
const HARDWARE_WORKING_720: i64 = 1280 * 768 * 4 + 2 * MEBIBYTE;
const SURFACE_720: i64 = 1280 * 768 * 3 / 2 + 16384;

#[test]
fn testEveryAdmittedStreamReceivesItsOutputHeadroom() {
    let budget = SurfaceBudget::new(432 * MEBIBYTE, 128 * MEBIBYTE, 64, 448 * MEBIBYTE, || 30 * MEBIBYTE);
    let mut owners = Vec::new();
    let mut next_owner: u128 = 1;
    while owners.len() < 64 {
        let owner = next_owner;
        next_owner += 1;
        if !budget.reserve_working(owner, 4 * MEBIBYTE, 0) {
            break;
        }
        if !budget.resize_working(owner, HARDWARE_WORKING_720, Some(6 * SURFACE_720)) {
            budget.release_working(owner);
            break;
        }
        budget.materialize_working(owner);
        owners.push(owner);
    }
    assert!(owners.len() > 13);
    let mut surface: u32 = 1;
    let mut starved = 0;
    for owner in owners {
        let mut granted = 0;
        for _ in 0..5 {
            if budget.reserve(owner, surface, SURFACE_720) {
                granted += 1;
            }
            surface += 1;
        }
        if granted < 5 {
            starved += 1;
        }
    }
    assert_eq!(starved, 0);
}

#[test]
fn testSurfaceHeadroomPendingAllocationsAndWorkingResize() {
    let budget = SurfaceBudget::new(100, 100, 64, i64::MAX, || 0);
    let (first, second) = (1_u128, 2_u128);
    assert!(budget.reserve_working(first, 10, 20));
    assert_eq!(budget.reserved_bytes(), 30);
    assert!(budget.reserve(first, 1, 10));
    assert!(budget.reserve(first, 2, 10));
    assert_eq!(budget.reserved_bytes(), 30);
    assert!(budget.reserve_working(second, 60, 0));
    assert!(budget.reserve(first, 3, 10));
    assert_eq!(budget.reserved_bytes(), 100);
    assert!(!budget.reserve(first, 4, 10));
    budget.release_surface(first, 3);
    assert_eq!(budget.reserved_bytes(), 90);
    budget.release_surface(first, 2);
    assert_eq!(budget.reserved_bytes(), 90);
    assert!(budget.reserve(first, 5, 10));
    assert_eq!(budget.reserved_bytes(), 90);
    budget.release_owner(first);
    assert_eq!(budget.reserved_bytes(), 90);
    budget.release_working(first);
    assert_eq!(budget.reserved_bytes(), 60);
    budget.release_working(second);
    assert_eq!(budget.reserved_bytes(), 0);

    let pending = SurfaceBudget::new(40, 40, 64, i64::MAX, || 0);
    let owner = 3_u128;
    assert!(pending.reserve_working(owner, 10, 30));
    assert!(pending.reserve_allocation(owner, 12));
    assert_eq!(pending.reserved_bytes(), 40);
    assert!(pending.reserve(owner, 9, 12));
    assert_eq!(pending.reserved_bytes(), 40);
    assert!(pending.reserve_allocation(owner, 12));
    pending.release_allocation(owner);
    assert_eq!(pending.reserved_bytes(), 40);
    pending.release_owner(owner);
    pending.release_working(owner);
    assert_eq!(pending.reserved_bytes(), 0);

    let resize = SurfaceBudget::new(100, 100, 64, i64::MAX, || 0);
    assert!(resize.reserve_working(first, 4, 0));
    assert!(resize.resize_working(first, 60, Some(10)));
    assert!(!resize.reserve_working(second, 40, 0));
    assert!(resize.resize_working(first, 20, Some(10)));
    assert_eq!(resize.reserved_bytes(), 30);
    assert!(resize.reserve_working(second, 40, 0));
    assert!(!resize.resize_working(first, 60, Some(10)));
    assert_eq!(resize.reserved_bytes(), 70);
    resize.release_working(second);
    assert!(resize.resize_working(first, 60, Some(10)));
    assert_eq!(resize.reserved_bytes(), 70);
}

#[test]
fn testStreamAndClientAdmissionReserveAudioSlotsAndEnforceLimits() {
    let budget = StreamBudget::new(8, 2);
    let mut video = 0;
    while budget.reserve(false) {
        video += 1;
    }
    assert_eq!(video, 6);
    assert!(budget.reserve(true));
    assert!(budget.reserve(true));
    assert!(!budget.reserve(true));
    budget.release(true);
    assert!(!budget.reserve(false));
    assert!(budget.reserve(true));
    budget.release(false);
    assert!(budget.reserve(false));

    let maximum = MAXIMUM_STREAMS;
    let reserved = AUDIO_RESERVED_STREAMS;
    assert!(reserved > 0);
    assert!(admits(false, maximum - reserved - 1, 0, maximum, reserved));
    assert!(!admits(false, maximum - reserved, 0, maximum, reserved));
    assert!(admits(true, maximum - reserved, 0, maximum, reserved));
    assert!(admits(false, maximum - reserved, 1, maximum, reserved));
    assert!(!admits(true, maximum, reserved, maximum, reserved));

    let global = Arc::new(StreamBudget::new(3, 0));
    let admitted = Arc::new(AtomicUsize::new(0));
    thread::scope(|scope| {
        for _ in 0..8 {
            let global = Arc::clone(&global);
            let admitted = Arc::clone(&admitted);
            scope.spawn(move || {
                for _ in 0..8 {
                    if global.reserve(false) {
                        admitted.fetch_add(1, Ordering::Relaxed);
                    }
                }
            });
        }
    });
    assert_eq!(admitted.load(Ordering::Relaxed), 3);
    assert!(!global.reserve(false));
    global.release(false);
    assert!(global.reserve(false));
}

#[test]
fn testSurfaceBudgetConcurrencyRecyclingLeasesOwnershipAndAudioFormatGuards() {
    let concurrent = Arc::new(SurfaceBudget::new(100, 10, 64, i64::MAX, || 0));
    thread::scope(|scope| {
        for worker in 0..8_u32 {
            let concurrent = Arc::clone(&concurrent);
            scope.spawn(move || {
                for step in 0..8_u32 {
                    let index = worker * 8 + step;
                    let _ = concurrent.reserve(u128::from(index + 1), index + 1, 10);
                }
            });
        }
    });
    assert_eq!(concurrent.reserved_bytes(), 100);

    let owner = 1_u128;
    let recycled = SurfaceBudget::new(100, 100, 8, i64::MAX, || 0);
    for _ in 0..21 {
        assert!(recycled.reserve(owner, 4, 100));
    }
    assert_eq!(recycled.reserved_bytes(), 100);
    assert!(!recycled.reserve(owner, 5, 1));
    recycled.release_owner(owner);
    assert_eq!(recycled.reserved_bytes(), 0);
    assert!(recycled.reserve(2, 5, 100));

    let historical = SurfaceBudget::new(1000, 1000, 8, i64::MAX, || 0);
    for surface in 1_u32..=100 {
        assert!(historical.reserve(owner, surface, i64::from(surface)));
        historical.release_surface(owner, surface);
        assert_eq!(historical.reserved_bytes(), 0);
    }

    let shared = SurfaceBudget::new(100, 100, 64, i64::MAX, || 0);
    assert!(shared.reserve(owner, 1, 100));
    assert!(shared.reserve(owner, 1, 100));
    shared.release_surface(owner, 1);
    assert_eq!(shared.reserved_bytes(), 100);
    shared.release_surface(owner, 1);
    assert_eq!(shared.reserved_bytes(), 0);
    shared.release_surface(owner, 1);
    assert_eq!(shared.reserved_bytes(), 0);

    let owned = SurfaceBudget::new(100, 50, 2, i64::MAX, || 0);
    let (first, second) = (10_u128, 20_u128);
    for size in [0, -1, 51, i64::MAX] {
        assert!(!owned.reserve(first, 1, size));
    }
    assert!(!owned.reserve(first, 0, 10));
    assert!(owned.reserve(first, 1, 20));
    assert!(!owned.reserve(first, 1, 21));
    assert!(owned.reserve(first, 2, 20));
    assert!(!owned.reserve(first, 3, 1));
    assert!(owned.reserve(second, 1, 50));
    assert_eq!(owned.reserved_bytes(), 90);
    owned.release_owner(first);
    owned.release_owner(first);
    assert_eq!(owned.reserved_bytes(), 50);
    owned.release_owner(second);
    assert_eq!(owned.reserved_bytes(), 0);

    assert!(accepts_audio_format(48000, 1, 48000, 1));
    assert!(!accepts_audio_format(44100, 1, 48000, 1));
    assert!(!accepts_audio_format(48000, 2, 48000, 1));
    assert!(!accepts_audio_format(0, 1, 0, 1));
    assert!(!accepts_audio_format(48000, 3, 48000, 3));
}

#[test]
fn testAudioReservationNeverExceedsTheTotal() {
    let budget = StreamBudget::new(3, 1);
    assert!(budget.reserve(true));
    assert!(budget.reserve(true));
    assert!(budget.reserve(false));
    assert!(!budget.reserve(false));
    assert!(!budget.reserve(true));
    budget.release(true);
    assert!(budget.reserve(false));
    assert!(!budget.reserve(true));
    assert!(!StreamBudget::new(0, 0).reserve(true));
}

#[test]
fn testResidentMemoryLimitCountsPendingBytesUntilTheyMaterialize() {
    let resident = Arc::new(AtomicI64::new(20));
    let reader = Arc::clone(&resident);
    let budget = SurfaceBudget::new(1000, 1000, 64, 100, move || reader.load(Ordering::SeqCst));
    let (first, second) = (1_u128, 2_u128);
    assert!(!budget.reserve_working(first, 81, 0));
    assert_eq!(budget.reserved_bytes(), 0);
    assert!(budget.reserve_working(first, 50, 0));
    assert!(!budget.reserve_working(second, 31, 0));
    resident.store(70, Ordering::SeqCst);
    assert!(!budget.reserve(second, 1, 30));
    budget.materialize_working(first);
    assert!(budget.reserve(second, 1, 30));
    assert_eq!(budget.reserved_bytes(), 80);
    budget.release_owner(second);
    resident.store(95, Ordering::SeqCst);
    assert!(!budget.reserve_allocation(second, 6));
    assert!(budget.reserve_allocation(second, 5));
}

#[test]
fn testWaitingForWorkingMemoryTimesOutCancelsAndResumes() {
    let budget = Arc::new(SurfaceBudget::new(100, 100, 64, i64::MAX, || 0));
    let (first, second) = (1_u128, 2_u128);
    for bytes in [0, -1, 101, i64::MAX] {
        assert!(!budget.wait_for_working(first, bytes, || false));
    }
    assert!(budget.wait_for_working(first, 80, || false));
    assert!(budget.wait_for_working(first, 60, || false));
    assert_eq!(budget.reserved_bytes(), 60);
    assert!(!budget.wait_for_working(second, 10, || true));
    assert!(!budget.wait_for_working(second, 41, || false));
    assert_eq!(budget.reserved_bytes(), 60);

    let entered = Arc::new((Mutex::new(false), Condvar::new()));
    let admitted = Arc::new(AtomicBool::new(false));
    let bg_budget = Arc::clone(&budget);
    let bg_entered = Arc::clone(&entered);
    let bg_admitted = Arc::clone(&admitted);
    let handle = thread::spawn(move || {
        while !bg_admitted.load(Ordering::SeqCst) {
            let ok = bg_budget.wait_for_working(second, 100, || {
                let mut flag = bg_entered.0.lock().unwrap();
                if !*flag {
                    *flag = true;
                    bg_entered.1.notify_all();
                }
                false
            });
            if ok {
                bg_admitted.store(true, Ordering::SeqCst);
            }
        }
    });
    {
        let mut flag = entered.0.lock().unwrap();
        let (guard, result) = entered.1.wait_timeout_while(flag, Duration::from_secs(5), |f| !*f).unwrap();
        flag = guard;
        assert!(!result.timed_out());
        assert!(*flag);
    }
    budget.release_working(first);
    handle.join().unwrap();
    assert!(admitted.load(Ordering::SeqCst));
    assert_eq!(budget.reserved_bytes(), 100);
}

#[test]
fn testUnknownOwnersAndRejectedSizesLeaveTheBudgetUnchanged() {
    let budget = SurfaceBudget::new(i64::MAX, i64::MAX, 64, i64::MAX, || 0);
    let (owner, unknown) = (1_u128, 2_u128);
    assert!(budget.reserve_working(owner, i64::MAX - 10, 0));
    assert!(!budget.reserve_working(owner, 1, 0));
    assert!(!budget.reserve_working(unknown, 1, -1));
    assert!(!budget.reserve_working(unknown, 11, 0));
    assert!(!budget.reserve(unknown, 1, i64::MAX));
    assert!(!budget.reserve_allocation(unknown, i64::MAX));
    assert!(!budget.resize_working(unknown, 1, None));
    assert!(!budget.resize_working(owner, 0, None));
    assert!(!budget.resize_working(owner, 1, Some(-1)));
    budget.release_owner(unknown);
    budget.release_surface(unknown, 1);
    budget.release_working(unknown);
    budget.release_allocation(unknown);
    budget.materialize_working(unknown);
    assert_eq!(budget.reserved_bytes(), i64::MAX - 10);
    assert!(budget.reserve(unknown, 1, 10));
    assert_eq!(budget.reserved_bytes(), i64::MAX);
}

#[test]
fn testFitPreservesDecoderRoundingAndNeverUpscales() {
    let size = Size::new(1280.0, 720.0);
    assert_eq!(FramePlan::fit(size, Size::new(640.0, 360.0)).map(|x| x.1), Some(Size::new(640.0, 359.0)));
    assert_eq!(
        FramePlan::fit(Size::new(720.0, 1280.0), Size::new(360.0, 640.0)).map(|x| x.1),
        Some(Size::new(360.0, 640.0))
    );
    assert_eq!(
        FramePlan::fit(Size::new(720.0, 1280.0), Size::new(361.0, 640.0)).map(|x| x.1),
        Some(Size::new(359.0, 640.0))
    );
    assert_eq!(FramePlan::fit(size, Size::new(2048.0, 2048.0)).map(|x| x.1), Some(size));
    assert_eq!(FramePlan::fit(Size::new(1.0, 8192.0), size).map(|x| x.1), Some(Size::new(1.0, 720.0)));
    for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, 0.0, -1.0] {
        assert!(FramePlan::fit(Size::new(value, 1.0), size).is_none());
        assert!(FramePlan::fit(size, Size::new(1.0, value)).is_none());
    }
    let huge = Size::new(f64::MAX, 1.0);
    assert!(FramePlan::fit(huge, huge).is_none());
}

#[test]
fn testTransferDimensionsFollowTheUnrotatedAxes() {
    let plan = |output: Size, format: FrameFormat, diagonal: f64| {
        FramePlan::new(640, 360, output, format, diagonal, -1.0, 1.0, diagonal)
    };
    let full = Size::new(360.0, 640.0);
    let half = Size::new(180.0, 320.0);
    assert_eq!(
        plan(full, FrameFormat::VideoRangeNV12, 0.0).map(|p| p.conversion),
        Some(Conversion::OrientedNV12 { rotated: true, resample: true })
    );
    assert_eq!(
        plan(half, FrameFormat::VideoRangeNV12, 0.0).map(|p| p.conversion),
        Some(Conversion::OrientedNV12 { rotated: true, resample: false })
    );
    assert_eq!(plan(half, FrameFormat::VideoRangeNV12, 0.0).map(|p| p.transfer_size), Some(Size::new(320.0, 180.0)));
    assert_eq!(plan(half, FrameFormat::VideoRangeNV12, 0.1).map(|p| p.conversion), Some(Conversion::Transfer));
    assert_eq!(plan(half, FrameFormat::Other, 0.0).map(|p| p.transfer_size), Some(Size::new(640.0, 360.0)));
    assert_eq!(plan(half, FrameFormat::Bgra, 0.0).map(|p| p.conversion), Some(Conversion::Bgra));
    assert!(plan(full, FrameFormat::VideoRangeNV12, f64::NAN).is_none());
    assert!(plan(Size::new(2049.0, 1.0), FrameFormat::VideoRangeNV12, 0.0).is_none());
    assert!(plan(Size::ZERO, FrameFormat::VideoRangeNV12, 0.0).is_none());
    for (width, height) in [(0, 1), (8193, 1), (1, i64::MAX), (4097, 4096)] {
        assert!(FramePlan::new(width, height, full, FrameFormat::Bgra, 1.0, 0.0, 0.0, 1.0).is_none());
    }
}

#[test]
fn testPlaneValidationAndUndersizedBGRARowRejection() {
    assert!(valid_plane(1920, 1080, 7680, 4, 0, 8294400));
    assert!(!valid_plane(1920, 1080, 64, 4, 0, 8294400));
    assert!(!valid_plane(1920, 1080, 7680, 4, 1, 8294400));
    assert!(!valid_plane(1920, 1080, i64::MAX, 4, 0, 8294400));
    assert!(!valid_plane(i64::MAX, 1, i64::MAX, 4, 0, 8294400));
    assert!(!valid_plane(1920, 1080, 7680, 4, -1, 8294400));
}

#[test]
fn testFramePlanesNeedExactGeometry() {
    let valid =
        |width: i64, height: i64, luma: (i64, i64, i64), chroma: (i64, i64, i64), chroma_offset: i64, alloc: i64| {
            let planes = [
                MediaDecodePlane::new(luma.0, luma.1, luma.2, 1, 0),
                MediaDecodePlane::new(chroma.0, chroma.1, chroma.2, 2, chroma_offset),
            ];
            valid_planes(&planes, width, height, false, 1, alloc)
        };
    assert!(valid(15, 9, (15, 9, 16), (8, 5, 16), 144, 224));
    assert!(!valid(17, 9, (15, 9, 16), (8, 5, 16), 144, 224));
    assert!(!valid(15, 9, (15, 8, 16), (8, 5, 16), 144, 224));
    assert!(!valid(15, 9, (15, 9, 16), (7, 5, 16), 144, 224));
    assert!(!valid(15, 9, (15, 9, 14), (8, 5, 16), 144, 224));
    assert!(!valid(15, 9, (15, 9, 16), (8, 5, 15), 144, 224));
    assert!(!valid(15, 9, (15, 9, 16), (8, 5, 16), 144, 223));
    assert!(!valid(15, 9, (15, 9, 16), (8, 5, 16), 143, 224));
    assert!(!valid(15, 9, (15, 9, 16), (8, 5, 16), -1, 224));
    assert!(!valid(15, 9, (15, 9, i64::MAX), (8, 5, 16), 144, 224));
    assert!(!valid_planes(&[], 15, 9, false, 1, 224));
    assert!(valid_dimensions(8192, 2048));
    assert!(!valid_dimensions(8192, 2049));
    assert!(!valid_dimensions(8193, 1));
    assert!(!valid_dimensions(i64::MAX, i64::MAX));
}

#[test]
fn testTimeArithmeticMatchesCoreMedia() {
    let values: [(i64, i32); 9] = [
        (0, 1),
        (1, 3),
        (-7, 24),
        (1001, 30000),
        (44100, 44100),
        (-1024, 48000),
        (90_000 * 7200, 90_000),
        (123_456_789, 1_000_000_007),
        (5, 600),
    ];
    for &(lv, ls) in &values {
        for &(rv, rs) in &values {
            let a = PortableMediaTime::from_ticks(lv, ls);
            let b = PortableMediaTime::from_ticks(rv, rs);
            let exact_sum = (lv as f64) / (ls as f64) + (rv as f64) / (rs as f64);
            let exact_diff = (lv as f64) / (ls as f64) - (rv as f64) / (rs as f64);
            assert!(((a + b).seconds() - exact_sum).abs() <= 1e-8);
            assert!(((a - b).seconds() - exact_diff).abs() <= 1e-8);
            let lhs128 = i128::from(lv) * i128::from(rs);
            let rhs128 = i128::from(rv) * i128::from(ls);
            assert_eq!(a < b, lhs128 < rhs128);
            assert_eq!(a == b, lhs128 == rhs128);
            let expected_up = i128::from(lv) * i128::from(rs);
            let denom = i128::from(ls);
            let expected_ceil = if expected_up >= 0 { (expected_up + denom - 1) / denom } else { expected_up / denom };
            assert_eq!(a.rounded_up(rs), expected_ceil as i64);
        }
    }
}

#[test]
fn testTimeFromSecondsMatchesCoreMedia() {
    for seconds in [0.0, 0.1, 1.0 / 3.0, 12.345, -4.5, 7200.000001] {
        for scale in [1_i32, 24, 600, 44100, 1_000_000] {
            let portable = PortableMediaTime::from_seconds(seconds, scale);
            assert_eq!(portable.value(), (seconds * f64::from(scale)).trunc() as i64);
            assert_eq!(portable.timescale(), scale);
        }
    }
    assert!(!PortableMediaTime::from_seconds(f64::NAN, 600).is_valid());
    assert!(!PortableMediaTime::from_ticks(1, 0).is_numeric());
    assert!(PortableMediaTime::ZERO < PortableMediaTime::POSITIVE_INFINITY);
    assert!(!PortableMediaTime::POSITIVE_INFINITY.is_numeric());
}

#[test]
fn testLimitsAndOverflowInputsNeverPanic() {
    assert!(admits(false, i64::MIN, 1, 64, 4));
    assert!(!admits(false, i64::MAX - 1, -10, i64::MAX, 0));
    assert!(admits(false, i64::MIN, 0, i64::MAX, i64::MIN));
    assert!(!accepts_time(0, 0));
    assert!(!accepts_time(0, i32::MAX as i64 + 1));
    assert!(accepts_time(MAXIMUM_TIME_SECONDS * i32::MAX as i64, i32::MAX as i64));
    assert!(!accepts_time(MAXIMUM_TIME_SECONDS * i32::MAX as i64 + 1, i32::MAX as i64));
    assert!(!valid_dimensions(MAXIMUM_SIDE + 1, 1));
    assert!(valid_dimensions(MAXIMUM_SIDE, MAXIMUM_PIXELS / MAXIMUM_SIDE));
    assert!(!valid_dimensions(MAXIMUM_SIDE, MAXIMUM_PIXELS / MAXIMUM_SIDE + 1));
    assert!(!valid_plane(1, 1, 1, 1, 0, MAXIMUM_SURFACE_BYTES + 1));
    assert!(valid_plane(1, 1, 1, 1, 0, MAXIMUM_SURFACE_BYTES));
    let min_time = PortableMediaTime::from_ticks(i64::MIN, 600);
    let _ = PortableMediaTime::ZERO - min_time;
    let _ = PortableMediaTime::from_ticks(1, 700) - min_time;
    let mut core = SurfaceBudgetCore::new(i64::MAX, i64::MAX, 64, i64::MAX, 0);
    assert!(core.reserve(1, 1, 10, || 0).0);
    assert!(!core.reserve(1, 2, i64::MAX, || 0).0);
    assert!(!core.reserve_allocation(1, i64::MAX, || 0));
}

#[test]
fn surface_and_stream_budgets_never_overflow_past_i64_max() {
    let half = i64::MAX / 2;
    let mut budget = SurfaceBudgetCore::new(i64::MAX, i64::MAX, 64, i64::MAX, 0);
    assert!(budget.reserve_working(1, half + 1, half, || 0));
    assert_eq!(budget.reserved_bytes(), i64::MAX);
    assert!(budget.reserve_allocation(1, 100, || 0));
    assert_eq!(budget.reserved_bytes(), i64::MAX);
    assert!(budget.reserve(1, 1, 100, || 0).0);
    assert_eq!(budget.reserved_bytes(), i64::MAX);
    assert!(budget.resize_working(1, half + 101, Some(half - 100), || 0).0);
    assert_eq!(budget.reserved_bytes(), i64::MAX);
    assert!(!budget.reserve_allocation(2, 1, || 0));
    assert!(!budget.reserve(2, 1, 1, || 0).0);
    assert!(budget.release_owner(1));
    assert!(budget.release_working(1));
    assert_eq!(budget.reserved_bytes(), 0);

    let mut streams = telegram_media_checks::StreamBudgetCore::new(i64::MAX, 0);
    assert!(streams.reserve(true));
    streams.release(true);
}

#[test]
fn stream_info_bounds_and_rates() {
    use telegram_media_checks::stream_frame_rate;
    let word = |v: f64| v.to_bits() as i64;
    let rate = |values: &[i64]| {
        let words = values.iter().copied().map(i64::to_le_bytes).collect::<Vec<_>>();
        stream_frame_rate(&words)
    };
    let limit = i64::from(i32::MAX) * 1000;
    let video = [1920, 1080, 0, 0];
    let mut fields = [0; 16];
    fields[4..8].copy_from_slice(&[1, 1, 0, word(1.0)]);
    for track in [[16385, 1080, 0, 0], [0, 0, 192001, 2], [0, 0, 48000, 3]] {
        fields[..4].copy_from_slice(&track);
        assert_eq!(rate(&fields[..8]), None);
    }
    fields[..4].copy_from_slice(&video);
    for fps in [0.0, 7.5, 24.0, 29.97, 30.0, 1000.0] {
        fields[15] = word(fps);
        assert_eq!(rate(&fields), Some(fps));
    }
    for fps in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0, 1001.0] {
        fields[15] = word(fps);
        assert_eq!(rate(&fields), None);
    }
    fields[..4].copy_from_slice(&[0, 0, 44100, 2]);
    for bootstrap in [0, 32768] {
        fields[15] = bootstrap;
        assert_eq!(rate(&fields), Some(0.0));
    }
    for track in [video, [0, 0, 48000, 2]] {
        fields[..4].copy_from_slice(&track);
        fields[4..6].copy_from_slice(&[limit, 1000]);
        assert_eq!(rate(&fields[..8]), Some(0.0));
        for duration in [[1, 0], [-1, 1], [i64::MAX, 1], [i64::from(i32::MAX) + 1, 1], [limit + 1, 1000]] {
            fields[4..6].copy_from_slice(&duration);
            assert_eq!(rate(&fields[..8]), None);
        }
    }
}

#[test]
fn stream_display_matrix() {
    use telegram_media_checks::stream_frame_rate;
    let mut fields = [1920_i64, 1080, 0, 0, 9009, 30000, 0, 1.0_f64.to_bits() as i64, 0, 0, 0, 0, 0, 0, 1];
    assert_eq!(stream_frame_rate(&fields.map(i64::to_le_bytes)), None);
    fields[8..14].copy_from_slice(&[0.0_f64, 1.0, -1.0, 0.0, 1080.0, 0.0].map(|v| v.to_bits() as i64));
    assert_eq!(stream_frame_rate(&fields.map(i64::to_le_bytes)), Some(0.0));
    fields[14] = 0;
    assert_eq!(stream_frame_rate(&fields.map(i64::to_le_bytes)), None);
    fields[14] = 1;
    for value in [f64::NAN, f64::INFINITY, 32769.0] {
        fields[12] = value.to_bits() as i64;
        assert_eq!(stream_frame_rate(&fields.map(i64::to_le_bytes)), None);
    }
}

#[test]
fn reply_payloads_and_surfaces_match_the_command() {
    let plain = |fields| valid_reply(false, fields);
    assert!(plain([1, 0, 0, 0, 0, 0, 0, -1, -1, 0]));
    assert!(!plain([1, 0, 0, 0, 0, 0, 0, -1, -1, 1]));
    for (values, bytes, surfaces) in [(0, 0, 0), (9, 0, 1), (2, 1, 0)] {
        let opened = |info, count| plain([2, 2, 0, info, values, 0, bytes, -1, -1, count]);
        assert!(opened(16, surfaces));
        assert!(!opened(15, surfaces));
        assert!(!opened(17, surfaces));
        assert!(!opened(16, 1 - surfaces));
    }
    for values in [1, 3, 8, 10] {
        assert!(!plain([2, 2, 0, 16, values, 0, 0, -1, -1, 0]));
    }
    assert!(plain([3, 3, 0, 0, 9, 0, 0, -1, -1, 1]));
    assert!(!plain([3, 3, 0, 0, 10, 0, 0, -1, -1, 1]));
    assert!(!plain([3, 3, 0, 0, 9, 0, 0, -1, -1, 2]));
    assert!(plain([3, 4, 1, 0, 2, 0, 1, -1, -1, 0]));
    assert!(!plain([3, 4, 1, 0, 2, 0, 0, -1, -1, 0]));
    assert!(plain([3, 10, 0, 0, 0, 0, 0, -1, -1, 0]));
    assert!(!plain([3, 10, 0, 0, 0, 0, 0, -1, -1, 1]));
    assert!(plain([3, 10, 0, 0, 1, 1, 0, -1, -1, 0]));
    assert!(!plain([3, 10, 0, 0, 1, 2, 0, -1, -1, 0]));
    assert!(plain([4, 1, 1, 0, 0, 0, 0, -1, -1, 0]));
    assert!(!plain([4, 1, 1, 0, 0, 0, 0, -1, -1, 1]));
    assert!(plain([5, 6, 0, 0, 0, 0, 0, -1, -1, 0]));
    assert!(!plain([5, 6, 0, 0, 0, 0, 0, -1, -1, 1]));
    assert!(plain([8, 7, 0, 0, 3, 0, 0, -1, -1, 1]));
    assert!(!plain([8, 7, 0, 0, 4, 0, 0, -1, -1, 1]));
    assert!(plain([10, 8, 0, 0, 9, 0, 0, -1, -1, 0]));
    assert!(plain([10, 8, 0, 0, 9, 0, 0, 5, 6, 0]));
    assert!(!plain([10, 8, 0, 0, 9, 0, 0, 5, 6, 1]));
    assert!(plain([11, 13, 0, 0, 0, 0, (1024 * 1024) + 1, -1, -1, 0]));
    assert!(!plain([11, 13, 0, 0, 0, 0, (1024 * 1024) + 1, -1, -1, 1]));
    for refused in [
        [1, 9, 0, 0, 0, 0, 0, -1, -1, 0],
        [2, 3, 0, 0, 9, 0, 0, -1, -1, 1],
        [2, 2, 0, 1, 0, 0, 0, -1, -1, 0],
        [2, 12, 0, 0, 0, 0, 0, -1, -1, 0],
        [3, 2, 0, 16, 0, 0, 0, -1, -1, 0],
        [3, 1, 0, 0, 0, 0, 0, -1, -1, 0],
        [3, 5, 1, 0, 0, 0, 0, -1, -1, 0],
        [3, 4, 0, 0, 2, 0, 0, -1, -1, 0],
        [3, 3, 0, 0, 9, 0, 1, -1, -1, 1],
        [4, 0, 0, 0, 0, 0, 0, -1, -1, 0],
        [5, 5, 0, 0, 0, 0, 0, -1, -1, 0],
        [8, 3, 0, 0, 9, 0, 0, -1, -1, 1],
        [9, 8, 0, 0, 9, 0, 0, -1, -1, 0],
        [7, 10, 0, 0, 0, 0, 0, -1, -1, 0],
        [9, 8, 0, 0, 7, 0, 0, -1, 6, 0],
        [10, 9, 0, 0, 0, 0, 0, 5, -1, 0],
        [1, 0, 0, 0, 0, 0, 0, 5, -1, 0],
        [11, 13, 0, 0, 0, 0, 0, -1, -1, 0],
        [11, 8, 0, 0, 1, 0, 0, -1, -1, 0],
        [10, 13, 0, 0, 0, 0, 1, -1, -1, 0],
        [3, 3, 0, 0, 9, 0, 0, -1, 6, 1],
    ] {
        assert!(!plain(refused), "{refused:?}");
    }
    for kind in 12..=14 {
        assert!(plain([kind, 14, 0, 0, 0, 0, 1, -1, -1, 0]));
        assert!(!plain([kind, 14, 0, 0, 0, 0, 0, -1, -1, 0]));
    }
}

#[test]
fn reply_probes_distinguish_missing_text_and_portable_supply() {
    let facts = |command, words, title, artist, portable| {
        valid_reply(portable, [command, 8, 0, 0, words, 0, 0, title, artist, 0])
    };
    assert!(facts(9, 7, -1, -1, false));
    assert!(!facts(9, 7, 0, -1, false));
    assert!(!facts(9, 8, -1, -1, false));
    assert!(facts(10, 9, 4096, 4096, false));
    assert!(!facts(10, 10, -1, -1, false));
    assert!(!facts(10, 9, 4097, 0, false));
    assert!(!facts(10, 9, 0, 4097, false));
    for portable in [false, true] {
        for command in 9..=11 {
            assert_eq!(valid_reply(portable, [command, 1, 1, 0, 0, 0, 0, -1, -1, 0]), portable);
            assert!(!valid_reply(portable, [command, 1, 0, 0, 0, 0, 0, -1, -1, 0]));
            assert_eq!(valid_reply(portable, [command, 10, 0, 0, 0, 0, 0, -1, -1, 0]), portable);
            assert!(!valid_reply(portable, [command, 0, 0, 0, 0, 0, 0, -1, -1, 0]));
        }
        assert_eq!(facts(4, 7, -1, -1, portable), portable);
        assert_eq!(facts(4, 9, 0, 0, portable), portable);
        assert!(!facts(4, 8, -1, -1, portable));
        assert!(!facts(4, 7, 0, -1, portable));
        assert_eq!(valid_reply(portable, [4, 13, 0, 0, 0, 0, 1, -1, -1, 0]), portable);
        assert!(!valid_reply(portable, [4, 14, 0, 0, 0, 0, 1, -1, -1, 0]));
    }
}

#[test]
fn stream_versions_accept_only_complete_fields_at_the_limits() {
    let bits = |n: f64| n.to_bits() as i64;
    let max = i64::from(i32::MAX);
    let mut fields = [8192, 2048, 0, 0, max * max, max, 0, bits(100.), 0, 0, 0, 0, 0, 0, 0, bits(1000.), 0];
    let valid = |values: [i64; 17], n| {
        telegram_media_checks::stream_frame_rate(&values.map(i64::to_le_bytes)[..n]).is_some()
    };
    for n in 0..=17 {
        assert_eq!(valid(fields, n), matches!(n, 8 | 15 | 16));
    }
    for (index, bad) in [
        (0, 8193),
        (1, 2049),
        (4, max * max + 1),
        (7, bits(100f64.next_up())),
        (15, bits(1000f64.next_up())),
    ] {
        let mut trial = fields;
        trial[index] = bad;
        assert!(!valid(trial, 16));
    }
    fields[8..15].copy_from_slice(&[bits(1.), 0, 0, bits(1e-12), bits(32768.), bits(-32768.), 1]);
    assert!(!valid(fields, 15));
    fields[11] = bits(1e-12f64.next_up());
    assert!(valid(fields, 15));
    fields[12] = bits(32768f64.next_up());
    assert!(!valid(fields, 15));
}
