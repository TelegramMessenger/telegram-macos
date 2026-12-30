#![forbid(unsafe_code)]

mod line;

#[test]
fn recorded_swift_answers() {
    let mut checked = 0;
    for (number, row) in include_str!("swift.txt").lines().enumerate() {
        let (input, answer) = row.split_once('\t').unwrap();
        assert_eq!(line::answer(input), answer, "line {}", number + 1);
        checked += 1;
    }
    assert_eq!(checked, 300, "incomplete Swift recording");
    assert!(include_str!("swift.txt").ends_with('\n'), "unterminated Swift recording");
}

#[test]
fn counts_that_promise_more_than_there_is_are_refused() {
    use telegram_lottie_request::*;
    for operation in [Operation::Open, Operation::Render] {
        let body = vec![0xff; 2 << 20];
        assert_eq!(Request::decode(operation, &body), None);
    }
    let mut body = 1_i64.to_be_bytes().to_vec();
    for value in [0_i32, 1, 1, 4, 4, 16] {
        body.extend_from_slice(&value.to_be_bytes());
    }
    body.extend_from_slice(&u32::MAX.to_be_bytes());
    assert_eq!(Request::decode(Operation::Render, &body), None);
}

#[test]
fn open_reply_is_28_bytes_with_dimensions_and_rejects_20_byte_legacy_and_draw_ops() {
    use telegram_lottie_request::*;
    let mut legacy = 1_i64.to_be_bytes().to_vec();
    for v in [0_i32, 30, 30] {
        legacy.extend_from_slice(&v.to_be_bytes());
    }
    assert_eq!(legacy.len(), 20);
    assert_eq!(OpenReply::decode(&legacy), None);

    let mut modern = legacy;
    for v in [512_i32, 256] {
        modern.extend_from_slice(&v.to_be_bytes());
    }
    assert_eq!(modern.len(), 28);
    assert!(OpenReply::decode(&modern).is_some());
    assert_eq!(Operation::from_raw(5), None);
    assert_eq!(Operation::from_raw(6), None);
}
