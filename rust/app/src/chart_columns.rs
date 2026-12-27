use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_chart_columns::{Chart, read};

loom_bridge::border! {
    answer telegram_chart_columns = columns;
}

fn size(out: &mut Vec<u8>, size: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(size).ok()?.to_le_bytes());
    Some(())
}

fn numbers(out: &mut Vec<u8>, values: &[f64]) -> Option<()> {
    size(out, values.len())?;
    out.extend(
        values
            .iter()
            .flat_map(|value| value.to_bits().to_le_bytes()),
    );
    Some(())
}

fn packed(chart: Chart) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    numbers(&mut out, &chart.x)?;
    size(&mut out, chart.series.len())?;
    for series in chart.series {
        for text in [series.name, series.color] {
            size(&mut out, text.len())?;
            out.extend_from_slice(text.as_bytes());
        }
        numbers(&mut out, &series.values)?;
    }
    Some(out)
}

pub fn columns(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| packed(read(std::str::from_utf8(input).ok()?)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_graph_is_packed_and_a_broken_one_refused() {
        let text = r#"{"columns":[["x",0,23],["a",10,20]],"types":{"x":"x","a":"line"},
            "names":{"a":"Views"},"colors":{"a":"red"}}"#;
        let packed = packed(read(text).unwrap()).unwrap();
        assert_eq!(packed.len(), 4 + 16 + 4 + 4 + 5 + 4 + 7 + 4 + 16);
        let is_done = |input: &[u8]| format!("{:?}", columns(0, input)).ends_with("state: 0 }");
        assert!(is_done(text.as_bytes()));
        assert!(!is_done(b"{}"));
        assert!(!is_done(&[0xff, 0xfe, 0x80]));
        assert!(!is_done(b""));
    }
}
