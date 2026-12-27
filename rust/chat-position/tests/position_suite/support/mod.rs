#[allow(dead_code)]
pub mod contract_referee;
#[allow(dead_code)]
pub mod curves;
#[allow(dead_code)]
pub mod frame_sample;
#[allow(dead_code)]
pub mod fuzz_streams;
#[allow(dead_code)]
pub mod geometry_differential;
#[allow(dead_code)]
pub mod harness;
#[allow(dead_code)]
pub mod history_server;
#[allow(dead_code)]
pub mod invariants;
#[allow(dead_code)]
pub mod oracle;
#[allow(dead_code)]
pub mod position_sim;
#[allow(dead_code)]
pub mod reference_geometry;
#[allow(dead_code)]
pub mod rng;
#[allow(dead_code)]
pub mod scenario;
#[allow(dead_code)]
pub mod scenario_runner;
#[allow(dead_code)]
pub mod sim_geometry;
#[allow(dead_code)]
pub mod sim_residuals;
#[allow(dead_code)]
pub mod sim_rows;
#[allow(dead_code)]
pub mod world;

use telegram_chat_position::*;

pub fn make_rows(first: i64, count: usize, height: Px) -> Vec<RowSpec> {
    (0..count)
        .map(|i| RowSpec::new(RowKey(first + i as i64), height, RowFlags::EMPTY, HistoryOrder::new(first + i as i64, 0), false))
        .collect()
}

pub fn test_snapshot(time: f64, offset: Px, presented: Option<Px>, visible: bool) -> Snapshot {
    Snapshot::new(PositionTime::new(time), offset, presented.unwrap_or(offset), None, visible)
}

pub fn open_fixture(
    engine: &mut PositionEngine,
    rows: Vec<RowSpec>,
    placement: OpeningPlacement,
    window: WindowEdges,
    initial_lines: Option<Lines>,
    animation: TransactionAnimation,
    snapshot: Snapshot,
) -> Decision {
    let intent = Intent::new(engine.mint_intent_id(), IntentKind::Open(Opening::new(placement, None)));
    let tx = PositionTransaction {
        ops: vec![RowOp::ReplaceWindow(rows)],
        window: Some(window),
        lines: initial_lines,
        intents: vec![intent],
        animation,
        cause: TransactionCause::Opening,
        ..PositionTransaction::new()
    };
    engine.apply(&tx, snapshot)
}
