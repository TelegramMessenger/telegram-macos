use std::collections::HashMap;

use telegram_chat_position::*;

use super::support::fuzz_streams::{self, FuzzProfile};
use super::support::harness;
use super::support::invariants::{InvariantId, Violation};
use super::support::scenario::Scenario;

fn signature(v: &Violation) -> String {
    let cleaned: String = v.detail.chars().filter(|c| !c.is_ascii_digit() && *c != '-' && *c != '.').collect();
    format!("{} {cleaned}", v.invariant.raw_value())
}

fn violations(scenario: &Scenario) -> Vec<Violation> {
    let run = harness::run(scenario.clone(), PositionConfiguration::new());
    let mut found = run.result.violations.clone();
    if run.result.worst_blank_pt() > 0.0 {
        found.push(Violation { invariant: InvariantId::Rest, frame: -1, key: None, detail: format!("blank {} pt", run.result.worst_blank_pt()) });
    }
    found
}

#[test]
fn testRandomStreamsRunCleanThroughTheOracle() {
    let seeds: u64 = std::env::var("CHP_FUZZ_SEEDS").ok().and_then(|s| s.parse().ok()).unwrap_or(8);
    let first_seed: u64 = std::env::var("CHP_FUZZ_FIRST_SEED").ok().and_then(|s| s.parse().ok()).unwrap_or(1);
    let profiles: Vec<FuzzProfile> = match std::env::var("CHP_FUZZ_PROFILES") {
        Ok(names) => names.split(',').filter_map(FuzzProfile::from_raw).collect(),
        Err(_) => FuzzProfile::ALL.to_vec(),
    };
    let shrinks = std::env::var("CHP_FUZZ_NO_SHRINK").is_err();
    let mut classes: HashMap<String, (usize, String)> = HashMap::new();
    let mut order: Vec<String> = Vec::new();
    for profile in profiles {
        for seed in first_seed..(first_seed + seeds) {
            let scenario = fuzz_streams::scenario(profile, seed, 240);
            let found = violations(&scenario);
            let Some(first) = found.first() else { continue };
            let sig = signature(first);
            if let Some(entry) = classes.get_mut(&sig) {
                entry.0 += 1;
                continue;
            }
            let mut example = format!("{} seed {seed}: {first}", profile.raw_value());
            if shrinks {
                let shrunk = fuzz_streams::shrink(&scenario, |s| violations(s).iter().any(|v| signature(v) == sig));
                let vs: Vec<String> = violations(&shrunk).into_iter().take(3).map(|v| v.to_string()).collect();
                example.push_str(&format!("\n{}\n{}", fuzz_streams::describe(&shrunk), vs.join("\n")));
            }
            classes.insert(sig.clone(), (1, example));
            order.push(sig);
        }
    }
    let report: Vec<String> = order.iter().map(|s| format!("[{}x] {}", classes[s].0, classes[s].1)).collect();
    assert_eq!(report, Vec::<String>::new(), "{}", report.join("\n\n"));
}
