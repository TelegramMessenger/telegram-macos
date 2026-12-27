use telegram_chart_columns::{Chart, read};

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
        assert_eq!(written(read(&input)), bytes(answer), "{input}");
        count += 1;
    }
    assert!(count > 150);
}
