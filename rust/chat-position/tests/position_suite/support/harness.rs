use std::ops::RangeInclusive;

use telegram_chat_position::*;

use super::contract_referee::ContractReferee;
use super::invariants::{InvariantId, TOLERANCE_PT};
use super::scenario::Scenario;
use super::scenario_runner::{RunResult, ScenarioRunner};

pub const DEFAULT_INVARIANTS: [InvariantId; 3] = [InvariantId::Instant, InvariantId::Presence, InvariantId::Rest];

pub struct EngineRun {
    pub result: RunResult,
    pub runner: ScenarioRunner,
}

impl EngineRun {
    pub fn engine(&self) -> &PositionEngine {
        &self.runner.decider
    }

    pub fn decisions(&self) -> &[(Decision, isize)] {
        &self.result.decisions
    }

    pub fn ends(&self, id: IntentId) -> Vec<NavigationEnd> {
        self.result.navigation_ends.iter().filter(|(e, _)| e.id == id).map(|(e, _)| *e).collect()
    }

    pub fn teleports(&self, from_frame: isize) -> usize {
        let samples: Vec<_> = self.result.samples.iter().filter(|s| s.frame >= from_frame).collect();
        samples
            .windows(2)
            .filter(|w| (w[1].presented_offset_pt - w[0].presented_offset_pt).abs() > w[1].height_pt)
            .count()
    }

    pub fn requests_matching(&self, mut pred: impl FnMut(&AdapterRequest) -> bool) -> Vec<AdapterRequest> {
        self.result
            .decisions
            .iter()
            .flat_map(|(d, _)| d.requests.iter().copied())
            .filter(|r| pred(r))
            .collect()
    }

    pub fn assert_still(&self, rows: &[RowKey], frames: RangeInclusive<isize>, tolerance: f64, name: &str) {
        let mut failures = Vec::new();
        for &key in rows {
            let Some(first) = self.result.row(key, *frames.start()) else {
                failures.push(format!("row {} is not sampled at frame {}", key.0, frames.start()));
                continue;
            };
            for f in *frames.start()..=*frames.end() {
                let Some(row) = self.result.row(key, f) else { continue };
                if (row.presented_top_pt - first.presented_top_pt).abs() > tolerance {
                    failures.push(format!("row {} moved {} pt by frame {f}", key.0, row.presented_top_pt - first.presented_top_pt));
                    break;
                }
            }
        }
        assert_eq!(failures, Vec::<String>::new(), "{name}");
    }

    pub fn assert_placed(&self, key: RowKey, line_pt: f64, at_frame: isize, tolerance: f64, name: &str) {
        let row = self.result.row(key, at_frame).unwrap_or_else(|| panic!("{name}: row {} is not sampled at frame {at_frame}", key.0));
        assert!(
            (row.presented_top_pt - line_pt).abs() <= tolerance,
            "{name}: row {} top {} != {line_pt} (tol {tolerance})",
            key.0,
            row.presented_top_pt
        );
    }

    pub fn assert_ended(&self, id: IntentId, landed: bool, name: &str) {
        let ended: Vec<bool> = self.ends(id).into_iter().map(|e| e.landed).collect();
        assert_eq!(ended, vec![landed], "{name}");
    }
}

pub fn key(row: usize) -> RowKey {
    RowKey(1_000 + row as i64)
}

pub fn run(scenario: Scenario, configuration: PositionConfiguration) -> EngineRun {
    let engine = PositionEngine::new(scenario.world.lines(), configuration, 512);
    let referee = ContractReferee::new(configuration.motion);
    let mut runner = ScenarioRunner::new(scenario, engine, Some(referee));
    let result = runner.run();
    EngineRun { result, runner }
}

pub fn run_checked(scenario: Scenario, configuration: PositionConfiguration, label: Option<&str>, invariants: &[InvariantId]) -> EngineRun {
    let name = label.map(str::to_string).unwrap_or_else(|| scenario.name.clone());
    let r = run(scenario, configuration);
    assert_clean(&r, &name, invariants);
    r
}

pub fn assert_clean(run: &EngineRun, name: &str, invariants: &[InvariantId]) {
    let v: Vec<String> = run.result.violations.iter().map(ToString::to_string).collect();
    assert_eq!(v, Vec::<String>::new(), "{name}");
    for &inv in invariants {
        assert!(
            run.result.checks_by_invariant.get(&inv).copied().unwrap_or(0) > 0,
            "{name} never evaluates {}",
            inv.raw_value()
        );
    }
    assert_eq!(run.result.worst_blank_pt(), 0.0, "{name} shows a blank");
}

pub fn assert_approx(actual: f64, expected: f64, accuracy: f64, msg: &str) {
    assert!((actual - expected).abs() <= accuracy, "{msg}: actual {actual} vs expected {expected} (tol {accuracy})");
}

pub fn default_tolerance() -> f64 {
    TOLERANCE_PT
}

pub fn row_hits(engine: &PositionEngine) -> Vec<RowHit> {
    let mut hits = Vec::new();
    engine.first_row(-engine.offset_px()..Px::MAX, |hit| {
        hits.push(hit);
        false
    });
    hits
}
