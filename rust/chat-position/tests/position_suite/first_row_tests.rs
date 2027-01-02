use std::collections::HashSet;

use telegram_chat_position::*;

use super::support::world::World;
use super::support::{open_fixture, test_snapshot};

fn opened_engine(zero_heights: &[usize]) -> (PositionEngine, Vec<RowSpec>) {
    let world = World::w300(None, None);
    let mut specs = world.loaded_specs();
    let zeros: HashSet<usize> = zero_heights.iter().copied().collect();
    for idx in zeros {
        specs[idx].set_height_px(0);
    }
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let _ = open_fixture(
        &mut engine,
        specs.clone(),
        OpeningPlacement::Saved { key: specs[150].key, distance_px: 0, order: specs[150].order },
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    (engine, specs)
}

#[test]
fn testFirstRowInScreenRangeSkipsAndStopsAtEnd() {
    let (engine, _) = opened_engine(&[]);
    let lines = engine.lines();
    for shift in [-37, 0, 1, 250, 999] {
        let range = (lines.top_px + shift)..(lines.bottom_px + shift);
        let hit = engine.first_row(range.clone(), |_| true).unwrap();
        assert_eq!(Some(hit.key()), engine.key_at_screen_y(range.start.max(-engine.offset_px())));
        assert_eq!(Some(hit.top_px()), engine.top_px(hit.key()));
        assert_eq!(Some(hit.height_px()), engine.geometry().height_px(hit.key()));
    }
    let mut visited = Vec::new();
    assert_eq!(
        engine.first_row(lines.top_px..lines.bottom_px, |h| {
            visited.push(h);
            false
        }),
        None
    );
    assert!(!visited.is_empty());
    assert!(visited.iter().all(|h| h.top_px() < lines.bottom_px + engine.offset_px()));
    assert_eq!(engine.first_row(lines.top_px..lines.top_px, |_| true), None);

    let (z_engine, specs) = opened_engine(&[152, 153]);
    let range = lines.top_px..lines.bottom_px;
    let first_key = z_engine.first_row(range.clone(), |_| true).unwrap().key();
    let start = specs.iter().position(|r| r.key == first_key).unwrap();
    let mut skipped = 0usize;
    let hit = z_engine
        .first_row(range, |h| {
            let cur = skipped;
            skipped += 1;
            cur >= 4 && h.height_px() > 0
        })
        .unwrap();
    assert_eq!(Some(hit.key()), specs[(start + 4)..].iter().find(|r| r.height_px() > 0).map(|r| r.key));
    assert!(hit.height_px() > 0);
}

#[test]
fn testRowsKeepTheirFlagsAndOrder() {
    let world = World::w300d();
    let specs = world.loaded_specs();
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let _ = open_fixture(
        &mut engine,
        specs.clone(),
        OpeningPlacement::Newest,
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    let actual: Vec<RowSpec> = super::support::harness::row_hits(&engine)
        .into_iter()
        .map(|h| RowSpec::new(h.key(), h.height_px(), h.flags(), h.order(), false))
        .collect();
    assert_eq!(actual, specs);
}
