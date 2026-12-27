use telegram_chat_position::*;

use super::support::harness::{assert_approx, run_checked, EngineRun, DEFAULT_INVARIANTS};
use super::support::scenario::{JumpSpec, LocationSpec, RowRef, Scenario, ScenarioEvent, ScenarioStart};

fn commands(r: &EngineRun, mut pred: impl FnMut(&HighlightCommand) -> bool) -> Vec<(isize, HighlightCommand)> {
    r.decisions()
        .iter()
        .flat_map(|(d, f)| d.highlights.iter().copied().map(move |c| (*f, c)))
        .filter(|(_, c)| pred(c))
        .collect()
}

#[test]
fn testHighlightLifecycleSupersessionDeleteRenameAndOptOut() {
    let c119 = run_checked(
        Scenario::new("C119", ScenarioStart::Reading(108, 0.0), 200)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(60, ScenarioEvent::Grow { target: RowRef::R(104), by_pt: 30.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let landing = c119.result.landing_frame(0).unwrap();
    assert_eq!(c119.result.highlight_starts.iter().map(|h| h.frame).collect::<Vec<_>>(), vec![landing]);
    let clears = commands(&c119, |c| matches!(c, HighlightCommand::Clear { .. }));
    assert_eq!(clears.len(), 1);
    assert_approx((clears[0].0 - landing) as f64 / 120.0, 1.0, 2.0 / 120.0, "C119 clear");
    assert!(c119.decisions().iter().filter(|(_, f)| *f == 60).all(|(d, _)| d.highlights.is_empty()));

    let c122 = run_checked(
        Scenario::new("C122", ScenarioStart::Reading(108, 0.0), 200)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(60, ScenarioEvent::Jump(RowRef::R(110), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(commands(&c122, |c| matches!(c, HighlightCommand::FadeOut { .. })).into_iter().map(|x| x.0).collect::<Vec<_>>(), vec![60]);
    assert_eq!(c122.result.highlight_starts.len(), 2);

    let c123 = run_checked(
        Scenario::new("C123", ScenarioStart::Reading(108, 0.0), 200)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(60, ScenarioEvent::Jump(RowRef::R(104), JumpSpec { skips_when_fully_visible: true, ..JumpSpec::default() })),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c123.result.highlight_starts.len(), 2);
    assert_eq!(commands(&c123, |c| matches!(c, HighlightCommand::Clear { .. })).into_iter().filter(|x| x.0 == 60).count(), 1);

    let deleted = run_checked(
        Scenario::new("delete", ScenarioStart::Reading(108, 0.0), 120)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(70, ScenarioEvent::Delete(vec![RowRef::R(104)])),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(commands(&deleted, |c| matches!(c, HighlightCommand::Clear { .. })).into_iter().map(|x| x.0).collect::<Vec<_>>(), vec![70]);

    let renamed = run_checked(
        Scenario::new("rename", ScenarioStart::Reading(108, 0.0), 120)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(70, ScenarioEvent::Rename { target: RowRef::R(104), to_key: 66_104 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(commands(&renamed, |c| matches!(c, HighlightCommand::Moved { .. })).into_iter().map(|x| x.0).collect::<Vec<_>>(), vec![70]);
    assert!(commands(&renamed, |c| matches!(c, HighlightCommand::Clear { .. })).into_iter().all(|(_, c)| matches!(c, HighlightCommand::Clear { key: RowKey(66_104), .. })));

    let c129 = run_checked(
        Scenario::new("C129", ScenarioStart::Reading(200, 0.0), 200)
            .at(2, ScenarioEvent::Jump(RowRef::R(195), JumpSpec { highlight: None, ..JumpSpec::default() }))
            .at(60, ScenarioEvent::ToNewest)
            .at(130, ScenarioEvent::KeepInPlace(RowRef::R(299))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(c129.result.highlight_starts.is_empty());
}
