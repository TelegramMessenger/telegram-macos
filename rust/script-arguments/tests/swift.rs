#[allow(dead_code)]
#[path = "../examples/check_diff.rs"]
mod harness;

#[test]
fn recorded_swift_answers() {
    let recorded = include_str!("swift.txt");
    assert!(recorded.lines().count() > 60);
    for line in recorded.lines() {
        let (call, answer) = line.rsplit_once('\t').unwrap();
        assert_eq!(harness::replay(call), answer, "{call}");
    }
}
