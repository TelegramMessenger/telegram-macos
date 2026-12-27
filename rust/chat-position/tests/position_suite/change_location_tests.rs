use telegram_chat_position::*;

fn assert_mapping(location: ChangeLocation, old_height: Px, new_height: Px, cases: &[(Px, Px)]) {
    for &(point, expected) in cases {
        assert_eq!(location.map(point, old_height, new_height), expected);
    }
}

#[test]
fn testChangeLocationMappings() {
    assert_mapping(ChangeLocation::End, 100, 150, &[(0, 0), (30, 30), (100, 100)]);
    assert_mapping(ChangeLocation::End, 100, 60, &[(30, 30), (80, 60)]);
    assert_mapping(ChangeLocation::End, 100, 0, &[(100, 0)]);
    assert_mapping(ChangeLocation::Start, 100, 150, &[(30, 80), (0, 50), (100, 150)]);
    assert_mapping(ChangeLocation::Start, 100, 60, &[(80, 40), (30, 0), (100, 60)]);
    assert_mapping(ChangeLocation::At(40), 100, 130, &[(10, 10), (39, 39), (40, 70), (90, 120), (100, 130)]);
    assert_mapping(ChangeLocation::At(0), 100, 130, &[(0, 30)]);
    assert_mapping(ChangeLocation::At(100), 100, 130, &[(99, 99)]);
    assert_mapping(ChangeLocation::At(-50), 100, 110, &[(-20, 0)]);
    assert_mapping(ChangeLocation::At(40), 100, 70, &[(10, 10), (40, 40), (55, 40), (69, 40), (70, 40), (90, 60), (100, 70)]);
    assert_mapping(ChangeLocation::At(80), 100, 50, &[(90, 50)]);
    assert_mapping(ChangeLocation::Whole, 100, 60, &[(30, 30), (80, 60)]);
    assert_mapping(ChangeLocation::Whole, 100, 150, &[(80, 80), (100, 100)]);
    assert_mapping(ChangeLocation::Whole, 100, 0, &[(50, 0)]);
    assert_mapping(ChangeLocation::Reflow, 100, 150, &[(10, 15), (33, 50), (67, 101), (100, 150), (0, 0)]);
    assert_mapping(ChangeLocation::Reflow, 100, 70, &[(33, 23), (50, 35)]);
    assert_mapping(ChangeLocation::Reflow, 3, 2, &[(1, 1)]);
    assert_mapping(ChangeLocation::Reflow, 3, 1, &[(1, 0)]);
    assert_mapping(ChangeLocation::Reflow, 0, 150, &[(20, 0)]);
}

#[test]
fn testRegroupMapsIntoTheMergedRow() {
    let cases = [
        (ChangeLocation::End, 100, 20, 260, 120),
        (ChangeLocation::Start, 100, 20, 260, 150),
        (ChangeLocation::Whole, 150, 70, 200, 200),
        (ChangeLocation::Reflow, 100, 20, 460, 240),
        (ChangeLocation::At(100), 0, 20, 260, 20),
        (ChangeLocation::At(100), 150, 10, 260, 190),
    ];
    for (loc, offset, point, new_height, expected) in cases {
        assert_eq!(loc.map_into_regroup(offset, point, 230, new_height), expected);
    }
}
