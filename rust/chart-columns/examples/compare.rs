use std::io::{Read, Write};
use telegram_chart_columns::{Chart, read_as};

fn text(output: &mut Vec<u8>, value: &str) {
    output.extend_from_slice(&(value.len() as u32).to_le_bytes());
    output.extend_from_slice(value.as_bytes());
}

fn numbers(output: &mut Vec<u8>, values: &[f64]) {
    output.extend_from_slice(&(values.len() as u32).to_le_bytes());
    for value in values {
        output.extend_from_slice(&value.to_bits().to_le_bytes());
    }
}

fn write(output: &mut Vec<u8>, chart: Option<Chart>) {
    let Some(chart) = chart else {
        output.push(0);
        return;
    };
    output.push(1);
    numbers(output, &chart.x);
    output.extend_from_slice(&(chart.series.len() as u32).to_le_bytes());
    for series in chart.series {
        text(output, &series.name);
        text(output, &series.color);
        numbers(output, &series.values);
    }
}

fn main() -> std::io::Result<()> {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let apple = arguments.get(2).is_some_and(|system| system == "apple") || cfg!(target_vendor = "apple");
    let mut input = Vec::new();
    std::fs::File::open(&arguments[0])?.read_to_end(&mut input)?;
    let mut rest = input.as_slice();
    let mut output = Vec::new();
    while let Some((length, tail)) = rest.split_first_chunk::<4>() {
        let (bytes, tail) = tail.split_at(u32::from_le_bytes(*length) as usize);
        rest = tail;
        write(&mut output, std::str::from_utf8(bytes).ok().and_then(|text| read_as(text, apple)));
    }
    std::fs::File::create(&arguments[1])?.write_all(&output)
}
