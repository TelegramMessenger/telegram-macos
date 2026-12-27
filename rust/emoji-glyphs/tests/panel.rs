mod cases;

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap())
        .collect()
}

#[test]
fn panel_matches_swift() {
    let recorded = include_str!("panel.txt");
    for (number, line) in recorded.lines().enumerate() {
        let (case, answer) = line.split_once('\t').unwrap();
        assert_eq!(cases::answer(&bytes(case)), bytes(answer), "case {number}");
    }
    assert!(recorded.lines().count() > 20);
}
