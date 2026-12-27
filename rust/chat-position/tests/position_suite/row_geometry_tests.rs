use std::collections::HashSet;

use telegram_chat_position::*;

use super::support::geometry_differential::GeometryDifferential;
use super::support::make_rows;
use super::support::reference_geometry::ReferenceGeometry;

fn all_hits(geometry: &RowGeometry) -> Vec<RowHit> {
    let mut hits = Vec::new();
    let mut current = geometry.first();
    while let Some(hit) = current {
        hits.push(hit);
        current = geometry.next(&hit);
    }
    hits
}

fn move_row(geometry: &mut RowGeometry, key: RowKey, to_index: isize) {
    let Some(hit) = geometry.remove(key) else { return };
    geometry.insert(&[RowSpec::new(hit.key(), hit.height_px(), hit.flags(), hit.order(), false)], to_index);
}

fn uniform_geometry(count: usize, height: Px) -> RowGeometry {
    let mut geometry = RowGeometry::new();
    geometry.insert(&make_rows(0, count, height), 0);
    geometry
}

fn assert_rows(rows: &[RowSpec], geometry: &RowGeometry, checks_pixel_lookup: bool) -> Px {
    assert_eq!(geometry.count(), rows.len());
    let mut top: Px = 0;
    for (index, row) in rows.iter().enumerate() {
        let expected = RowHit::new(row.key, index, top, row.height_px(), row.flags, row.order);
        assert_eq!(geometry.hit(row.key).unwrap(), expected);
        if checks_pixel_lookup && row.height_px() > 0 {
            assert_eq!(geometry.row_at(top), Some(expected));
        }
        top += row.height_px();
    }
    assert_eq!(geometry.total_px(), top);
    top
}

fn neighbours(geometry: &RowGeometry, hit: &RowHit) -> [Vec<i64>; 2] {
    let f = |opt: Option<RowHit>| opt.map_or_else(Vec::new, |h| vec![h.key().0, h.index() as i64, h.top_px()]);
    [f(geometry.next(hit)), f(geometry.previous(hit))]
}

#[test]
fn testLastRowFollowsMutationsAndIndependentSnapshots() {
    let mut rows = RowGeometry::new();
    let check = |geometry: &RowGeometry| {
        let expected = all_hits(geometry).last().copied();
        for _ in 0..2 {
            assert_eq!(geometry.last(), expected);
        }
    };
    let specs: Vec<RowSpec> = (0..32i64)
        .map(|i| RowSpec::new(RowKey(i), i, RowFlags::EMPTY, HistoryOrder::new(i, 0), false))
        .collect();
    check(&rows);
    rows.replace_all(&specs);
    check(&rows);
    let snapshot = rows.clone();
    let last_idx = rows.count() as isize - 1;
    move_row(&mut rows, specs[0].key, last_idx);
    check(&rows);
    let _ = rows.replace_height(specs[2].key, 0);
    rows.set_flags(specs[0].key, RowFlags::SPONSORED);
    check(&rows);
    assert!(rows.rename(specs[0].key, RowKey(100)));
    check(&rows);
    rows.remove_single(RowKey(100));
    check(&rows);
    let end = rows.count() as isize;
    rows.insert(&[specs[0]], end);
    check(&rows);
    let end = rows.count() as isize;
    rows.remove_range(12..end);
    check(&rows);
    rows.replace_all(&[]);
    check(&rows);
    let rev: Vec<RowSpec> = specs.iter().rev().copied().collect();
    rows.replace_all(&rev);
    check(&rows);
    check(&snapshot);
}

#[test]
fn testMatchesReferenceGeometryUnderRandomOps() {
    let seeds: usize = std::env::var("ROW_GEOMETRY_SEEDS").ok().and_then(|s| s.parse().ok()).unwrap_or(20);
    let steps: usize = std::env::var("ROW_GEOMETRY_OPS").ok().and_then(|s| s.parse().ok()).unwrap_or(2000);
    let first_seed: u64 = std::env::var("ROW_GEOMETRY_SEED").ok().and_then(|s| s.parse().ok()).unwrap_or(1);
    for seed in first_seed..(first_seed + seeds as u64) {
        let mut diff = GeometryDifferential::new(seed);
        for step in 0..steps {
            let op = diff.next_op();
            let op_desc = format!("{op:?}");
            let failure = diff
                .apply(op)
                .or_else(|| diff.compare_cheaply())
                .or_else(|| if step % 50 == 49 || step == steps - 1 { diff.compare_fully() } else { None });
            if let Some(failure) = failure {
                panic!("seed {seed} step {step} {op_desc}: {failure}");
            }
        }
    }
}

#[test]
fn testBatchInsertDeduplicatesAndMatchesSingleInserts() {
    let mut tree = RowGeometry::with_capacity(256);
    let mut rows = make_rows(0, 96, 27);
    tree.replace_all(&rows);
    tree.remove_range(6..49);
    rows.drain(6..49);
    let retained = tree.clone();
    for i in 0..80isize {
        let index = (i * 37) % (rows.len() as isize + 7) - 3;
        let row = RowSpec::new(RowKey(1000 + i as i64), (i % 31) as Px, RowFlags::EMPTY, HistoryOrder::new(i as i64, 0), false);
        let mut added = Vec::new();
        assert_eq!(tree.insert_with(&[rows[0], row, row, rows[1]], index, |r| added.push(r.key)), 1);
        assert_eq!(added, vec![row.key]);
        let clamped = index.max(0).min(rows.len() as isize) as usize;
        rows.insert(clamped, row);
    }
    assert_rows(&rows, &tree, false);
    assert_eq!(retained.count(), 53);
    assert_eq!(tree.insert_with(&[rows[0], rows[1]], 0, |_| panic!("should not insert")), 0);

    let mut bulk = RowGeometry::new();
    let initial = make_rows(0, 47, 60);
    bulk.replace_all(&initial);
    bulk.remove_range(8..39);
    let snapshot = bulk.clone();
    let mut reference = bulk.clone();
    for (start, length) in [(7usize, 17usize), (0, 29), (62, 128), (45, 300)] {
        let batch: Vec<RowSpec> = (0..length as i64)
            .map(|i| RowSpec::new(RowKey(500 + (start as i64) * 1000 + i), i % 73, RowFlags::EMPTY, HistoryOrder::new(i, 0), false))
            .collect();
        let mut input = Vec::with_capacity(1 + batch.len() * 2);
        input.push(initial[0]);
        input.extend_from_slice(&batch);
        input.extend(batch.iter().rev().copied());
        let mut accepted = Vec::new();
        assert_eq!(bulk.insert_with(&input, start as isize, |r| accepted.push(r.key)), length);
        let expected_keys: Vec<RowKey> = batch.iter().map(|r| r.key).collect();
        assert_eq!(accepted, expected_keys);
        for (index, &row) in batch.iter().enumerate() {
            reference.insert(&[row], (start + index) as isize);
        }
        assert_eq!(all_hits(&bulk), all_hits(&reference));
    }
    assert_eq!(snapshot.count(), 16);
}

#[test]
fn testRemoveRangeSplicesAndSlotRecyclingPreserveRanksOffsetsAndSnapshots() {
    let small: Vec<RowSpec> = (0..32i64)
        .map(|i| {
            let h = if i % 5 == 0 { RowSpec::MAX_HEIGHT_PX } else { i % 3 };
            RowSpec::new(RowKey(i), h, RowFlags::EMPTY, HistoryOrder::new(i, 0), false)
        })
        .collect();
    let mut original = RowGeometry::new();
    original.replace_all(&small);
    for lower in 0..(small.len() - 1) {
        for upper in (lower + 2)..=small.len() {
            let mut tree = original.clone();
            tree.remove_range((lower as isize)..(upper as isize));
            let mut expected = small[..lower].to_vec();
            expected.extend_from_slice(&small[upper..]);
            assert_rows(&expected, &tree, false);
            for row in &small[lower..upper] {
                assert!(!tree.contains(row.key));
            }
        }
    }
    assert_eq!(original.total_px(), small.iter().map(|r| r.height_px()).sum::<Px>());

    let uneven: Vec<RowSpec> = (0..128i64)
        .map(|i| {
            let h = if i % 7 == 0 { RowSpec::MAX_HEIGHT_PX } else { i % 5 };
            RowSpec::new(RowKey(i), h, RowFlags::EMPTY, HistoryOrder::new(i, 0), false)
        })
        .collect();
    for gap in [0..1usize, 0..93, 1..127, 19..20, 31..96, 123..128, 0..128] {
        let mut tree = RowGeometry::with_capacity(uneven.len());
        tree.replace_all(&uneven);
        tree.remove_range((gap.start as isize)..(gap.end as isize));
        let remaining = tree.clone();
        assert_eq!(tree.insert(&uneven[gap.clone()], gap.start as isize), gap.len());
        let top = assert_rows(&uneven, &tree, true);
        let gap_sum: Px = uneven[gap].iter().map(|r| r.height_px()).sum();
        assert_eq!(remaining.total_px(), top - gap_sum);
    }

    let mut recycled = RowGeometry::with_capacity(127);
    for pass in 0..3i64 {
        let batch: Vec<RowSpec> = (0..127i64)
            .map(|i| RowSpec::new(RowKey(i), (i * 19 + pass) % 47, RowFlags::EMPTY, HistoryOrder::new(i, 0), false))
            .collect();
        let cnt = recycled.count() as isize;
        recycled.remove_range(0..cnt);
        assert_eq!(recycled.insert(&batch, 0), batch.len());
        let snapshot = recycled.clone();
        for row in batch.iter().rev() {
            let _ = recycled.replace_height(row.key, row.height_px() + 1);
        }
        let grown: Vec<RowSpec> = batch.iter().map(|r| RowSpec::new(r.key, r.height_px() + 1, RowFlags::EMPTY, r.order, false)).collect();
        assert_rows(&grown, &recycled, true);
        assert_eq!(snapshot.total_px(), batch.iter().map(|r| r.height_px()).sum::<Px>());
    }

    let mut frag = RowGeometry::with_capacity(200);
    frag.insert(&make_rows(0, 200, 20), 0);
    frag.remove_range(20..55);
    let snap = frag.clone();
    let hit = snap.hit(RowKey(100)).unwrap();
    let replacement = make_rows(70, 50, 30);
    let mut doubled = replacement.clone();
    doubled.extend_from_slice(&replacement);
    frag.replace_all(&doubled);
    assert_eq!(frag.count(), 50);
    assert_eq!(frag.next(&hit).map(|h| h.top_px()), Some(930));
    assert_eq!(snap.next(&hit).map(|h| h.index()), Some(66));
    frag.replace_all(&[]);
    assert_eq!(frag.hit(hit.key()), None);
    assert_eq!(frag.total_px(), 0);
}

#[test]
fn testZeroHeightEdgesAndScanLimits() {
    let mut empty = RowGeometry::new();
    assert_eq!(empty.row_at(0), None);
    assert_eq!(empty.first(), None);
    assert_eq!(empty.last(), None);
    assert_eq!(empty.total_px(), 0);
    empty.remove_range(0..3);
    assert_eq!(empty.count(), 0);

    let mut geometry = RowGeometry::new();
    let mut specs = Vec::new();
    for i in 0..24i64 {
        let mut flags = RowFlags::EMPTY;
        if i < 4 || i == 10 {
            flags = flags.union(RowFlags::READING_EXCLUDED);
        }
        if i >= 20 {
            flags = flags.union(RowFlags::SPONSORED);
        }
        let h = if i == 0 || i == 4 || i == 11 || i == 23 { 0 } else { 20 + i };
        specs.push(RowSpec::new(RowKey(i), h, flags, HistoryOrder::new(i, 0), false));
    }
    geometry.replace_all(&specs);
    let zero_keys: HashSet<RowKey> = specs.iter().filter(|r| r.height_px() == 0).map(|r| r.key).collect();
    for y in -2..=(geometry.total_px() + 2) {
        if let Some(hit) = geometry.row_at(y) {
            assert!(!zero_keys.contains(&hit.key()));
            assert!(hit.top_px() <= y && y < hit.bottom_px());
        } else {
            assert!(y < 0 || y >= geometry.total_px());
        }
    }
    assert_eq!(geometry.first_reading_anchor(-10, 0), None);
    assert_eq!(geometry.first_reading_anchor(-10, 5), None);
    assert_eq!(geometry.first_reading_anchor(-10, 6).map(|h| h.key()), Some(RowKey(5)));
    let top10 = geometry.top_px(RowKey(10)).unwrap();
    assert_eq!(geometry.first_reading_anchor(top10, 3).map(|h| h.key()), Some(RowKey(12)));
    assert_eq!(geometry.first_reading_anchor(geometry.total_px(), 64), None);
    assert_eq!(geometry.last_pin_target(0), None);
    assert_eq!(geometry.last_pin_target(4), None);
    assert_eq!(geometry.last_pin_target(5).map(|h| h.key()), Some(RowKey(19)));
    assert_eq!(geometry.next(&geometry.last().unwrap()), None);
    assert_eq!(geometry.previous(&geometry.first().unwrap()), None);

    let snap = geometry.clone();
    geometry.set_flags(RowKey(5), RowFlags::SPONSORED);
    assert_eq!(snap.hit(RowKey(5)).map(|h| h.flags()), Some(RowFlags::EMPTY));
    assert_eq!(geometry.hit(RowKey(5)).map(|h| h.flags()), Some(RowFlags::SPONSORED));
    let before_remove = geometry.hit(RowKey(12)).unwrap();
    assert_eq!(geometry.remove(RowKey(12)), Some(before_remove));
    assert_eq!(geometry.hit(RowKey(12)), None);
    assert_eq!(snap.hit(RowKey(12)), Some(before_remove));
}

#[test]
fn testLowerBoundFindsTheFirstRowAtOrAfterAnOrder() {
    let mut geometry = RowGeometry::new();
    let orders: [(i64, i32); 8] = [(10, 0), (20, 0), (20, 1), (20, 1), (30, 0), (40, 0), (40, 2), (50, 0)];
    let specs: Vec<RowSpec> = orders
        .iter()
        .enumerate()
        .map(|(i, &(maj, min))| RowSpec::new(RowKey(i as i64), 10, RowFlags::EMPTY, HistoryOrder::new(maj, min), false))
        .collect();
    geometry.insert(&specs, 0);
    for (major, minor, expected) in [
        (0, 0, Some(0)),
        (10, 0, Some(0)),
        (10, 1, Some(1)),
        (15, 0, Some(1)),
        (20, 1, Some(2)),
        (31, 0, Some(5)),
        (40, 1, Some(6)),
        (50, 0, Some(7)),
        (51, 0, None),
    ] {
        assert_eq!(geometry.lower_bound(HistoryOrder::new(major, minor)).map(|h| h.index()), expected);
    }
    assert_eq!(RowGeometry::new().lower_bound(HistoryOrder::new(0, 0)), None);
    let mut big = RowGeometry::new();
    let big_specs: Vec<RowSpec> = (0..5_000i64)
        .map(|i| RowSpec::new(RowKey(i), 7, RowFlags::EMPTY, HistoryOrder::new(i / 3, 0), false))
        .collect();
    big.insert(&big_specs, 0);
    let mut probe = -2i64;
    while probe <= 1_670 {
        let expected = if probe <= 0 {
            Some(0)
        } else if probe > 1_666 {
            None
        } else {
            Some((probe * 3) as usize)
        };
        assert_eq!(big.lower_bound(HistoryOrder::new(probe, 0)).map(|h| h.index()), expected);
        probe += 37;
    }
}

#[test]
fn testRescaleAndHeightClamping() {
    let one = PixelScale::new(1);
    let three = PixelScale::new(3);
    let mut geometry = RowGeometry::new();
    let mut reference = ReferenceGeometry::new();
    let heights: [Px; 10] = [0, 1, 2, 3, 5, 7, 100, 101, 333, RowSpec::MAX_HEIGHT_PX];
    let specs: Vec<RowSpec> = heights
        .iter()
        .enumerate()
        .map(|(i, &h)| RowSpec::new(RowKey(i as i64), h, RowFlags::EMPTY, HistoryOrder::new(i as i64, 0), false))
        .collect();
    geometry.insert(&specs, 0);
    reference.insert(&specs, 0);
    let snap = geometry.clone();
    geometry.rescale(PixelScale::TWO, one);
    reference.rescale(PixelScale::TWO, one);
    assert_eq!(geometry.total_px(), reference.total_px());
    assert_eq!(snap.height_px(RowKey(8)), Some(333));
    let rescaled: Vec<Option<Px>> = (0..9i64).map(|i| geometry.height_px(RowKey(i))).collect();
    assert_eq!(rescaled, vec![Some(0), Some(1), Some(1), Some(2), Some(3), Some(4), Some(50), Some(51), Some(167)]);
    geometry.rescale(one, three);
    reference.rescale(one, three);
    assert_eq!(geometry.height_px(RowKey(9)), Some(RowSpec::MAX_HEIGHT_PX));
    assert_eq!(geometry.total_px(), reference.total_px());
    geometry.rescale(three, PixelScale::TWO);
    reference.rescale(three, PixelScale::TWO);
    assert_eq!(geometry.total_px(), reference.total_px());
    for (from, val, to, exp) in [
        (PixelScale::TWO, 3, one, 2),
        (PixelScale::TWO, -3, one, -2),
        (PixelScale::TWO, 5, three, 8),
        (three, 4, one, 1),
        (three, 5, one, 2),
    ] {
        assert_eq!(from.rescale(val, to), exp);
    }
    let _ = geometry.replace_height(RowKey(0), Px::MAX);
    reference.set_height(RowKey(0), Px::MAX);
    assert_eq!(geometry.height_px(RowKey(0)), Some(RowSpec::MAX_HEIGHT_PX));
    assert_eq!(geometry.total_px(), reference.total_px());
}

#[test]
fn testResizeClampAndCopyOnWrite() {
    let mut geometry = uniform_geometry(400, 80);
    let _ = geometry.replace_height(RowKey(2), 0);
    let _ = geometry.replace_height(RowKey(3), RowSpec::MAX_HEIGHT_PX);
    let unchanged = geometry.clone();
    for (key, h) in [(1, 80), (2, -1), (3, Px::MAX), (400, 10)] {
        let _ = geometry.replace_height(RowKey(key), h);
    }
    assert_eq!(geometry.total_px(), unchanged.total_px());
    move_row(&mut geometry, RowKey(90), 320);
    geometry.remove_range(40..80);
    geometry.insert(&make_rows(500, 40, 80), 150);
    let snapshot = geometry.clone();
    let mut top: Px = 0;
    for (index, row) in all_hits(&geometry).into_iter().enumerate() {
        let height = if index % 3 == 0 { 0 } else { (200 + index) as Px };
        let _ = geometry.replace_height(row.key(), height);
        assert_eq!(geometry.top_px(row.key()), Some(top));
        top += height;
    }
    assert_eq!(geometry.total_px(), top);
    assert_eq!(snapshot.total_px(), unchanged.total_px());
}

#[test]
fn testStaleEditedAndForeignHitsFollowCurrentGeometry() {
    let mut geometry = uniform_geometry(10, 100);
    let hit = geometry.hit(RowKey(5)).unwrap();
    let _ = geometry.replace_height(RowKey(2), 300);
    assert_eq!(neighbours(&geometry, &hit), [vec![6, 6, 800], vec![4, 4, 600]]);
    let _ = geometry.remove(RowKey(0));
    assert_eq!(neighbours(&geometry, &hit), [vec![6, 5, 700], vec![4, 3, 500]]);
    move_row(&mut geometry, RowKey(9), 0);
    assert_eq!(neighbours(&geometry, &hit), [vec![6, 6, 800], vec![4, 4, 600]]);
    let hand_made = RowHit::new(RowKey(5), 0, -7, 0, RowFlags::EMPTY, HistoryOrder::new(0, 0));
    assert_eq!(neighbours(&geometry, &hand_made), [vec![6, 6, 800], vec![4, 4, 600]]);
    let fresh = geometry.hit(RowKey(5)).unwrap();
    let kept = geometry.clone();
    let _ = geometry.replace_height(RowKey(1), 1_000);
    assert_eq!(kept.next(&fresh).map(|h| h.top_px()), Some(800));
    assert_eq!(geometry.next(&fresh).map(|h| h.top_px()), Some(1_700));
    geometry.rename(RowKey(5), RowKey(55));
    assert_eq!(geometry.next(&fresh), None);
    assert_eq!(geometry.previous(&fresh), None);
    assert_eq!(geometry.next(&geometry.hit(RowKey(55)).unwrap()).map(|h| h.key()), Some(RowKey(6)));

    let plain = uniform_geometry(10, 100);
    let base_hit = plain.hit(RowKey(5)).unwrap();
    let mut shifted = base_hit;
    shifted.set_top_px(shifted.top_px() - 30);
    let mut reindexed = base_hit;
    reindexed.set_index(2);
    let mut rekeyed = base_hit;
    rekeyed.set_key(RowKey(8));
    let mut regrown = base_hit;
    regrown.set_height_px(40);
    regrown.set_flags(RowFlags::SPONSORED);
    for (h, expected) in [
        (shifted, [vec![6, 6, 600], vec![4, 4, 400]]),
        (reindexed, [vec![6, 6, 600], vec![4, 4, 400]]),
        (rekeyed, [vec![9, 9, 900], vec![7, 7, 700]]),
        (regrown, [vec![6, 6, 600], vec![4, 4, 400]]),
    ] {
        assert_eq!(neighbours(&plain, &h), expected);
    }

    let mut left = plain.clone();
    let mut right = plain;
    let _ = left.replace_height(RowKey(1), 500);
    let _ = right.replace_height(RowKey(2), 50);
    assert_eq!(neighbours(&right, &left.hit(RowKey(5)).unwrap()), [vec![6, 6, 550], vec![4, 4, 350]]);
    assert_eq!(neighbours(&left, &right.hit(RowKey(5)).unwrap()), [vec![6, 6, 1_000], vec![4, 4, 800]]);
    assert_eq!(neighbours(&uniform_geometry(10, 300), &base_hit), [vec![6, 6, 1_800], vec![4, 4, 1_200]]);
}
