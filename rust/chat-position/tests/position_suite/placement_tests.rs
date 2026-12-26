use telegram_chat_position::*;

use super::support::make_rows;

fn test_lines() -> Lines {
    Lines::new(2_000, 200, 1_800, 40, 80, PixelScale::TWO)
}

fn world() -> RowGeometry {
    let mut geometry = RowGeometry::new();
    let specs: Vec<RowSpec> = (0..30i64)
        .map(|i| {
            let height = if i == 20 { 2_400 } else if i == 5 { 60 } else { 200 };
            let flags = if i == 5 {
                RowFlags::DATE_HEADER.union(RowFlags::NOT_ANCHORABLE)
            } else if i == 9 {
                RowFlags::UNREAD_DIVIDER
            } else {
                RowFlags::EMPTY
            };
            RowSpec::new(RowKey(i), height, flags, HistoryOrder::new(i, 0), false)
        })
        .collect();
    geometry.insert(&specs, 0);
    geometry
}

fn y(key: i64) -> Px {
    if key < 5 {
        200 * key
    } else if key == 5 {
        1_000
    } else if key <= 20 {
        1_060 + 200 * (key - 6)
    } else {
        6_260 + 200 * (key - 21)
    }
}

fn frame(offset: Px, pin: PinTarget, slack: Px) -> PlacementFrame {
    PlacementFrame::new(test_lines(), offset, slack, pin, 64)
}

fn boundary_world(target_height: Px, target_flags: RowFlags) -> RowGeometry {
    let mut rows = make_rows(0, 10, 200);
    rows.push(RowSpec::new(RowKey(10), target_height, target_flags, HistoryOrder::new(10, 0), false));
    rows.extend(make_rows(11, 10, 200));
    let mut geometry = RowGeometry::new();
    geometry.insert(&rows, 0);
    geometry
}

#[test]
fn testPlacementsAndMissingKeys() {
    let g = world();
    let f = frame(3_000, PinTarget::TUCKED, 0);
    assert_eq!(g.total_px(), 8_060);
    assert_eq!(g.scroll_range(f), -200..=6_300);
    let cases = [
        (Placement::NewestEdge, Some(PlacementResult::new(6_300, None, None))),
        (Placement::OldestEdge, Some(PlacementResult::new(-200, Some(Anchor::new(RowKey(0), 0, Line::Top, 0)), None))),
        (Placement::Top { key: RowKey(8), gap_px: 100 }, Some(PlacementResult::new(y(8) - 300, Some(Anchor::new(RowKey(8), 0, Line::Top, 100)), None))),
        (Placement::Bottom { key: RowKey(12), gap_px: 30 }, Some(PlacementResult::new(y(12) + 200 - 1_770, Some(Anchor::new(RowKey(12), 200, Line::Bottom, -30)), None))),
        (Placement::Center(RowKey(12)), Some(PlacementResult::new(y(12) + 100 - 1_000, Some(Anchor::new(RowKey(12), 100, Line::Mid, 0)), None))),
        (Placement::Center(RowKey(20)), Some(PlacementResult::new(y(20) - 280, Some(Anchor::new(RowKey(20), 0, Line::Top, 80)), None))),
        (Placement::Rect(RowKey(12), FocusRect::new(20, 60)), Some(PlacementResult::new(y(12) + 100 - 1_000, Some(Anchor::new(RowKey(12), 100, Line::Mid, 0)), None))),
        (Placement::Rect(RowKey(20), FocusRect::new(1_000, 1_200)), Some(PlacementResult::new(y(20) + 1_100 - 1_000, Some(Anchor::new(RowKey(20), 1_100, Line::Mid, 0)), None))),
        (Placement::MinimalVisible(RowKey(18)), Some(PlacementResult::new(3_000, Some(Anchor::new(RowKey(18), 0, Line::Top, 260)), None))),
        (Placement::MinimalVisible(RowKey(12)), Some(PlacementResult::new(y(12) - 200, Some(Anchor::new(RowKey(12), 0, Line::Top, 0)), None))),
        (Placement::MinimalVisible(RowKey(20)), Some(PlacementResult::new(y(20) - 200, Some(Anchor::new(RowKey(20), 0, Line::Top, 0)), None))),
        (Placement::MinimalVisible(RowKey(25)), Some(PlacementResult::new(y(25) + 200 - 1_800, Some(Anchor::new(RowKey(25), 0, Line::Top, 1_400)), None))),
        (Placement::Keep(RowKey(18)), Some(PlacementResult::new(3_000, Some(Anchor::new(RowKey(18), 0, Line::Top, 260)), None))),
        (Placement::Keep(RowKey(2)), Some(PlacementResult::new(3_000, Some(Anchor::new(RowKey(2), 0, Line::Top, -2_800)), None))),
        (Placement::Center(RowKey(99)), None),
        (Placement::Keep(RowKey(99)), None),
    ];
    for (request, expected) in cases {
        assert_eq!(g.place(request, f), expected, "{request:?}");
    }
    let empty = RowGeometry::new();
    assert_eq!(empty.scroll_range(f), -1_760..=-1_760);
    assert_eq!(empty.place(Placement::NewestEdge, f), Some(PlacementResult::new(-1_760, None, None)));
    assert_eq!(empty.place(Placement::OldestEdge, f), Some(PlacementResult::new(-1_760, None, Some(EdgeClamp::Newest))));
}

#[test]
fn testEdgeClampsAndSlackRebaseTheLandingAnchor() {
    let lines = test_lines();
    let g = world();
    let newest = g.place(Placement::Center(RowKey(28)), frame(3_000, PinTarget::TUCKED, 0)).unwrap();
    assert_eq!(newest, PlacementResult::new(6_300, Some(Anchor::new(RowKey(28), 100, Line::Mid, 460)), Some(EdgeClamp::Newest)));
    assert_eq!(g.solve(newest.landing.unwrap(), lines), Some(6_300));
    let oldest = g.place(Placement::Center(RowKey(1)), frame(3_000, PinTarget::TUCKED, 0)).unwrap();
    assert_eq!(oldest, PlacementResult::new(-200, Some(Anchor::new(RowKey(1), 100, Line::Mid, -500)), Some(EdgeClamp::Oldest)));
    assert_eq!(g.solve(oldest.landing.unwrap(), lines), Some(-200));
    assert_eq!(g.place(Placement::Center(RowKey(28)), frame(3_000, PinTarget::TUCKED, 300)).and_then(|r| r.clamp), Some(EdgeClamp::Newest));
    let free = g.place(Placement::Center(RowKey(28)), frame(3_000, PinTarget::TUCKED, 500)).unwrap();
    assert_eq!(free.offset_px, y(28) + 100 - 1_000);
    assert_eq!(free.clamp, None);
}

#[test]
fn testTallRowCenterAndRectCoverClampAtReadableBoundary() {
    let lines = test_lines();
    let f = frame(3_000, PinTarget::TUCKED, 0);
    let target: Px = 2_000;
    let fits = boundary_world(lines.readable_px(), RowFlags::EMPTY);
    let centered = PlacementResult::new(1_800, Some(Anchor::new(RowKey(10), 800, Line::Mid, 0)), None);
    assert_eq!(fits.place(Placement::Center(RowKey(10)), f), Some(centered));
    for rect in [FocusRect::new(200, 400), FocusRect::new(1_300, 1_500)] {
        assert_eq!(fits.place(Placement::Rect(RowKey(10), rect), f), Some(centered));
    }
    let tall = boundary_world(lines.readable_px() + 1, RowFlags::EMPTY);
    assert_eq!(tall.place(Placement::Center(RowKey(10)), f), Some(PlacementResult::new(1_720, Some(Anchor::new(RowKey(10), 0, Line::Top, 80)), None)));
    let high = tall.place(Placement::Rect(RowKey(10), FocusRect::new(200, 400)), f).unwrap();
    assert_eq!(high, PlacementResult::new(1_720, Some(Anchor::new(RowKey(10), 300, Line::Mid, -420)), None));
    let low = tall.place(Placement::Rect(RowKey(10), FocusRect::new(1_300, 1_500)), f).unwrap();
    assert_eq!(low, PlacementResult::new(1_801, Some(Anchor::new(RowKey(10), 1_400, Line::Mid, 599)), None));
    for r in [high, low] {
        assert_eq!(tall.solve(r.landing.unwrap(), lines), Some(r.offset_px));
    }
    assert_eq!(target - high.offset_px, lines.top_px + lines.top_clearance_px);
    assert_eq!(target + lines.readable_px() + 1 - low.offset_px, lines.bottom_px);
}

#[test]
fn testPinLineRestGapAndTrailingAdTuckBoundary() {
    let lines = test_lines();
    let g = world();
    let mut no_gap = lines;
    no_gap.rest_gap_px = 0;
    assert_eq!(
        g.total_px() - g.place(Placement::NewestEdge, PlacementFrame::new(no_gap, 0, 0, PinTarget::TUCKED, 64)).unwrap().offset_px,
        lines.bottom_px
    );
    let bottom = g.place(Placement::Bottom { key: RowKey(29), gap_px: 0 }, frame(3_000, PinTarget::TUCKED, 0)).unwrap();
    assert_eq!(g.total_px() - bottom.offset_px, lines.bottom_px);
    assert_eq!(bottom.clamp, None);

    let readable = lines.readable_px();
    let ad: Px = 300;
    for (rest, tucks) in [(600, false), (readable - 1, false), (readable, true), (readable + 1, true)] {
        let mut geometry = RowGeometry::new();
        geometry.insert(
            &[
                RowSpec::new(RowKey(0), rest, RowFlags::EMPTY, HistoryOrder::new(0, 0), false),
                RowSpec::new(RowKey(1), ad, RowFlags::SPONSORED, HistoryOrder::new(1, 0), false),
            ],
            0,
        );
        let true_end = rest + ad - lines.pin_line_px();
        let tucked = rest - lines.pin_line_px();
        assert_eq!(*geometry.scroll_range(frame(3_000, PinTarget::TUCKED, 0)).end(), true_end);
        assert_eq!(geometry.place(Placement::NewestEdge, frame(3_000, PinTarget::TUCKED, 0)).map(|r| r.offset_px), Some(if tucks { tucked } else { true_end }));
        assert_eq!(
            geometry.place(Placement::NewestEdge, frame(3_000, PinTarget::new(100), 0)).map(|r| r.offset_px),
            Some(if tucks { tucked + 100 } else { true_end })
        );
        assert_eq!(
            geometry.place(Placement::NewestEdge, frame(3_000, PinTarget::new(ad), 0)).map(|r| r.offset_px),
            Some(true_end)
        );
    }
}

#[test]
fn testSyntheticRowsTakeNoTopClearance() {
    let lines = test_lines();
    let f = frame(3_000, PinTarget::TUCKED, 0);
    let target: Px = 2_000;
    for flags in [
        RowFlags::NOT_ANCHORABLE,
        RowFlags::NOT_ANCHORABLE.union(RowFlags::DATE_HEADER),
        RowFlags::UNREAD_DIVIDER,
    ] {
        let short = boundary_world(200, flags);
        assert_eq!(
            short.place(Placement::Top { key: RowKey(10), gap_px: 0 }, f),
            Some(PlacementResult::new(target - lines.top_px, Some(Anchor::new(RowKey(10), 0, Line::Top, 0)), None))
        );
        assert_eq!(short.place(Placement::Top { key: RowKey(10), gap_px: 30 }, f).map(|r| r.offset_px), Some(target - 230));
        let tall = boundary_world(2_400, flags);
        assert_eq!(tall.place(Placement::Center(RowKey(10)), f).map(|r| r.offset_px), Some(target - lines.top_px));
        assert_eq!(tall.place(Placement::Rect(RowKey(10), FocusRect::new(0, 100)), f).map(|r| r.offset_px), Some(target - lines.top_px));
    }
    for flags in [RowFlags::EMPTY, RowFlags::SPONSORED] {
        assert_eq!(
            boundary_world(200, flags).place(Placement::Top { key: RowKey(10), gap_px: 0 }, f).map(|r| r.offset_px),
            Some(target - lines.top_px - lines.top_clearance_px)
        );
        assert_eq!(
            boundary_world(2_400, flags).place(Placement::Center(RowKey(10)), f).and_then(|r| r.landing),
            Some(Anchor::new(RowKey(10), 0, Line::Top, 80))
        );
    }
}
