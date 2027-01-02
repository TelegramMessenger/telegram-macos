#![forbid(unsafe_code)]
mod common;
#[test]
fn recorded() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 480);
    for (i, line) in answers.lines().enumerate() {
        let expected = match i {
            372 | 470 => {
                let (before, after) = line.rsplit_once("|4p4|").unwrap();
                let kept_seconds = 1_f64;
                format!("{before}|4p4;n{}n|{after}", kept_seconds.to_bits())
            }
            _ => line.to_owned(),
        };
        assert_eq!(expected, common::answer(i), "{i}");
    }
}
