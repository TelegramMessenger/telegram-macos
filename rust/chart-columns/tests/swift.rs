use telegram_chart_columns::{Chart, read_as};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|at| u8::from_str_radix(&hex[at..at + 2], 16).unwrap()).collect()
}

fn written(chart: Option<Chart>) -> Vec<u8> {
    let Some(chart) = chart else { return vec![0] };
    let mut out = vec![1];
    let size = |out: &mut Vec<u8>, size: usize| out.extend((size as u32).to_le_bytes());
    let numbers = |out: &mut Vec<u8>, values: &[f64]| {
        size(out, values.len());
        out.extend(values.iter().flat_map(|value| value.to_bits().to_le_bytes()));
    };
    numbers(&mut out, &chart.x);
    size(&mut out, chart.series.len());
    for series in chart.series {
        for text in [series.name, series.color] {
            size(&mut out, text.len());
            out.extend(text.bytes());
        }
        numbers(&mut out, &series.values);
    }
    out
}

#[test]
fn every_recorded_answer_of_swift() {
    let mut count = 0;
    for line in include_str!("recorded.txt").lines() {
        let (input, answer) = line.split_once(' ').unwrap();
        let input = String::from_utf8(bytes(input)).unwrap();
        for apple in [false, true] {
            assert_eq!(written(read_as(&input, apple)), bytes(answer), "{input}");
        }
        count += 1;
    }
    assert!(count > 150);
}

fn chart(y: &str, names: &str) -> String {
    format!(
        r#"{{"columns":[["x",1700000000000],["y0",{y}]],"types":{{"x":"x","y0":"line"}},"names":{names},"colors":{{"y0":"red"}}}}"#
    )
}

#[test]
fn numeric_columns_keep_mixed_values_and_their_order() {
    let text = r#"{"columns":[["y0", -7, true, "2.5", 1e2, 9007199254740993], ["x", 0, 1, 2, 3, 24000]],
        "names":{"y0":"Visits"},"colors":{"y0":"red"},"types":{"y0":"line","x":"x"}}"#;
    for apple in [false, true] {
        let chart = read_as(text, apple).unwrap();
        assert_eq!(chart.x, [0.0, 1.0, 2.0, 3.0, 24.0]);
        assert_eq!(chart.series[0].values, [-7.0, 1.0, 2.5, 100.0, 9007199254740992.0]);
    }
}

#[test]
fn an_unusable_column_only_invalidates_the_selected_value() {
    let names = r#"{"y0":"a"}"#;
    for bad in ["null", "[]", "{}", "01", "1 2", "1,2"] {
        for apple in [false, true] {
            assert!(read_as(&chart(bad, names), apple).is_none(), "{bad}");
        }
    }
    let duplicate = chart("1", r#"{"y0":"a"},"columns":[["x",1],["y0",{}]]"#);
    assert!(read_as(&duplicate, true).is_some());
    assert!(read_as(&duplicate, false).is_none());
}

#[test]
fn a_repeated_key_is_the_first_one_on_apple_and_the_last_one_elsewhere() {
    let text = chart("1", r#"{"y0":"a","y0":"b"}"#);
    let name = |apple| read_as(&text, apple).unwrap().series[0].name.to_string();
    assert_eq!((name(true), name(false)), ("a".to_owned(), "b".to_owned()));
}

#[test]
fn apple_refuses_long_numbers_that_its_decimal_cannot_hold() {
    let names = r#"{"y0":"a"}"#;
    for number in ["1.234567890123456789e-129", "7473699e+0227"] {
        let text = chart(number, names);
        assert!(read_as(&text, true).is_none(), "{number}");
        assert!(read_as(&text, false).is_some(), "{number}");
    }
}

#[test]
fn apple_takes_a_number_too_far_below_zero_for_null_where_nobody_reads_it() {
    let text = chart("1", r#"{"y0":"a"},"unused":-1e400"#);
    assert!(read_as(&text, true).is_some());
    assert!(read_as(&text, false).is_none());
}

#[test]
fn apple_counts_the_digits_of_a_long_number_and_the_others_its_length() {
    let text = chart("-4.016085139410451e-84", r#"{"y0":"a"}"#);
    let bits = |apple| read_as(&text, apple).unwrap().series[0].values[0].to_bits();
    assert_eq!(bits(true), (-4.016085139410451e-84f64).to_bits());
    assert_eq!(bits(false), bits(true) + 5);
}

#[test]
fn a_zero_byte_ends_a_number_only_on_apple_systems() {
    let text = chart(r#""1\u0000""#, r#"{"y0":"a"}"#);
    assert!(read_as(&text, false).is_none());
    assert!(read_as(&text, true).is_some());
}

#[test]
fn a_capital_x_is_not_a_number() {
    let text = chart(r#""0X1.8p1""#, r#"{"y0":"a"}"#);
    for apple in [false, true] {
        assert!(read_as(&text, apple).is_none());
    }
}
