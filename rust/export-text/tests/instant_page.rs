#[allow(dead_code)]
#[path = "../examples/instant_pages.rs"]
mod protocol;

#[test]
fn recorded_swift_answers() {
    for (i, line) in include_str!("instant_page.txt").lines().enumerate() {
        let (case, expected) = line.split_once('\t').unwrap();
        assert_eq!(protocol::answer(case), expected, "line {}", i + 1);
    }
}
